-module(prop_esock_statem).
-behaviour(proper_statem).

-moduledoc """
A state machine over the lease and registration lifecycle of a shared socket.

`esock_socket` is one `gen_server` holding leases, their listen state and
peer registrations, and the rules relating them are spread over `acquire`,
`release`, `listen`, `register_peer`, `unregister_peer`, `remove_lease` and
`sync_listening`. This model drives the real process through random
sequences of those calls and checks every answer against a model that fits
on one screen.

Two choices keep the model small and the runs fast:

  * Commands refer to leases and registrations by small integers. The
    integer to reference mapping lives beside the test, so counterexamples
    read as `open(1, true)` rather than as pids and references.
  * Every command is synchronous and local, so a sequence runs in
    microseconds. The one observation that needs the network, whether the
    socket accepts associations, costs about 0.4 ms because a refused SCTP
    connect is answered immediately with an abort.

Registrations never select on `{127, 0, 0, 1}` or on an ephemeral port, so
the association used to probe the listen state can never match one of them
and the model never has to track pending associations.
""".

-include_lib("proper/include/proper.hrl").
-include_lib("eunit/include/eunit.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-define(NUMTESTS, 200).
-define(LOOPBACK, {127, 0, 0, 1}).
-define(HANDLES, {?MODULE, handles}).

-export([prop_lease_and_registration_lifecycle/0]).

%% proper_statem
-export([initial_state/0, command/1, precondition/2, postcondition/3, next_state/3]).

%% Commands
-export([
    open/2,
    release/1,
    listen/2,
    register_peer/4,
    unregister_peer/2,
    socknames/1,
    accepts_associations/0
]).

-record(peer, {
    id :: pos_integer(),
    lease :: pos_integer(),
    addrs :: [inet:ip_address()] | any,
    port :: inet:port_number(),
    active = true :: boolean()
}).

-record(state, {
    %% Open leases as {Id, ListeningEnabled}, in acquisition order.
    leases = [] :: [{pos_integer(), boolean()}],
    %% Every registration ever accepted, in registration order.
    peers = [] :: [#peer{}]
}).

proper_test_() ->
    {timeout, 600,
        ?_assert(
            proper:quickcheck(
                prop_lease_and_registration_lifecycle(),
                [{numtests, ?NUMTESTS}, {to_file, user}]
            )
        )}.

%%%===================================================================
%%% Property
%%%===================================================================

prop_lease_and_registration_lifecycle() ->
    ?SETUP(
        fun setup/0,
        ?FORALL(
            Commands,
            commands(?MODULE),
            begin
                start_test_case(),
                {History, State, Result} = run_commands(?MODULE, Commands),
                stop_test_case(State),
                ?WHENFAIL(
                    io:format(
                        "History: ~p~nState: ~p~nResult: ~p~n", [History, State, Result]
                    ),
                    aggregate(command_names(Commands), Result =:= ok)
                )
            end
        )
    ).

setup() ->
    ok = esock_gen:start_esock(),
    fun() -> ok = application:stop(esock) end.

%% A fresh port per test case, so a socket left lingering by the previous
%% case cannot be reached by this one.
start_test_case() ->
    put(?HANDLES, #{port => free_port()}),
    ok.

stop_test_case(#state{leases = Leases}) ->
    lists:foreach(
        fun({Id, _Listening}) ->
            try release(Id) of
                _Result -> ok
            catch
                _Class:_Reason -> ok
            end
        end,
        Leases
    ),
    ok.

%%%===================================================================
%%% Model
%%%===================================================================

initial_state() ->
    #state{}.

command(State) ->
    HasLease = State#state.leases =/= [],
    HasPeer = State#state.peers =/= [],
    frequency(
        [{4, {call, ?MODULE, open, [lease_id(), boolean()]}}] ++
            [
                {2, {call, ?MODULE, release, [open_lease(State)]}}
             || HasLease
            ] ++
            [
                {4, {call, ?MODULE, listen, [open_lease(State), boolean()]}}
             || HasLease
            ] ++
            [
                {6,
                    {call, ?MODULE, register_peer, [
                        open_lease(State), peer_id(), peer_addrs(), peer_port()
                    ]}}
             || HasLease
            ] ++
            [
                {4, {call, ?MODULE, unregister_peer, [open_lease(State), known_peer(State)]}}
             || HasLease, HasPeer
            ] ++
            [
                {1, {call, ?MODULE, socknames, [open_lease(State)]}}
             || HasLease
            ] ++
            [{4, {call, ?MODULE, accepts_associations, []}}]
    ).

precondition(State, {call, _, open, [Id, _Listening]}) ->
    not lists:keymember(Id, 1, State#state.leases);
precondition(State, {call, _, register_peer, [Lease, Id, _Addrs, _Port]}) ->
    lists:keymember(Lease, 1, State#state.leases) andalso
        not lists:keymember(Id, #peer.id, State#state.peers);
precondition(State, {call, _, unregister_peer, [Lease, Id]}) ->
    lists:keymember(Lease, 1, State#state.leases) andalso
        lists:keymember(Id, #peer.id, State#state.peers);
precondition(State, {call, _, Command, [Lease | _Rest]}) when
    Command =:= release; Command =:= listen; Command =:= socknames
->
    lists:keymember(Lease, 1, State#state.leases);
precondition(_State, {call, _, accepts_associations, []}) ->
    true.

next_state(State, _Result, {call, _, open, [Id, Listening]}) ->
    State#state{leases = State#state.leases ++ [{Id, Listening}]};
next_state(State, _Result, {call, _, release, [Id]}) ->
    State#state{
        leases = lists:keydelete(Id, 1, State#state.leases),
        peers = retire(fun(Peer) -> Peer#peer.lease =:= Id end, State#state.peers)
    };
next_state(State, _Result, {call, _, listen, [Id, Listening]}) ->
    State#state{leases = lists:keyreplace(Id, 1, State#state.leases, {Id, Listening})};
next_state(State, _Result, {call, _, register_peer, [Lease, Id, Addrs, Port]}) ->
    case conflicting_peer(Addrs, Port, State#state.peers) of
        none ->
            Peer = #peer{id = Id, lease = Lease, addrs = Addrs, port = Port},
            State#state{peers = State#state.peers ++ [Peer]};
        _Conflict ->
            State
    end;
next_state(State, _Result, {call, _, unregister_peer, [Lease, Id]}) ->
    case active_peer(Id, State#state.peers) of
        #peer{lease = Lease} ->
            State#state{
                peers = retire(fun(Peer) -> Peer#peer.id =:= Id end, State#state.peers)
            };
        _Other ->
            State
    end;
next_state(State, _Result, {call, _, _Command, _Args}) ->
    State.

postcondition(State, {call, _, open, [_Id, _Listening]}, Result) ->
    case Result of
        {ok, Pid} -> shares_socket(Pid, State#state.leases);
        Other -> {unexpected, Other}
    end;
postcondition(_State, {call, _, release, [_Id]}, Result) ->
    Result =:= ok;
postcondition(_State, {call, _, listen, [_Id, _Listening]}, Result) ->
    Result =:= ok;
postcondition(State, {call, _, register_peer, [_Lease, _Id, Addrs, Port]}, Result) ->
    case {conflicting_peer(Addrs, Port, State#state.peers), Result} of
        {none, {ok, Ref}} -> is_reference(Ref);
        {#peer{id = Conflict}, {error, {peer_conflict, Ref}}} -> Ref =:= peer_ref(Conflict);
        {Expected, Actual} -> {expected_conflict, Expected, got, Actual}
    end;
postcondition(State, {call, _, unregister_peer, [Lease, Id]}, Result) ->
    Expected =
        case active_peer(Id, State#state.peers) of
            #peer{lease = Lease} -> ok;
            #peer{} -> {error, not_owner};
            none -> {error, not_found}
        end,
    Result =:= Expected;
postcondition(_State, {call, _, socknames, [_Id]}, Result) ->
    Result =:= {ok, {[?LOOPBACK], local_port()}};
postcondition(State, {call, _, accepts_associations, []}, Result) ->
    Result =:= lists:any(fun({_Id, Listening}) -> Listening end, State#state.leases).

%%%===================================================================
%%% Commands
%%%===================================================================

open(Id, StartListening) ->
    Options = #{
        local_addrs => [?LOOPBACK],
        local_port => local_port(),
        start_listening => StartListening,
        reject_unmatched => true
    },
    case esock:open(Options) of
        {ok, Socket} ->
            store({lease, Id}, Socket),
            {ok, esock:socket_id(Socket)};
        {error, _} = Error ->
            Error
    end.

release(Id) ->
    esock:release(fetch({lease, Id})).

listen(Id, Enabled) ->
    esock:listen(fetch({lease, Id}), Enabled).

register_peer(Lease, Id, Addrs, Port) ->
    Result = esock:register_peer(fetch({lease, Lease}), #{
        remote_addrs => Addrs, remote_port => Port
    }),
    case Result of
        {ok, Ref} -> store({peer, Id}, Ref);
        {error, _} -> ok
    end,
    Result.

unregister_peer(Lease, Id) ->
    esock:unregister_peer(fetch({lease, Lease}), fetch({peer, Id})).

socknames(Id) ->
    esock:socknames(fetch({lease, Id})).

-doc """
Whether the shared socket currently accepts associations.

A refused SCTP connect is answered with an abort rather than a timeout, so
this costs about the same as a successful one.
""".
accepts_associations() ->
    {ok, Client} = esock_gen_sctp:open([binary, {active, false}, {ip, ?LOOPBACK}, {port, 0}]),
    try esock_gen_sctp:connect(Client, ?LOOPBACK, local_port(), [], 2000) of
        {ok, #sctp_assoc_change{state = comm_up}} -> true;
        {ok, {_Address, _Port, _Ancillary, #sctp_assoc_change{state = comm_up}}} -> true;
        _Other -> false
    catch
        _Class:_Reason -> false
    after
        esock_gen_sctp:close(Client)
    end.

%%%===================================================================
%%% Generators
%%%===================================================================

lease_id() ->
    integer(1, 3).

peer_id() ->
    integer(1, 5).

%% Never {127, 0, 0, 1}, so a registration can never match the association
%% used by accepts_associations/0.
peer_addrs() ->
    oneof([any, non_empty(list(oneof([{127, 0, 0, 2}, {127, 0, 0, 3}, {127, 0, 0, 4}])))]).

%% Never an ephemeral port, for the same reason.
peer_port() ->
    integer(1, 4).

open_lease(#state{leases = Leases}) ->
    elements([Id || {Id, _Listening} <- Leases]).

known_peer(#state{peers = Peers}) ->
    elements([Peer#peer.id || Peer <- Peers]).

%%%===================================================================
%%% Model helpers
%%%===================================================================

%% The registration esock would report as the conflict: the first still
%% active registration whose selection overlaps the new one.
conflicting_peer(Addrs, Port, Peers) ->
    Overlapping = [
        Peer
     || #peer{active = true} = Peer <- Peers,
        ports_overlap(Port, Peer#peer.port),
        addresses_overlap(Addrs, Peer#peer.addrs)
    ],
    case Overlapping of
        [] -> none;
        [Peer | _Rest] -> Peer
    end.

ports_overlap(any, _Port) -> true;
ports_overlap(_Port, any) -> true;
ports_overlap(Port, Port) -> true;
ports_overlap(_Port1, _Port2) -> false.

addresses_overlap(any, _Addrs) ->
    true;
addresses_overlap(_Addrs, any) ->
    true;
addresses_overlap(Addrs1, Addrs2) ->
    lists:any(fun(Address) -> lists:member(Address, Addrs2) end, Addrs1).

active_peer(Id, Peers) ->
    case [Peer || #peer{id = PeerId, active = true} = Peer <- Peers, PeerId =:= Id] of
        [Peer | _Rest] -> Peer;
        [] -> none
    end.

retire(Predicate, Peers) ->
    [
        case Predicate(Peer) of
            true -> Peer#peer{active = false};
            false -> Peer
        end
     || Peer <- Peers
    ].

shares_socket(Pid, Leases) ->
    lists:all(
        fun({Id, _Listening}) -> esock:socket_id(fetch({lease, Id})) =:= Pid end,
        Leases
    ).

%%%===================================================================
%%% Handles
%%%===================================================================

store(Key, Value) ->
    put(?HANDLES, maps:put(Key, Value, get(?HANDLES))),
    Value.

fetch(Key) ->
    maps:get(Key, get(?HANDLES)).

peer_ref(Id) ->
    fetch({peer, Id}).

local_port() ->
    fetch(port).

free_port() ->
    {ok, Socket} = esock_gen_sctp:open([binary, {active, false}, {ip, ?LOOPBACK}, {port, 0}]),
    {ok, Port} = inet:port(Socket),
    ok = esock_gen_sctp:close(Socket),
    Port.
