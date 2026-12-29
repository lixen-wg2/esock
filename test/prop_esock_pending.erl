-module(prop_esock_pending).

-moduledoc """
Properties of the pending association backlog and of socket recovery.

An association that arrives before anyone has registered for it is held in
a backlog until a registration collects it, `pending_timeout` expires or
`max_pending` refuses it. Every one of those outcomes costs a file
descriptor on a listener that an untrusted network can reach, so the limit
has to mean what the documentation says it means.

Each test case connects real clients to a real listener and then asks each
client whether its association survived, because that is the only
observation a peer can actually make.
""".

-include_lib("proper/include/proper.hrl").
-include_lib("eunit/include/eunit.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-define(NUMTESTS, 20).
-define(TIMEOUT, 5000).
-define(SETTLE, 150).
-define(EXPIRY, 300).
-define(BOUNDARY, 15).
-define(LOOPBACK, {127, 0, 0, 1}).

-export([
    prop_the_backlog_never_exceeds_max_pending/0,
    prop_the_cap_counts_only_unmatched_associations/0,
    prop_a_late_registration_collects_a_waiting_association/0,
    prop_the_backlog_is_emptied_by_pending_timeout/0,
    prop_a_dispatched_association_can_always_be_accepted/0,
    prop_a_dead_socket_is_replaced_on_the_next_open/0
]).

proper_test_() ->
    {setup, fun setup/0, fun teardown/1,
        {timeout, 900, ?_assertEqual([], proper:module(?MODULE, [{numtests, ?NUMTESTS}]))}}.

setup() ->
    esock_gen:start_esock().

teardown(_State) ->
    ok = application:stop(esock).

%%%===================================================================
%%% Properties
%%%===================================================================

-doc "The listener never holds more unmatched associations than it was told to.".
prop_the_backlog_never_exceeds_max_pending() ->
    ?FORALL(
        {Cap, Extra},
        {integer(1, 3), integer(1, 3)},
        with_listener(#{max_pending => Cap, pending_timeout => infinity}, fun(Port, _Socket) ->
            Clients = connect_clients(Port, Cap + Extra),
            timer:sleep(?SETTLE),
            Admitted = length([Client || Client <- Clients, still_associated(Client)]),
            close_clients(Clients),
            ?WHENFAIL(
                io:format(
                    "cap=~p connected=~p admitted=~p~n", [Cap, Cap + Extra, Admitted]
                ),
                Admitted =< Cap
            )
        end)
    ).

-doc """
A registration that arrives after the peer does still collects it.

A peer may connect before the endpoint owning it has finished starting,
which is ordinary during a rolling restart. The backlog exists to make
that work.
""".
prop_a_late_registration_collects_a_waiting_association() ->
    ?FORALL(
        Waiting,
        integer(1, 3),
        with_listener(#{max_pending => 8, pending_timeout => infinity}, fun(Port, Socket) ->
            {Clients, ClientPorts} = connect_clients_with_ports(Port, Waiting),
            timer:sleep(?SETTLE),
            Collected = [collect_association(Socket, ClientPort) || ClientPort <- ClientPorts],
            close_clients(Clients),
            equals([ok || _ <- ClientPorts], Collected)
        end)
    ).

-doc "An association nobody registers for is dropped once its timeout expires.".
prop_the_backlog_is_emptied_by_pending_timeout() ->
    ?FORALL(
        Waiting,
        integer(1, 3),
        with_listener(#{max_pending => 8, pending_timeout => 50}, fun(Port, _Socket) ->
            Clients = connect_clients(Port, Waiting),
            Surviving = [Client || Client <- Clients, not association_ends(Client, ?TIMEOUT)],
            close_clients(Clients),
            equals([], Surviving)
        end)
    ).

-doc """
A crashed socket process does not make its port unusable.

`esock_registry` holds the socket by key. If it kept a dead pid, every
later `open/1` for that address and port would hand out a lease on a
process that is gone.
""".
prop_a_dead_socket_is_replaced_on_the_next_open() ->
    ?FORALL(
        Leases,
        integer(1, 3),
        begin
            [Port] = free_ports(1),
            Options = #{local_addrs => [?LOOPBACK], local_port => Port},
            Sockets = [element(2, {ok, _} = esock:open(Options)) || _ <- lists:seq(1, Leases)],
            Dead = esock:socket_id(hd(Sockets)),
            Monitor = erlang:monitor(process, Dead),
            exit(Dead, kill),
            receive
                {'DOWN', Monitor, process, Dead, _Reason} -> ok
            after ?TIMEOUT -> erlang:error(socket_still_alive)
            end,
            case reopen(Options) of
                {ok, Fresh} ->
                    Replaced = esock:socket_id(Fresh) =/= Dead,
                    ok = esock:release(Fresh),
                    ?WHENFAIL(
                        io:format("reused the dead socket process ~p~n", [Dead]), Replaced
                    );
                {error, Reason} ->
                    ?WHENFAIL(io:format("reopen failed: ~p~n", [Reason]), false)
            end
        end
    ).

%% The `DOWN` message says the socket process is gone, not that the
%% kernel has released its port, so the first bind can still be refused.
%% This property is about the registry replacing a dead pid, so it waits
%% for the port rather than reporting the kernel's timing as a failure.
reopen(Options) ->
    reopen(Options, ?TIMEOUT div ?SETTLE).

reopen(Options, Attempts) ->
    case esock:open(Options) of
        {error, {_Step, eaddrinuse}} when Attempts > 0 ->
            timer:sleep(?SETTLE),
            reopen(Options, Attempts - 1);
        Result ->
            Result
    end.

-doc """
`max_pending` limits only the associations nobody has claimed.

An association already handed to an acceptor is waiting on a local
`accept/3` call and is bounded by the handoff timeout, not by the
backlog. If it counted against `max_pending`, one slow acceptor would
refuse admission to unrelated peers that nobody has registered for yet.
""".
prop_the_cap_counts_only_unmatched_associations() ->
    ?FORALL(
        {Cap, Unaccepted},
        {integer(1, 3), integer(1, 3)},
        with_listener(#{max_pending => Cap, pending_timeout => infinity}, fun(Port, Socket) ->
            Held = hold_unaccepted(Socket, Port, Unaccepted),
            Clients = connect_clients(Port, Cap),
            timer:sleep(?SETTLE),
            Admitted = length([Client || Client <- Clients, still_associated(Client)]),
            close_clients(Clients ++ Held),
            ?WHENFAIL(
                io:format(
                    "cap=~p awaiting_accept=~p backlog_admitted=~p~n",
                    [Cap, Unaccepted, Admitted]
                ),
                Admitted =:= Cap
            )
        end)
    ).

%% Associations that have been dispatched to this process as acceptor and
%% deliberately never accepted.
hold_unaccepted(Socket, ListenPort, Count) ->
    {Clients, ClientPorts} = connect_clients_with_ports_registered(Socket, ListenPort, Count),
    lists:foreach(
        fun(_ClientPort) ->
            receive
                {esock, _PeerRef, {association, Socket, _PendingRef, _PeerInfo}} -> ok
            after ?TIMEOUT -> erlang:error(dispatch_timeout)
            end
        end,
        ClientPorts
    ),
    Clients.

-doc """
An association the acceptor is told about can always be accepted.

Being told about an association is a promise that it is there to take.
The listener may instead let the backlog wait expire and drop it, and a
peer that registers too late simply hears nothing, but it must never
do both. Several peers register at once around the moment their backlog
waits run out, which is where collecting an association and expiring it
overlap.
""".
prop_a_dispatched_association_can_always_be_accepted() ->
    ?FORALL(
        {Peers, Offset},
        {integer(2, 5), integer(-?BOUNDARY, ?BOUNDARY)},
        with_listener(#{pending_timeout => ?EXPIRY}, fun(Port, Socket) ->
            ClientPorts = free_ports(Peers),
            Clients = [connect_client(Port, ClientPort) || ClientPort <- ClientPorts],
            timer:sleep(?EXPIRY + Offset),
            Outcomes = register_together(Socket, ClientPorts),
            close_clients(Clients),
            ?WHENFAIL(
                io:format(
                    "~p peers registered ~p ms from expiry: ~p~n",
                    [Peers, Offset, Outcomes]
                ),
                lists:all(fun(Outcome) -> lists:member(Outcome, [accepted, expired]) end, Outcomes)
            )
        end)
    ).

%% Register every peer at the same moment, each from its own process so
%% that it is its own acceptor. The listener then has a burst of
%% registrations and expiring backlog waits to work through at once.
register_together(Socket, ClientPorts) ->
    Collector = self(),
    Workers = [
        spawn(fun() -> Collector ! {self(), register_and_accept(Socket, ClientPort)} end)
     || ClientPort <- ClientPorts
    ],
    [
        receive
            {Worker, Outcome} -> Outcome
        after ?TIMEOUT -> no_reply
        end
     || Worker <- Workers
    ].

register_and_accept(Socket, ClientPort) ->
    try
        {ok, PeerRef} = esock:register_peer(Socket, #{
            remote_addrs => [?LOOPBACK], remote_port => ClientPort
        }),
        receive
            {esock, PeerRef, {association, Socket, PendingRef, _PeerInfo}} ->
                accepted(esock:accept(Socket, PendingRef, self()))
        after ?SETTLE ->
            expired
        end
    catch
        Class:Reason -> {failed, Class, Reason}
    end.

