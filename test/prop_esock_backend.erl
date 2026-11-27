-module(prop_esock_backend).

-moduledoc """
Properties stating that the two backends are interchangeable.

`backend` is an option, not a different API, so a caller must be able to
move an endpoint from `gen_sctp` to `socket` without changing anything
else. These properties check the two observable parts of that promise:
the same option lists are accepted, and an association can be established
in any combination of backends with both ends agreeing on what they built.

Every property is skipped when the running OTP release has no usable
`socket` SCTP support, so the suite stays meaningful on OTP 27 and 28.
""".

-include_lib("proper/include/proper.hrl").
-include_lib("eunit/include/eunit.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-define(NUMTESTS, 50).
-define(TIMEOUT, 5000).
-define(LOOPBACK, {127, 0, 0, 1}).

-export([
    prop_both_backends_accept_the_documented_options/0,
    prop_an_association_agrees_at_both_ends/0
]).

proper_test_() ->
    {setup, fun setup/0, fun teardown/1,
        {timeout, 900, ?_assertEqual([], proper:module(?MODULE, [{numtests, ?NUMTESTS}]))}}.

setup() ->
    {ok, _Started} = application:ensure_all_started(esock),
    ok.

teardown(_State) ->
    ok = application:stop(esock).

%%%===================================================================
%%% Properties
%%%===================================================================

-doc """
An option list is accepted by both backends or by neither.

A caller that sets `backend => socket` on an endpoint which already works
must not discover that one of its existing options is now rejected. The
`socket` backend translates each option by hand, so an option added to
esock without a translation clause fails here rather than in production.
""".
prop_both_backends_accept_the_documented_options() ->
    ?FORALL(
        Options,
        esock_gen:documented_options(),
        skip_without_socket_backend(fun() ->
            GenSctp = open_outcome(gen_sctp, Options),
            Socket = open_outcome(socket, Options),
            ?WHENFAIL(
                io:format(
                    "options: ~p~n  gen_sctp: ~p~n  socket:   ~p~n",
                    [Options, GenSctp, Socket]
                ),
                GenSctp =:= Socket
            )
        end)
    ).

-doc """
Both ends of a new association describe the same connection.

The connecting side learns the association from `connect/2` and the
accepting side from a peer registration, over two different code paths per
backend. They must report mirror images of one address and port pair.
""".
prop_an_association_agrees_at_both_ends() ->
    ?FORALL(
        {ServerBackend, ClientBackend},
        {esock_gen:backend(), esock_gen:backend()},
        skip_without_socket_backend(fun() ->
            with_pair(ServerBackend, ClientBackend, fun(Accepted, Connected, ClientOwner) ->
                Server = esock:association_info(Accepted),
                Client = esock:association_info(Connected),
                conjunction([
                    {server_sees_the_client,
                        equals(
                            {maps:get(remote_addrs, Server), maps:get(remote_port, Server)},
                            {maps:get(local_addrs, Client), maps:get(local_port, Client)}
                        )},
                    {client_sees_the_server,
                        equals(
                            {maps:get(remote_addrs, Client), maps:get(remote_port, Client)},
                            {maps:get(local_addrs, Server), maps:get(local_port, Server)}
                        )},
                    {backends_are_reported,
                        equals(
                            {ServerBackend, ClientBackend},
                            {maps:get(backend, Server), maps:get(backend, Client)}
                        )},
                    {data_flows_both_ways, data_flows_both_ways(Accepted, ClientOwner)}
                ])
            end)
        end)
    ).

%%%===================================================================
%%% Property bodies
%%%===================================================================

%% Whether the option list was accepted, with the backend specific part of
%% any error removed so the two backends can be compared.
open_outcome(Backend, Options) ->
    [Port] = free_ports(1),
    Result = esock:open(#{
        backend => Backend,
        local_addrs => [?LOOPBACK],
        local_port => Port,
        socket_options => Options
    }),
    case Result of
        {ok, Socket} ->
            ok = esock:release(Socket),
            accepted;
        {error, {setopts, _Reason}} ->
            rejected;
        {error, Reason} ->
            {failed, Reason}
    end.

