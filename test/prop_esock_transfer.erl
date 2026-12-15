-module(prop_esock_transfer).

-moduledoc """
Properties of what actually crosses an association.

SCTP is message oriented, so the contract an association owner relies on is
that one message sent by the peer is delivered as one message with the same
bytes and the same stream and protocol identifier. Both backends must honour
it identically, because `backend` is an option and not a different API.

Each test case establishes one association over loopback and runs a whole
list of messages through it, so a single case checks framing, ordering,
payload integrity and metadata at once.
""".

-include_lib("proper/include/proper.hrl").
-include_lib("eunit/include/eunit.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-define(NUMTESTS, 50).
-define(TIMEOUT, 5000).
-define(QUIET, 50).
-define(STREAMS, 4).
-define(LOOPBACK, {127, 0, 0, 1}).

-export([
    prop_incoming_messages_arrive_intact/0,
    prop_incoming_messages_arrive_intact_on_the_socket_backend/0,
    prop_outgoing_messages_arrive_intact/0,
    prop_outgoing_messages_arrive_intact_on_the_socket_backend/0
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

-doc "Every message the peer sends is delivered once, whole and in order within its stream.".
prop_incoming_messages_arrive_intact() ->
    incoming_messages_arrive_intact(esock_gen_sctp:default_backend()).

-doc """
The socket backend frames received messages like `gen_sctp` does.

`socket:recvmsg/5` returns at most one read buffer at a time and marks
only the last piece of a message with `eor`, so a message larger than the
buffer arrives in pieces. `esock_socket_api` joins them before delivery.
Without that, a protocol decoder would be handed a truncated message and
the remaining pieces would look like further messages.
""".
prop_incoming_messages_arrive_intact_on_the_socket_backend() ->
    incoming_messages_arrive_intact(socket).

-doc "Every message esock sends reaches the peer once, whole and in order within its stream.".
prop_outgoing_messages_arrive_intact() ->
    outgoing_messages_arrive_intact(esock_gen_sctp:default_backend()).

prop_outgoing_messages_arrive_intact_on_the_socket_backend() ->
    outgoing_messages_arrive_intact(socket).

%%%===================================================================
%%% Shared property bodies
%%%===================================================================

incoming_messages_arrive_intact(Backend) ->
    ?FORALL(
        Messages,
        messages(),
        with_association(Backend, fun(Assoc, Client, ClientAssocId) ->
            lists:foreach(
                fun({Stream, PPID, Payload}) ->
                    ok = esock_gen_sctp:send(
                        Client,
                        #sctp_sndrcvinfo{
                            assoc_id = ClientAssocId, stream = Stream, ppid = PPID
                        },
                        Payload
                    )
                end,
                Messages
            ),
            Received = receive_messages(Assoc, length(Messages)),
            conjunction([
                {each_stream_arrives_in_order, equals(by_stream(Messages), by_stream(Received))},
                {nothing_more_arrives, equals([], extra_messages(Assoc))}
            ])
        end)
    ).

outgoing_messages_arrive_intact(Backend) ->
    ?FORALL(
        Messages,
        messages(),
        with_association(Backend, fun(Assoc, Client, _ClientAssocId) ->
            SendResults = [
                esock:send(Assoc, #{stream => Stream, ppid => PPID}, Payload)
             || {Stream, PPID, Payload} <- Messages
            ],
            Received = peer_receive_messages(Client, length(Messages)),
            conjunction([
                {all_sends_accepted, equals([ok || _ <- Messages], SendResults)},
                {each_stream_arrives_in_order, equals(by_stream(Messages), by_stream(Received))},
                {nothing_more_arrives, equals([], peer_extra_messages(Client))}
            ])
        end)
    ).

%%%===================================================================
%%% Generators
%%%===================================================================

-doc """
A short list of messages spread over a few streams.

SCTP keeps the messages of one stream in order but not those of
different streams, so the properties compare each stream on its own.
The streams stay below the number both ends negotiate by default.
""".
messages() ->
    ?LET(Count, integer(1, 4), vector(Count, message())).

message() ->
    ?LET(
        {Stream, PPID, Payload},
        {integer(0, ?STREAMS - 1), esock_gen:ppid(), esock_gen:payload()},
        {Stream, PPID, Payload}
    ).

by_stream(Messages) ->
    maps:groups_from_list(fun({Stream, _PPID, _Payload}) -> Stream end, Messages).

%%%===================================================================
%%% Association fixture
%%%===================================================================

with_association(Backend, Body) ->
    case
        Backend =/= socket orelse (esock_socket_api:supported() andalso esock_gen:kernel_peers())
    of
        false ->
            true;
        true ->
            flush(),
            [ListenPort, ClientPort] = free_ports(2),
            {ok, Socket} = esock:open(#{
                backend => Backend,
                local_addrs => [?LOOPBACK],
                local_port => ListenPort
            }),
            {ok, PeerRef} = esock:register_peer(Socket, #{
                remote_addrs => [?LOOPBACK], remote_port => ClientPort
            }),
            {ok, Client} = esock_gen_sctp:open([
                binary,
                {active, false},
                {ip, ?LOOPBACK},
                {port, ClientPort},
                {sndbuf, 1024 * 1024},
                {recbuf, 1024 * 1024}
            ]),
            try
                {ok, Change} = esock_gen_sctp:connect(Client, ?LOOPBACK, ListenPort, []),
                ClientAssocId = assoc_id(Change),
                {ok, Assoc} = accept(Socket, PeerRef),
                ok = esock:activate(Assoc, true),
                try
                    Body(Assoc, Client, ClientAssocId)
                after
                    esock:close(Assoc)
                end
            after
                esock_gen_sctp:close(Client),
                esock:release(Socket)
            end
    end.

accept(Socket, PeerRef) ->
    receive
        {esock, PeerRef, {association, Socket, PendingRef, _PeerInfo}} ->
            esock:accept(Socket, PendingRef, self())
    after ?TIMEOUT ->
        {error, association_timeout}
    end.

assoc_id({ok, #sctp_assoc_change{state = comm_up, assoc_id = AssocId}}) ->
    AssocId;
assoc_id(#sctp_assoc_change{state = comm_up, assoc_id = AssocId}) ->
    AssocId;
assoc_id({_Address, _Port, _Ancillary, #sctp_assoc_change{state = comm_up, assoc_id = Id}}) ->
    Id.

%%%===================================================================
%%% Receiving
%%%===================================================================

%% Collect exactly Count deliveries. A backend that splits one message into
%% several deliveries therefore reports its first fragment where the whole
%% message was expected, which is exactly the defect worth catching.
receive_messages(Assoc, Count) ->
    lists:reverse(receive_messages(Assoc, Count, [])).

receive_messages(_Assoc, 0, Acc) ->
    Acc;
receive_messages(Assoc, Count, Acc) ->
    receive
        Message ->
            case esock:decode(Assoc, Message) of
                {ok, {data, Metadata, Payload}} ->
                    Received = {
                        maps:get(stream, Metadata), maps:get(ppid, Metadata), Payload
                    },
                    receive_messages(Assoc, Count - 1, [Received | Acc]);
                _Other ->
                    receive_messages(Assoc, Count, Acc)
            end
    after ?TIMEOUT ->
        Acc
    end.

%% Deliveries after the expected ones. A backend that delivered a piece
%% of a message again, or as a message of its own after the whole one,
%% would pass the count alone.
extra_messages(Assoc) ->
    receive
        Message ->
            case esock:decode(Assoc, Message) of
                {ok, {data, Metadata, Payload}} ->
                    Received = {
                        maps:get(stream, Metadata), maps:get(ppid, Metadata), Payload
                    },
                    [Received | extra_messages(Assoc)];
                _Other ->
                    extra_messages(Assoc)
            end
    after ?QUIET ->
        []
    end.

peer_receive_messages(Client, Count) ->
    lists:reverse(peer_receive_messages(Client, Count, [])).

peer_receive_messages(_Client, 0, Acc) ->
    Acc;
peer_receive_messages(Client, Count, Acc) ->
    case esock_gen_sctp:recv(Client, ?TIMEOUT) of
        {ok, {_Address, _Port, [#sctp_sndrcvinfo{} = Info], Payload}} when is_binary(Payload) ->
            Received = {
                Info#sctp_sndrcvinfo.stream, Info#sctp_sndrcvinfo.ppid, Payload
            },
            peer_receive_messages(Client, Count - 1, [Received | Acc]);
        {ok, _Event} ->
            peer_receive_messages(Client, Count, Acc);
        {error, _Reason} ->
            Acc
    end.

peer_extra_messages(Client) ->
    case esock_gen_sctp:recv(Client, ?QUIET) of
        {ok, {_Address, _Port, [#sctp_sndrcvinfo{} = Info], Payload}} when is_binary(Payload) ->
            Received = {
                Info#sctp_sndrcvinfo.stream, Info#sctp_sndrcvinfo.ppid, Payload
            },
            [Received | peer_extra_messages(Client)];
        {ok, _Event} ->
            peer_extra_messages(Client);
        {error, _Reason} ->
            []
    end.

%%%===================================================================
%%% Helpers
%%%===================================================================

flush() ->
    receive
        _Message -> flush()
    after 0 -> ok
    end.

%% All sockets are held open until every port has been allocated, so the
%% returned ports are distinct. Taking them one at a time lets the kernel
%% hand out the same port twice.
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