accepted({ok, Association}) ->
    esock:close(Association),
    accepted;
accepted({error, Reason}) ->
    {dispatched_then_dropped, Reason}.

%%%===================================================================
%%% Listener and clients
%%%===================================================================

with_listener(Options, Body) ->
    flush(),
    [Port] = free_ports(1),
    {ok, Socket} = esock:open(
        Options#{local_addrs => [?LOOPBACK], local_port => Port}
    ),
    try
        Body(Port, Socket)
    after
        esock:release(Socket)
    end.

connect_clients(ListenPort, Count) ->
    {Clients, _Ports} = connect_clients_with_ports(ListenPort, Count),
    Clients.

connect_clients_with_ports(ListenPort, Count) ->
    Ports = free_ports(Count),
    Clients = [connect_client(ListenPort, Port) || Port <- Ports],
    {Clients, Ports}.

%% Clients whose associations are dispatched immediately, because a
%% registration for each one exists before it connects.
connect_clients_with_ports_registered(Socket, ListenPort, Count) ->
    Ports = free_ports(Count),
    Clients = [
        begin
            {ok, _PeerRef} = esock:register_peer(Socket, #{
                remote_addrs => [?LOOPBACK], remote_port => Port
            }),
            connect_client(ListenPort, Port)
        end
     || Port <- Ports
    ],
    {Clients, Ports}.

