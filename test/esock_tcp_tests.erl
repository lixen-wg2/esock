-module(esock_tcp_tests).

%% SCTP emulated over TCP, as gen_sctp users see it. The expected events and
%% errors are those of kernel SCTP on Linux.

-include_lib("eunit/include/eunit.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-define(LOOPBACK, {127, 0, 0, 1}).
-define(USER_ABORT, 3072).
-define(TIMEOUT, 5000).

esock_tcp_test_() ->
    Tests = [
        fun opens_emulated_sockets/0,
        fun negotiates_streams_and_exchanges_data/0,
        fun delivers_large_messages/0,
        fun delivers_in_order/0,
        fun fails_connect_to_closed_port/0,
        fun fails_connect_to_socket_not_listening/0,
        fun reports_assoc_id_of_failed_connectx/0,
        fun shuts_down_on_eof/0,
        fun aborts/0,
        fun aborts_on_close_with_linger_zero/0,
        fun shuts_down_when_owner_exits/0,
        fun peels_off_associations/0,
        fun passes_after_active_n/0,
        fun receives_passively/0,
        fun moves_messages_to_new_owner/0,
        fun shares_ports_with_reuseaddr/0,
        fun reports_status_and_options/0,
        fun reconnects_from_the_same_port/0,
        fun reconnects_from_the_same_port_after_abort/0,
        fun refuses_repeated_connects_at_once/0,
        fun fails_nonblocking_sends_while_the_peer_reads_nothing/0,
        fun blocks_senders_without_blocking_the_endpoint/0,
        fun rejects_invalid_option_values/0,
        fun delivers_nothing_from_a_failed_setopts/0,
        fun starts_passive_without_active_credit/0,
        fun connects_one_to_one_sockets_once/0,
        fun refuses_a_dead_owner/0,
        fun connects_to_ipv6_loopback/0,
        fun waits_for_the_old_shutdown_before_reconnecting/0,
        fun fails_queued_sends_beyond_the_negotiated_streams/0,
        fun stops_endpoints_with_the_registry/0,
        fun fails_open_without_registry/0,
        fun dispatches_through_esock_gen_sctp/0
    ],
    {setup, fun() -> {ok, _} = application:ensure_all_started(esock) end,
        fun(_) -> application:stop(esock) end, [
            {atom_to_list(element(2, erlang:fun_info(Test, name))), Test}
         || Test <- Tests
        ]}.

opens_emulated_sockets() ->
    S = open([]),
    ?assertMatch({'$inet', esock_tcp, _}, S),
    ok = esock_tcp:close(S).

negotiates_streams_and_exchanges_data() ->
    {L, Port} = listener([
        {active, true}, {sctp_initmsg, #sctp_initmsg{num_ostreams = 5, max_instreams = 3}}
    ]),
    C = open([{active, true}]),
    {ok, CPort} = inet:port(C),
    {ok, #sctp_assoc_change{
        state = comm_up, outbound_streams = 3, inbound_streams = 5, assoc_id = CId
    }} = esock_tcp:connect(C, ?LOOPBACK, Port, [{sctp_initmsg, #sctp_initmsg{num_ostreams = 4}}]),
    {sctp, L, ?LOOPBACK, CPort,
        {[], #sctp_assoc_change{
            state = comm_up, outbound_streams = 5, inbound_streams = 3, assoc_id = LId
        }}} = expect(),
    ok = esock_tcp:send(C, #sctp_sndrcvinfo{assoc_id = CId, stream = 2, ppid = 46}, <<"ping">>),
    ?assertMatch(
        {sctp, L, ?LOOPBACK, CPort, {
            [#sctp_sndrcvinfo{stream = 2, ppid = 46, assoc_id = LId}], <<"ping">>
        }},
        expect()
    ),
    ok = esock_tcp:send(L, LId, 4, [<<"po">>, "ng"]),
    ?assertMatch(
        {sctp, C, ?LOOPBACK, Port, {[#sctp_sndrcvinfo{stream = 4, assoc_id = CId}], <<"pong">>}},
        expect()
    ),
    ?assertEqual({error, einval}, esock_tcp:send(C, CId, 3, <<"beyond the streams">>)),
    ?assertEqual({error, epipe}, esock_tcp:send(C, CId + 1, 0, <<"no such association">>)),
    close([C, L]).

delivers_large_messages() ->
    {L, C, CId, _LId} = pair([]),
    Large = rand:bytes(250000),
    ok = esock_tcp:send(C, CId, 0, Large),
    ?assertMatch({ok, {_, _, [#sctp_sndrcvinfo{}], Large}}, esock_tcp:recv(L, ?TIMEOUT)),
    close([C, L]).

delivers_in_order() ->
    {L, C, CId, _LId} = pair([]),
    Bins = [integer_to_binary(N) || N <- lists:seq(1, 2000)],
    [ok = esock_tcp:send(C, CId, 0, Bin) || Bin <- Bins],
    Received = [Bin || _ <- Bins, {ok, {_, _, _, Bin}} <- [esock_tcp:recv(L, ?TIMEOUT)]],
    ?assertEqual(Bins, Received),
    close([C, L]).

fails_connect_to_closed_port() ->
    Port = closed_port(),
    C = open([]),
    {Time, Result} = timer:tc(esock_tcp, connect, [C, ?LOOPBACK, Port, [], ?TIMEOUT], millisecond),
    ?assertEqual({error, #sctp_assoc_change{state = cant_assoc, assoc_id = 0}}, Result),
    %% Like the ABORT that kernel SCTP gets back, not after INIT retries.
    ?assert(Time < 1000),
    close([C]).

fails_connect_to_socket_not_listening() ->
    S = open([]),
    {ok, Port} = inet:port(S),
    C = open([{active, true}]),
    ok = esock_tcp:connect_init(C, ?LOOPBACK, Port, []),
    ?assertMatch(
        {sctp, C, ?LOOPBACK, Port, {[], #sctp_assoc_change{state = cant_assoc, assoc_id = 0}}},
        expect()
    ),
    close([C, S]).

reports_assoc_id_of_failed_connectx() ->
    Port = closed_port(),
    C = open([{active, true}]),
    {ok, Id} = esock_tcp:connectx_init(C, [?LOOPBACK], Port, []),
    ?assertMatch(
        {sctp, C, ?LOOPBACK, Port, {[], #sctp_assoc_change{state = cant_assoc, assoc_id = Id}}},
        expect()
    ),
    close([C]).

shuts_down_on_eof() ->
    {L, C, CId, LId} = pair([{active, true}]),
    ok = esock_tcp:eof(C, #sctp_assoc_change{assoc_id = CId}),
    Events = [expect() || _ <- [1, 2, 3]],
    ?assertEqual(
        [
            {L, #sctp_shutdown_event{assoc_id = LId}},
            {L, #sctp_assoc_change{state = shutdown_comp, assoc_id = LId}}
        ],
        [{S, E} || {sctp, S, _, _, {[], E}} <- Events, S =:= L]
    ),
    ?assertEqual(
        [{C, #sctp_assoc_change{state = shutdown_comp, assoc_id = CId}}],
        [{S, E} || {sctp, S, _, _, {[], E}} <- Events, S =:= C]
    ),
    close([C, L]).

aborts() ->
    {L, C, CId, LId} = pair([{active, true}]),
    ok = esock_tcp:abort(C, #sctp_assoc_change{assoc_id = CId}),
    ?assertEqual(
        lists:sort([
            {C, #sctp_assoc_change{state = comm_lost, error = ?USER_ABORT, assoc_id = CId}},
            {L, #sctp_assoc_change{state = comm_lost, error = ?USER_ABORT, assoc_id = LId}}
        ]),
        lists:sort([{S, E} || {sctp, S, _, _, {[], E}} <- [expect(), expect()]])
    ),
    close([C, L]).

aborts_on_close_with_linger_zero() ->
    {L, C, _CId, LId} = pair([{active, true}]),
    ok = inet:setopts(C, [{linger, {true, 0}}]),
    ok = esock_tcp:close(C),
    ?assertMatch(
        {sctp, L, _, _,
            {[], #sctp_assoc_change{state = comm_lost, error = ?USER_ABORT, assoc_id = LId}}},
        expect()
    ),
    close([L]).

shuts_down_when_owner_exits() ->
    {L, Port} = listener([{active, true}]),
    Test = self(),
    Owner = spawn(fun() ->
        C = open([]),
        {ok, _} = esock_tcp:connect(C, ?LOOPBACK, Port, []),
        Test ! {self(), connected},
        receive
            stop -> ok
        end
    end),
    receive
        {Owner, connected} -> ok
    end,
    {sctp, L, _, _, {[], #sctp_assoc_change{state = comm_up, assoc_id = LId}}} = expect(),
    Owner ! stop,
    ?assertMatch({sctp, L, _, _, {[], #sctp_shutdown_event{assoc_id = LId}}}, expect()),
    ?assertMatch(
        {sctp, L, _, _, {[], #sctp_assoc_change{state = shutdown_comp, assoc_id = LId}}},
        expect()
    ),
    close([L]).

peels_off_associations() ->
    {L, Port} = listener([{active, true}]),
    C = open([]),
    {ok, CPort} = inet:port(C),
    {ok, Assoc} = esock_tcp:connect(C, ?LOOPBACK, Port, []),
    {sctp, L, _, _, {[], #sctp_assoc_change{state = comm_up} = Up}} = expect(),
    {ok, P} = esock_tcp:peeloff(L, Up),
    ok = esock_tcp:send(C, Assoc, 0, <<"to the peeled off socket">>),
    ?assertMatch({sctp, P, _, _, {[_], <<"to the peeled off socket">>}}, expect()),
    ?assertEqual({ok, [{?LOOPBACK, CPort}]}, esock_tcp:peernames(P)),
    ?assertEqual({ok, [{?LOOPBACK, Port}]}, esock_tcp:socknames(P, Up)),
    ?assertEqual({error, einval}, esock_tcp:peernames(L)),
    ?assertEqual({error, epipe}, esock_tcp:send(L, Up, 0, <<"from the listener">>)),
    %% A one-to-one socket ignores the association id.
    ok = esock_tcp:send(P, 0, 0, <<"back">>),
    ?assertMatch({ok, {_, Port, _, <<"back">>}}, esock_tcp:recv(C, ?TIMEOUT)),
    close([C, P, L]).

passes_after_active_n() ->
    {L, C, CId, _LId} = pair([]),
    ok = inet:setopts(L, [{active, 2}]),
    [ok = esock_tcp:send(C, CId, 0, Bin) || Bin <- [<<"1">>, <<"2">>, <<"3">>]],
    ?assertMatch({sctp, L, _, _, {_, <<"1">>}}, expect()),
    ?assertMatch({sctp, L, _, _, {_, <<"2">>}}, expect()),
    ?assertEqual({sctp_passive, L}, expect()),
    ?assertEqual({ok, [{active, false}]}, inet:getopts(L, [active])),
    ok = inet:setopts(L, [{active, once}]),
    ?assertMatch({sctp, L, _, _, {_, <<"3">>}}, expect()),
    close([C, L]).

receives_passively() ->
    {L, C, CId, LId} = pair([]),
    ?assertEqual({error, timeout}, esock_tcp:recv(L, 10)),
    Test = self(),
    spawn(fun() -> Test ! {recv, esock_tcp:recv(L, ?TIMEOUT)} end),
    ok = esock_tcp:send(C, CId, 1, <<"late">>),
    ?assertMatch(
        {recv, {ok, {?LOOPBACK, _, [#sctp_sndrcvinfo{stream = 1, assoc_id = LId}], <<"late">>}}},
        expect()
    ),
    ok = inet:setopts(L, [list]),
    ok = esock_tcp:send(C, CId, 0, <<"as a list">>),
    ?assertMatch({ok, {_, _, _, "as a list"}}, esock_tcp:recv(L, ?TIMEOUT)),
    ok = inet:setopts(L, [{active, true}]),
    ?assertEqual({error, einval}, esock_tcp:recv(L, 0)),
    close([C, L]).

moves_messages_to_new_owner() ->
    {L, C, CId, _LId} = pair([]),
    ok = inet:setopts(L, [{active, true}]),
    ok = esock_tcp:send(C, CId, 0, <<"first">>),
    ok = esock_tcp:send(C, CId, 0, <<"second">>),
    Test = self(),
    Owner = spawn(fun() ->
        Received = [
            receive
                {sctp, L, _, _, {_, Bin}} -> Bin
            end
         || _ <- [1, 2, 3]
        ],
        Test ! {self(), Received}
    end),
    timer:sleep(100),
    ?assertMatch(
        {error, not_owner}, run_as_other(fun() -> esock_tcp:controlling_process(L, self()) end)
    ),
    ok = esock_tcp:controlling_process(L, Owner),
    ok = esock_tcp:send(C, CId, 0, <<"third">>),
    ?assertEqual({Owner, [<<"first">>, <<"second">>, <<"third">>]}, expect()),
    close([C, L]).

shares_ports_with_reuseaddr() ->
    A = open([]),
    {ok, Port} = inet:port(A),
    ?assertEqual({error, eaddrinuse}, esock_tcp:open([{ip, ?LOOPBACK}, {port, Port}])),
    ok = esock_tcp:close(A),
    %% Closed ports can be bound again at once.
    B = open([{port, Port}, {reuseaddr, true}]),
    D = open([{port, Port}, {reuseaddr, true}]),
    ok = esock_tcp:listen(B, true),
    ?assertEqual({error, eaddrinuse}, esock_tcp:listen(D, true)),
    close([B, D]).

reports_status_and_options() ->
    {L, C, CId, _LId} = pair([]),
    ?assertMatch(
        {ok, [{sctp_status, #sctp_status{assoc_id = CId, state = established, outstrms = 10}}]},
        inet:getopts(C, [{sctp_status, #sctp_status{assoc_id = CId}}])
    ),
    ?assertEqual({ok, []}, inet:getopts(C, [{sctp_status, #sctp_status{assoc_id = CId + 1}}])),
    ok = inet:setopts(C, [{sctp_rtoinfo, #sctp_rtoinfo{assoc_id = CId, initial = 600}}]),
    ?assertMatch(
        {ok, [{sctp_rtoinfo, #sctp_rtoinfo{assoc_id = CId, initial = 600, min = 1000}}]},
        inet:getopts(C, [{sctp_rtoinfo, #sctp_rtoinfo{assoc_id = CId}}])
    ),
    ?assertMatch(
        {ok, [{sctp_rtoinfo, #sctp_rtoinfo{assoc_id = 0, initial = 3000}}]},
        inet:getopts(C, [sctp_rtoinfo])
    ),
    ?assertEqual({error, einval}, inet:setopts(C, [{no_such_option, true}])),
    ?assertMatch({ok, [{recv_cnt, 0}, {send_cnt, 0}]}, inet:getstat(C, [recv_cnt, send_cnt])),
    close([C, L]).

%% Connections are reset when they close, so the same ports can be
%% associated again at once rather than after TIME_WAIT.
reconnects_from_the_same_port() ->
    {L, Port} = listener([{active, true}]),
    C1 = open([]),
    {ok, CPort} = inet:port(C1),
    {ok, Assoc} = esock_tcp:connect(C1, ?LOOPBACK, Port, []),
    {sctp, L, _, CPort, {[], #sctp_assoc_change{state = comm_up}}} = expect(),
    ok = esock_tcp:eof(C1, Assoc),
    {sctp, L, _, CPort, {[], #sctp_shutdown_event{}}} = expect(),
    {sctp, L, _, CPort, {[], #sctp_assoc_change{state = shutdown_comp}}} = expect(),
    ok = esock_tcp:close(C1),
    C2 = open([{port, CPort}]),
    ?assertMatch(
        {ok, #sctp_assoc_change{state = comm_up}}, esock_tcp:connect(C2, ?LOOPBACK, Port, [])
    ),
    ?assertMatch({sctp, L, _, CPort, {[], #sctp_assoc_change{state = comm_up}}}, expect()),
    close([C2, L]).

reconnects_from_the_same_port_after_abort() ->
    {L, Port} = listener([{active, true}]),
    C1 = open([]),
    {ok, CPort} = inet:port(C1),
    {ok, Assoc} = esock_tcp:connect(C1, ?LOOPBACK, Port, []),
    {sctp, L, _, CPort, {[], #sctp_assoc_change{state = comm_up}}} = expect(),
    ok = esock_tcp:abort(C1, Assoc),
    {sctp, L, _, CPort, {[], #sctp_assoc_change{state = comm_lost, error = ?USER_ABORT}}} =
        expect(),
    ok = esock_tcp:close(C1),
    C2 = open([{port, CPort}]),
    ?assertMatch(
        {ok, #sctp_assoc_change{state = comm_up}}, esock_tcp:connect(C2, ?LOOPBACK, Port, [])
    ),
    ?assertMatch({sctp, L, _, CPort, {[], #sctp_assoc_change{state = comm_up}}}, expect()),
    close([C2, L]).

%% A socket that retries an association that a peer refuses gets the refusal
%% at once every time, as kernel SCTP gets an ABORT.
refuses_repeated_connects_at_once() ->
    S = open([]),
    {ok, Port} = inet:port(S),
    C = open([]),
    [
        begin
            {Time, Result} = timer:tc(
                esock_tcp, connect, [C, ?LOOPBACK, Port, [], ?TIMEOUT], millisecond
            ),
            ?assertMatch({error, #sctp_assoc_change{state = cant_assoc}}, Result),
            ?assert(Time < 1000),
            timer:sleep(100)
        end
     || _ <- lists:seq(1, 4)
    ],
    close([C, S]).

%% A peer that reads nothing holds the sender back, as the receive window of
%% SCTP does. A non-blocking send then fails until the peer reads again.
fails_nonblocking_sends_while_the_peer_reads_nothing() ->
    {L, C, CId, _LId} = pair([]),
    ok = inet:setopts(C, [{non_block_send, true}]),
    Chunk = binary:copy(<<"n">>, 65536),
    Sent = send_until_eagain(C, CId, Chunk, 0),
    ?assert(Sent > 0),
    [{ok, {_, _, _, Chunk}} = esock_tcp:recv(L, ?TIMEOUT) || _ <- lists:seq(1, Sent)],
    ?assertEqual(ok, esock_tcp:send(C, CId, 0, <<"again">>)),
    ?assertMatch({ok, {_, _, _, <<"again">>}}, esock_tcp:recv(L, ?TIMEOUT)),
    close([C, L]).

%% A blocking send waits for the peer to read without keeping the endpoint
%% from serving other requests, and the messages arrive in order.
blocks_senders_without_blocking_the_endpoint() ->
    {L, C, CId, _LId} = pair([]),
    Chunk = binary:copy(<<"b">>, 65536),
    Count = 300,
    Test = self(),
    Sender = spawn_link(fun() ->
        [ok = esock_tcp:send(C, CId, 0, <<I:32, Chunk/binary>>) || I <- lists:seq(1, Count)],
        Test ! {self(), sent}
    end),
    receive
        {Sender, sent} -> error(sender_not_blocked)
    after 1000 -> ok
    end,
    ?assertEqual({ok, [{active, false}]}, inet:getopts(C, [active])),
    Received = [
        I
     || _ <- lists:seq(1, Count),
        {ok, {_, _, _, <<I:32, _/binary>>}} <- [esock_tcp:recv(L, ?TIMEOUT)]
    ],
    ?assertEqual(lists:seq(1, Count), Received),
    receive
        {Sender, sent} -> ok
    after ?TIMEOUT -> error(sender_still_blocked)
    end,
    close([C, L]).

rejects_invalid_option_values() ->
    ?assertError(badarg, esock_tcp:open([{ip, ?LOOPBACK}, {sctp_events, false}])),
    {L, C, CId, LId} = pair([]),
    ?assertEqual({error, einval}, inet:setopts(L, [{sctp_events, false}])),
    ?assertEqual({error, einval}, inet:setopts(L, [{recbuf, -1}])),
    ok = esock_tcp:send(C, CId, 0, <<"still up">>),
    ?assertMatch(
        {ok, {_, _, [#sctp_sndrcvinfo{assoc_id = LId}], <<"still up">>}},
        esock_tcp:recv(L, ?TIMEOUT)
    ),
    close([C, L]).

%% Options apply all together or not at all, so a rejected one keeps the
%% others from delivering anything.
delivers_nothing_from_a_failed_setopts() ->
    {L, C, CId, _LId} = pair([]),
    ok = esock_tcp:send(C, CId, 0, <<"queued">>),
    ok = wait_until(fun() -> inet:getstat(L, [recv_cnt]) =:= {ok, [{recv_cnt, 1}]} end),
    ?assertEqual({error, einval}, inet:setopts(L, [{active, true}, {no_such_option, true}])),
    receive
        {sctp, L, _, _, _} = Delivered -> error({delivered, Delivered})
    after 100 -> ok
    end,
    ?assertMatch({ok, {_, _, _, <<"queued">>}}, esock_tcp:recv(L, ?TIMEOUT)),
    ?assertEqual({error, timeout}, esock_tcp:recv(L, 100)),
    close([C, L]).

starts_passive_without_active_credit() ->
    S = open([{active, 0}]),
    ?assertEqual({sctp_passive, S}, expect()),
    ?assertEqual({ok, [{active, false}]}, inet:getopts(S, [active])),
    close([S]).

connects_one_to_one_sockets_once() ->
    {L, Port} = listener([]),
    C = open([{type, stream}]),
    ?assertMatch(
        {ok, #sctp_assoc_change{state = comm_up}}, esock_tcp:connect(C, ?LOOPBACK, Port, [])
    ),
    ?assertEqual({error, eisconn}, esock_tcp:connect(C, ?LOOPBACK, Port, [])),
    close([C, L]).

refuses_a_dead_owner() ->
    S = open([]),
    {Dead, Monitor} = spawn_monitor(fun() -> ok end),
    receive
        {'DOWN', Monitor, process, Dead, _} -> ok
    end,
    ?assertEqual({error, badarg}, esock_tcp:controlling_process(S, Dead)),
    close([S]).

%% Names resolve in the family of the socket.
connects_to_ipv6_loopback() ->
    case esock_tcp:open([{ip, {0, 0, 0, 0, 0, 0, 0, 1}}]) of
        {ok, L} ->
            ok = esock_tcp:listen(L, true),
            {ok, Port} = inet:port(L),
            {ok, C} = esock_tcp:open([inet6]),
            ?assertMatch(
                {ok, #sctp_assoc_change{state = comm_up}}, esock_tcp:connect(C, loopback, Port, [])
            ),
            close([C, L]);
        {error, _} ->
            %% The host has no IPv6 loopback.
            ok
    end.

%% A new socket on the port of a closed one, that connects to the same peer
%% at once, waits for the shutdown of the old association instead of cutting
%% it short.
waits_for_the_old_shutdown_before_reconnecting() ->
    {L, Port} = listener([{active, true}]),
    C1 = open([]),
    {ok, CPort} = inet:port(C1),
    {ok, _} = esock_tcp:connect(C1, ?LOOPBACK, Port, []),
    {sctp, L, _, CPort, {[], #sctp_assoc_change{state = comm_up, assoc_id = Old}}} = expect(),
    ok = esock_tcp:close(C1),
    C2 = open([{port, CPort}]),
    ?assertMatch(
        {ok, #sctp_assoc_change{state = comm_up}}, esock_tcp:connect(C2, ?LOOPBACK, Port, [])
    ),
    ?assertMatch(
        [
            #sctp_shutdown_event{assoc_id = Old},
            #sctp_assoc_change{state = shutdown_comp, assoc_id = Old},
            #sctp_assoc_change{state = comm_up}
        ],
        [Event || {sctp, Sock, _, CPort, {[], Event}} <- [expect(), expect(), expect()], Sock =:= L]
    ),
    close([C2, L]).

%% A message sent before the association came up, on a stream that the peer
%% turned out not to take, fails as SCTP reports it.
fails_queued_sends_beyond_the_negotiated_streams() ->
    {L, Port} = listener([{sctp_initmsg, #sctp_initmsg{max_instreams = 2}}]),
    C = open([{active, true}]),
    {ok, Id} = esock_tcp:connectx_init(C, [?LOOPBACK], Port, []),
    SndRcvInfo = #sctp_sndrcvinfo{assoc_id = Id, stream = 5, ppid = 7},
    case esock_tcp:send(C, SndRcvInfo, <<"too far">>) of
        ok ->
            ?assertMatch(
                {sctp, C, _, _, {[], #sctp_assoc_change{state = comm_up, outbound_streams = 2}}},
                expect()
            ),
            ?assertMatch(
                {sctp, C, _, _,
                    {[], #sctp_send_failed{
                        error = 256, info = #sctp_sndrcvinfo{stream = 5}, data = <<"too far">>
                    }}},
                expect()
            );
        {error, einval} ->
            %% The association came up before the send.
            ok
    end,
    close([C, L]).

%% The registry and the endpoints it knows restart together, so no endpoint
%% that the registry forgot keeps its port bound.
stops_endpoints_with_the_registry() ->
    Test = self(),
    Owner = spawn_link(fun() ->
        process_flag(trap_exit, true),
        {ok, {'$inet', esock_tcp, {Endpoint, _Port}}} = esock_tcp:open([{ip, ?LOOPBACK}]),
        Test ! {self(), Endpoint},
        receive
            stop -> ok
        end
    end),
    Endpoint =
        receive
            {Owner, Pid} -> Pid
        end,
    Monitor = erlang:monitor(process, Endpoint),
    exit(whereis(esock_tcp_registry), kill),
    receive
        {'DOWN', Monitor, process, Endpoint, _} -> ok
    after ?TIMEOUT -> error(endpoint_survived)
    end,
    Owner ! stop,
    ok = wait_until(fun() -> is_pid(whereis(esock_tcp_registry)) end).

fails_open_without_registry() ->
    ok = supervisor:terminate_child(esock_sup, esock_tcp_registry),
    try
        ?assertEqual({error, socket_stopping}, esock_tcp:open([{ip, ?LOOPBACK}]))
    after
        {ok, _Registry} = supervisor:restart_child(esock_sup, esock_tcp_registry)
    end.

dispatches_through_esock_gen_sctp() ->
    ok = application:set_env(esock, default_backend, tcp),
    try
        ?assert(esock_gen_sctp:emulated()),
        {ok, L} = esock_gen_sctp:open([{ip, ?LOOPBACK}]),
        ?assertMatch({'$inet', esock_tcp, _}, L),
        ok = esock_gen_sctp:listen(L, true),
        {ok, Port} = inet:port(L),
        {ok, C} = esock_gen_sctp:open([{ip, ?LOOPBACK}]),
        {ok, #sctp_assoc_change{assoc_id = CId}} = esock_gen_sctp:connect(C, ?LOOPBACK, Port, []),
        {ok, {_, _, [], #sctp_assoc_change{state = comm_up, assoc_id = LId}}} =
            esock_gen_sctp:recv(L, ?TIMEOUT),
        ok = esock_gen_sctp:send(C, #sctp_sndrcvinfo{assoc_id = CId, ppid = 3}, <<"data">>),
        ?assertMatch(
            {ok, {_, _, [#sctp_sndrcvinfo{ppid = 3}], <<"data">>}}, esock_gen_sctp:recv(L, ?TIMEOUT)
        ),
        ?assertMatch(
            {ok, [{sctp_status, #sctp_status{state = established}}]},
            esock_gen_sctp:getopts(L, [{sctp_status, #sctp_status{assoc_id = LId}}])
        ),
        ?assertMatch({ok, [{?LOOPBACK, _}]}, esock_gen_sctp:peernames(L, LId)),
        {ok, C2} = esock_gen_sctp:open([{ip, ?LOOPBACK}]),
        SockAddr = #{family => inet, addr => ?LOOPBACK, port => Port},
        ?assertMatch(
            {ok, #sctp_assoc_change{state = comm_up}}, esock_gen_sctp:connect(C2, SockAddr, [])
        ),
        ok = esock_gen_sctp:close(C2),
        ok = esock_gen_sctp:close(C),
        ok = esock_gen_sctp:close(L)
    after
        application:set_env(esock, default_backend, gen_sctp)
    end.

%%% ============================================================================
%%% Helpers
%%% ============================================================================

open(Opts) ->
    {ok, S} = esock_tcp:open([{ip, ?LOOPBACK} | Opts]),
    S.

listener(Opts) ->
    S = open(Opts),
    ok = esock_tcp:listen(S, true),
    {ok, Port} = inet:port(S),
    {S, Port}.

%% A passive listener and a client with an association between them.
pair(Opts) ->
    {L, Port} = listener(Opts),
    C = open(Opts),
    {ok, #sctp_assoc_change{assoc_id = CId}} = esock_tcp:connect(C, ?LOOPBACK, Port, []),
    LId =
        case proplists:get_value(active, Opts, false) of
            false ->
                {ok, {_, _, [], #sctp_assoc_change{state = comm_up, assoc_id = Id}}} =
                    esock_tcp:recv(L, ?TIMEOUT),
                Id;
            _ ->
                {sctp, L, _, _, {[], #sctp_assoc_change{state = comm_up, assoc_id = Id}}} =
                    expect(),
                Id
        end,
    {L, C, CId, LId}.

send_until_eagain(C, CId, Chunk, Sent) when Sent < 2000 ->
    case esock_tcp:send(C, CId, 0, Chunk) of
        ok -> send_until_eagain(C, CId, Chunk, Sent + 1);
        {error, eagain} -> Sent
    end.

wait_until(Predicate) ->
    wait_until(Predicate, 100).

wait_until(_Predicate, 0) ->
    {error, timeout};
wait_until(Predicate, Attempts) ->
    case Predicate() of
        true ->
            ok;
        false ->
            timer:sleep(20),
            wait_until(Predicate, Attempts - 1)
    end.

closed_port() ->
    {ok, T} = gen_tcp:listen(0, [{ip, ?LOOPBACK}]),
    {ok, Port} = inet:port(T),
    ok = gen_tcp:close(T),
    Port.

run_as_other(Fun) ->
    Test = self(),
    spawn(fun() -> Test ! {other, Fun()} end),
    receive
        {other, Result} -> Result
    after ?TIMEOUT -> error(timeout)
    end.

expect() ->
    receive
        Message -> Message
    after ?TIMEOUT -> error(no_message)
    end.

%% Messages that the sockets delivered before they closed would otherwise
%% reach the next test.
close(Sockets) ->
    [ok = esock_tcp:close(S) || S <- Sockets],
    lists:foreach(fun flush/1, Sockets).

flush(S) ->
    receive
        {sctp, S, _, _, _} -> flush(S);
        {sctp_passive, S} -> flush(S)
    after 0 ->
        ok
    end.