data_flows_both_ways(Accepted, ClientOwner) ->
    ToClient = <<"server to client">>,
    ToServer = <<"client to server">>,
    ok = esock:send(Accepted, #{stream => 0, ppid => 46}, ToClient),
    ok = owner_call(ClientOwner, {send, #{stream => 0, ppid => 47}, ToServer}),
    conjunction([
        {client_receives, equals({ok, {46, ToClient}}, owner_call(ClientOwner, receive_one))},
        {server_receives, equals({ok, {47, ToServer}}, receive_one(Accepted))}
    ]).

%%%===================================================================
%%% Fixtures
%%%===================================================================

-doc """
A server and a client association between two esock sockets.

The connecting side is given its own owner process. esock delivers active
messages to the association owner, so one process owning both ends would
have both associations' traffic in a single mailbox and could not read
them apart. One owner per association is also how esock is meant to be
used.
""".
with_pair(ServerBackend, ClientBackend, Body) ->
    flush(),
    [ServerPort, ClientPort] = free_ports(2),
    {ok, Server} = esock:open(#{
        backend => ServerBackend, local_addrs => [?LOOPBACK], local_port => ServerPort
    }),
    try
        {ok, Client} = esock:open(#{
            backend => ClientBackend, local_addrs => [?LOOPBACK], local_port => ClientPort
        }),
        try
            {ok, PeerRef} = esock:register_peer(Server, #{
                remote_addrs => [?LOOPBACK], remote_port => ClientPort
            }),
            ClientOwner = start_owner(),
            {ok, ConnectRef} = esock:connect(Client, #{
                remote_addrs => [?LOOPBACK],
                remote_port => ServerPort,
                owner => ClientOwner
            }),
            Connected = owner_call(ClientOwner, {own_connect, ConnectRef}),
            Accepted = await_accept(Server, PeerRef),
            ok = esock:activate(Accepted, true),
            try
                Body(Accepted, Connected, ClientOwner)
            after
                esock:close(Accepted),
                owner_call(ClientOwner, close)
            end
        after
            esock:release(Client)
        end
    after
        esock:release(Server)
    end.

await_accept(Server, PeerRef) ->
    receive
        {esock, PeerRef, {association, Server, PendingRef, _PeerInfo}} ->
            {ok, Association} = esock:accept(Server, PendingRef, self()),
            Association
    after ?TIMEOUT ->
        erlang:error(accept_timeout)
    end.

receive_one(Association) ->
    receive
        Message ->
            case esock:decode(Association, Message) of
                {ok, {data, Metadata, Payload}} -> {ok, {maps:get(ppid, Metadata), Payload}};
                _Other -> receive_one(Association)
            end
    after ?TIMEOUT ->
        {error, timeout}
    end.

%%%===================================================================
%%% Association owner
%%%===================================================================

start_owner() ->
    spawn_link(fun() -> owner_idle() end).

owner_call(Owner, Request) ->
    Owner ! {Request, self()},
    receive
        {owner_reply, Owner, Reply} -> Reply
    after ?TIMEOUT ->
        erlang:error({owner_timeout, Request})
    end.

owner_idle() ->
    receive
        {{own_connect, ConnectRef}, From} ->
            receive
                {esock, ConnectRef, {connected, Association, _PeerInfo}} ->
                    ok = esock:activate(Association, true),
                    From ! {owner_reply, self(), Association},
                    owner_ready(Association);
                {esock, ConnectRef, {error, Reason}} ->
                    From ! {owner_reply, self(), {error, Reason}}
            after ?TIMEOUT ->
                From ! {owner_reply, self(), {error, connect_timeout}}
            end
    after ?TIMEOUT ->
        ok
    end.

owner_ready(Association) ->
    receive
        {{send, Options, Payload}, From} ->
            From ! {owner_reply, self(), esock:send(Association, Options, Payload)},
            owner_ready(Association);
        {receive_one, From} ->
            From ! {owner_reply, self(), receive_one(Association)},
            owner_ready(Association);
        {close, From} ->
            From ! {owner_reply, self(), esock:close(Association)}
    after ?TIMEOUT ->
        esock:close(Association)
    end.

%%%===================================================================
%%% Helpers
%%%===================================================================

skip_without_socket_backend(Body) ->
    case esock_socket_api:supported() of
        true -> Body();
        false -> true
    end.

flush() ->
    receive
        _Message -> flush()
    after 0 -> ok
    end.

free_ports(Count) ->
    Sockets = [
        begin
            {ok, Socket} = gen_sctp:open([{ip, ?LOOPBACK}, {port, 0}]),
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
    lists:foreach(fun gen_sctp:close/1, Sockets),
    Ports.