connect_client(ListenPort, ClientPort) ->
    {ok, Client} = esock_gen_sctp:open([
        binary, {active, false}, {ip, ?LOOPBACK}, {port, ClientPort}
    ]),
    {ok, _Change} = esock_gen_sctp:connect(Client, ?LOOPBACK, ListenPort, []),
    Client.

close_clients(Clients) ->
    lists:foreach(fun esock_gen_sctp:close/1, Clients).

%% Whether the peer still has a live association, which is the only way a
%% peer can tell that the listener kept it.
still_associated(Client) ->
    case esock_gen_sctp:recv(Client, 0) of
        {error, timeout} -> true;
        Received -> not ends_association(Received)
    end.

%% Whether the peer sees its association end within Timeout. A fixed delay
%% is not enough: when the VM pauses past both the listener's timer and the
%% delay, the test process can look before the listener has dropped the
%% association.
association_ends(Client, Timeout) ->
    association_ends_by(Client, erlang:monotonic_time(millisecond) + Timeout).

association_ends_by(Client, Deadline) ->
    Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
    case esock_gen_sctp:recv(Client, Remaining) of
        {error, timeout} -> false;
        Received -> ends_association(Received) orelse association_ends_by(Client, Deadline)
    end.

ends_association({ok, {_Address, _Port, _Ancillary, #sctp_assoc_change{state = comm_lost}}}) ->
    true;
ends_association({ok, {_Address, _Port, _Ancillary, #sctp_shutdown_event{}}}) ->
    true;
ends_association({ok, _Other}) ->
    false;
ends_association({error, _Reason}) ->
    true.

%% Register for a waiting association and confirm it is handed over.
collect_association(Socket, ClientPort) ->
    {ok, PeerRef} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK], remote_port => ClientPort
    }),
    receive
        {esock, PeerRef, {association, Socket, PendingRef, _PeerInfo}} ->
            {ok, Association} = esock:accept(Socket, PendingRef, self()),
            esock:close(Association)
    after ?TIMEOUT ->
        {error, {not_collected, ClientPort}}
    end.

%%%===================================================================
%%% Helpers
%%%===================================================================

flush() ->
    receive
        _Message -> flush()
    after 0 -> ok
    end.

free_ports(Count) ->
    Sockets = [
        begin
            {ok, Socket} = esock_gen_sctp:open([{ip, ?LOOPBACK}, {port, 0}]),
            Socket
        end
     || _ <- lists:seq(1, Count)
    ],
    Ports = [
        begin
            {ok, Port} = inet:port(Socket),
            Port
        end
     || Socket <- Sockets
    ],
    lists:foreach(fun esock_gen_sctp:close/1, Sockets),
    Ports.
