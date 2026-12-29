-module(esock_tests).

-include_lib("eunit/include/eunit.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-define(TIMEOUT, 5000).
-define(LOOPBACK, {127, 0, 0, 1}).

shared_socket_test_() ->
    test_case(fun shared_socket/0).

ephemeral_sockets_are_distinct_test_() ->
    test_case(fun ephemeral_sockets_are_distinct/0).

socket_configuration_conflict_test_() ->
    test_case(fun socket_configuration_conflict/0).

interacting_socket_options_keep_their_order_test_() ->
    test_case(fun interacting_socket_options_keep_their_order/0).

lease_owner_cleanup_test_() ->
    test_case(fun lease_owner_cleanup/0).

stop_linger_test_() ->
    test_case(fun stop_linger/0).

dead_listener_port_stops_socket_test_() ->
    kernel_test_case(fun dead_listener_port_stops_socket/0).

reopen_while_listener_is_stopping_test_() ->
    kernel_test_case(fun reopen_while_listener_is_stopping/0).

registry_rejects_unexpected_call_test_() ->
    test_case(fun registry_rejects_unexpected_call/0).

registry_restart_stops_registered_sockets_test_() ->
    test_case(fun registry_restart_stops_registered_sockets/0).

open_without_registry_returns_error_test_() ->
    test_case(fun open_without_registry_returns_error/0).

registry_survives_a_socket_crash_during_acquire_test_() ->
    test_case(fun registry_survives_a_socket_crash_during_acquire/0).

socket_crash_during_a_call_returns_an_error_test_() ->
    test_case(fun socket_crash_during_a_call_returns_an_error/0).

malformed_options_leave_shared_processes_running_test_() ->
    test_case(fun malformed_options_leave_shared_processes_running/0).

raising_options_leave_the_listener_running_test_() ->
    kernel_test_case(fun() -> raising_options_leave_the_listener_running(gen_sctp) end).

socket_raising_options_leave_the_listener_running_test_() ->
    socket_test_case(fun() -> raising_options_leave_the_listener_running(socket) end).

fixed_peer_routing_test_() ->
    test_case(fun fixed_peer_routing/0).

pending_accept_is_limited_to_acceptor_test_() ->
    test_case(fun pending_accept_is_limited_to_acceptor/0).

direct_association_owner_test_() ->
    test_case(fun direct_association_owner/0).

peeled_close_notifies_peer_test_() ->
    test_case(fun peeled_close_notifies_peer/0).

peeled_socket_close_notifies_peer_test_() ->
    socket_test_case(fun() -> peeled_close_notifies_peer(socket) end).

isolated_association_owners_test_() ->
    test_case(fun isolated_association_owners/0).

late_peer_registration_test_() ->
    test_case(fun late_peer_registration/0).

explicit_listener_test_() ->
    test_case(fun explicit_listener/0).

shared_listener_lease_test_() ->
    test_case(fun shared_listener_lease/0).

socket_shared_listener_lease_test_() ->
    socket_test_case(fun() -> shared_listener_lease(socket) end).

reject_unmatched_association_test_() ->
    test_case(fun reject_unmatched_association/0).

pending_association_timeout_test_() ->
    test_case(fun pending_association_timeout/0).

pending_association_limit_test_() ->
    test_case(fun pending_association_limit/0).

awaiting_accept_does_not_consume_the_backlog_test_() ->
    test_case(fun awaiting_accept_does_not_consume_the_backlog/0).

infinite_pending_timeout_test_() ->
    test_case(fun infinite_pending_timeout/0).

late_registration_gets_a_fresh_accept_window_test_() ->
    test_case(fun late_registration_gets_a_fresh_accept_window/0).

unaccepted_association_is_closed_after_the_handoff_wait_test_() ->
    test_case(fun unaccepted_association_is_closed_after_the_handoff_wait/0).

overlapping_peer_registration_test_() ->
    test_case(fun overlapping_peer_registration/0).

dead_acceptor_is_removed_test_() ->
    test_case(fun dead_acceptor_is_removed/0).

outgoing_association_test_() ->
    test_case(fun outgoing_association/0).

outgoing_address_failover_test_() ->
    test_case(fun outgoing_address_failover/0).

canceled_connect_can_retry_test_() ->
    test_case(fun canceled_connect_can_retry/0).

multiple_outgoing_associations_test_() ->
    test_case(fun multiple_outgoing_associations/0).

default_send_parameters_test_() ->
    test_case(fun default_send_parameters/0).

socket_backend_incoming_test_() ->
    socket_test_case(fun socket_backend_incoming/0).

socket_backend_outgoing_test_() ->
    socket_test_case(fun socket_backend_outgoing/0).

socket_backend_failed_connect_can_retry_test_() ->
    socket_test_case(fun socket_backend_failed_connect_can_retry/0).

socket_backend_address_failover_test_() ->
    socket_test_case(fun socket_backend_address_failover/0).

socket_backend_canceled_connect_can_retry_test_() ->
    socket_test_case(fun socket_backend_canceled_connect_can_retry/0).

socket_backend_multiple_outgoing_associations_test_() ->
    socket_test_case(fun socket_backend_multiple_outgoing_associations/0).

socket_backend_active_n_test_() ->
    socket_test_case(fun socket_backend_active_n/0).

split_record_costs_one_credit_test_() ->
    test_case(fun split_record_costs_one_credit/0).

socket_split_record_costs_one_credit_test_() ->
    socket_test_case(fun() -> split_record_costs_one_credit(socket) end).

socket_backend_large_record_once_test_() ->
    socket_test_case(fun() -> socket_backend_large_records(once) end).

socket_backend_large_record_active_n_test_() ->
    socket_test_case(fun() -> socket_backend_large_records(2) end).

socket_backend_partial_record_reset_test_() ->
    socket_test_case(fun socket_backend_partial_record_reset/0).

socket_backend_partial_record_metadata_test_() ->
    socket_test_case(fun socket_backend_partial_record_metadata/0).

socket_backend_partial_record_limit_test_() ->
    socket_test_case(fun socket_backend_partial_record_limit/0).

socket_backend_queued_reactivation_test_() ->
    socket_test_case(fun socket_backend_queued_reactivation/0).

reserved_connect_options_test_() ->
    test_case(fun() -> reserved_connect_options(esock_gen_sctp:default_backend()) end).

socket_reserved_connect_options_test_() ->
    socket_test_case(fun() -> reserved_connect_options(socket) end).

socket_backend_reactivation_test_() ->
    socket_test_case(fun socket_backend_reactivation/0).

socket_backend_default_send_parameters_test_() ->
    socket_test_case(fun socket_backend_default_send_parameters/0).

unsupported_socket_backend_test_() ->
    case esock_socket_api:supported() of
        true -> [];
        false -> test_case(fun unsupported_socket_backend/0)
    end.

invalid_socket_options_test_() ->
    test_case(fun invalid_socket_options/0).

reserved_association_options_test_() ->
    test_case(fun() -> reserved_association_options(esock_gen_sctp:default_backend()) end).

socket_reserved_association_options_test_() ->
    socket_test_case(fun() -> reserved_association_options(socket) end).

unleased_socket_releases_its_port_test_() ->
    {timeout, 10, test_case(fun unleased_socket_releases_its_port/0)}.

port_in_use_test_() ->
    test_case(fun port_in_use/0).

tcp_fixed_peer_routing_test_() ->
    test_case(fun tcp_fixed_peer_routing/0).

tcp_late_peer_registration_test_() ->
    test_case(fun tcp_late_peer_registration/0).

tcp_explicit_listener_test_() ->
    test_case(fun tcp_explicit_listener/0).

tcp_reject_unmatched_connection_test_() ->
    test_case(fun tcp_reject_unmatched_connection/0).

tcp_pending_connection_limits_test_() ->
    test_case(fun tcp_pending_connection_limits/0).

tcp_outgoing_connection_test_() ->
    test_case(fun tcp_outgoing_connection/0).

tcp_multiple_outgoing_connections_test_() ->
    test_case(fun tcp_multiple_outgoing_connections/0).

tcp_outgoing_address_failover_test_() ->
    test_case(fun tcp_outgoing_address_failover/0).

tcp_canceled_connect_can_retry_test_() ->
    test_case(fun tcp_canceled_connect_can_retry/0).

tcp_lease_owner_cleanup_test_() ->
    test_case(fun tcp_lease_owner_cleanup/0).

tcp_dead_acceptor_stops_socket_test_() ->
    test_case(fun tcp_dead_acceptor_stops_socket/0).

tcp_port_in_use_test_() ->
    test_case(fun tcp_port_in_use/0).

test_case(Test) ->
    {setup, fun setup/0, fun teardown/1, fun(_State) -> Test end}.

socket_test_case(Test) ->
    case esock_socket_api:supported() andalso esock_gen:kernel_peers() of
        true -> test_case(Test);
        false -> []
    end.

%% Tests of how esock handles the port of a kernel SCTP socket.
kernel_test_case(Test) ->
    case esock_gen:kernel_peers() of
        true -> test_case(Test);
        false -> []
    end.

setup() ->
    esock_gen:start_esock().

teardown(_State) ->
    ok = application:stop(esock).

%% A caller that cannot have the port it asked for is told why by the
%% operating system, not how esock supervises the socket it could not
%% start. The reason has to be matchable for a caller to retry or fail.
port_in_use() ->
    {ok, Taken} = esock_gen_sctp:open([{ip, ?LOOPBACK}, {port, 0}]),
    {ok, Port} = inet:port(Taken),
    ?assertMatch(
        {error, {open, eaddrinuse}},
        esock:open(#{local_addrs => [?LOOPBACK], local_port => Port})
    ),
    ok = esock_gen_sctp:close(Taken).

%% A socket that is started but never leased has nothing that will ever
%% release it, so it stops by itself. Otherwise a caller that fails
%% between starting and acquiring would leave the port bound by a process
%% nothing refers to, and the port could never be opened again.
unleased_socket_releases_its_port() ->
    Port = free_port(),
    Options = #{local_addrs => [?LOOPBACK], local_port => Port},
    {ok, _Key, Config} = esock_socket:normalize_config(Options),
    {ok, Pid} = esock_socket_sup:start_socket(Config),
    Monitor = erlang:monitor(process, Pid),
    receive
        {'DOWN', Monitor, process, Pid, _Reason} -> ok
    after 5000 -> error(unleased_socket_was_retained)
    end,
    {ok, Socket} = esock:open(Options),
    ok = esock:release(Socket).

shared_socket() ->
    Port = free_port(),
    Options = #{local_addrs => [?LOOPBACK], local_port => Port},
    {ok, Socket1} = esock:open(Options),
    {ok, Socket2} = esock:open(Options),
    ?assertEqual(esock:socket_id(Socket1), esock:socket_id(Socket2)),
    ?assertEqual({ok, {[?LOOPBACK], Port}}, esock:socknames(Socket1)),
    SocketPid = esock:socket_id(Socket1),
    ok = esock:release(Socket1),
    ?assert(is_process_alive(SocketPid)),
    ok = esock:release(Socket2),
    ok = wait_until(fun() -> not is_process_alive(SocketPid) end).

ephemeral_sockets_are_distinct() ->
    Options = #{local_addrs => [?LOOPBACK], local_port => 0},
    {ok, Socket1} = esock:open(Options),
    {ok, Socket2} = esock:open(Options),
    ?assertNotEqual(esock:socket_id(Socket1), esock:socket_id(Socket2)),
    {ok, {[?LOOPBACK], Port1}} = esock:socknames(Socket1),
    {ok, {[?LOOPBACK], Port2}} = esock:socknames(Socket2),
    ?assert(Port1 > 0),
    ?assert(Port2 > 0),
    ?assertNotEqual(Port1, Port2),
    ok = esock:release(Socket1),
    ok = esock:release(Socket2).

socket_configuration_conflict() ->
    Port = free_port(),
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => Port,
        pending_timeout => 100
    }),
    ?assertMatch(
        {error, {socket_option_conflict, _, _}},
        esock:open(#{
            local_addrs => [?LOOPBACK],
            local_port => Port,
            pending_timeout => 200
        })
    ),
    ?assertMatch(
        {error,
            {socket_option_conflict, #{reject_unmatched := false}, #{reject_unmatched := true}}},
        esock:open(#{
            local_addrs => [?LOOPBACK],
            local_port => Port,
            pending_timeout => 100,
            reject_unmatched => true
        })
    ),
    ?assertMatch(
        {error, {socket_option_conflict, #{stop_linger := 1000}, #{stop_linger := 0}}},
        esock:open(#{
            local_addrs => [?LOOPBACK],
            local_port => Port,
            pending_timeout => 100,
            stop_linger => 0
        })
    ),
    ok = esock:release(Socket).

%% recbuf also raises the gen_sctp driver buffer, so the order buffer and
%% recbuf are written in decides the buffer the listener reads with. A
%% lease that moves an unrelated option shares the socket, while one that
%% swaps buffer and recbuf asks for a different socket.
interacting_socket_options_keep_their_order() ->
    Port = free_port(),
    Options = #{local_addrs => [?LOOPBACK], local_port => Port},
    {ok, Socket} = esock:open(Options#{
        socket_options => [{buffer, 8192}, {sctp_nodelay, true}, {recbuf, 65536}]
    }),
    {ok, Reordered} = esock:open(Options#{
        socket_options => [{sctp_nodelay, true}, {buffer, 8192}, {recbuf, 65536}]
    }),
    ?assertEqual(esock:socket_id(Socket), esock:socket_id(Reordered)),
    ?assertMatch(
        {error, {socket_option_conflict, _, _}},
        esock:open(Options#{
            socket_options => [{recbuf, 65536}, {sctp_nodelay, true}, {buffer, 8192}]
        })
    ),
    ok = esock:release(Reordered),
    ok = esock:release(Socket).

lease_owner_cleanup() ->
    Parent = self(),
    Port = free_port(),
    Owner = spawn(fun() ->
        {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => Port}),
        Parent ! {owned_socket, Socket},
        receive
            stop -> ok
        end
    end),
    Socket =
        receive
            {owned_socket, Value} -> Value
        after ?TIMEOUT ->
            error(owner_open_timeout)
        end,
    SocketPid = esock:socket_id(Socket),
    Monitor = erlang:monitor(process, Owner),
    Owner ! stop,
    receive
        {'DOWN', Monitor, process, Owner, normal} -> ok
    after ?TIMEOUT ->
        error(owner_stop_timeout)
    end,
    ok = wait_until(fun() -> not is_process_alive(SocketPid) end).

%% A socket whose last lease is released stays open for its stop_linger, so
%% a lease taken in that time gets the same socket. Without a linger, the
%% port can be opened again at once, with other options too.
stop_linger() ->
    Port = free_port(),
    Options = #{local_addrs => [?LOOPBACK], local_port => Port, stop_linger => 200},
    {ok, Socket} = esock:open(Options),
    SocketPid = esock:socket_id(Socket),
    ok = esock:release(Socket),
    {ok, Again} = esock:open(Options),
    ?assertEqual(SocketPid, esock:socket_id(Again)),
    ok = esock:release(Again),
    ok = wait_until(fun() -> not is_process_alive(SocketPid) end),
    {ok, Immediate} = esock:open(Options#{stop_linger => 0}),
    ok = esock:release(Immediate),
    {ok, Other} = esock:open(Options#{stop_linger => 0, pending_timeout => 100}),
    ?assertNotEqual(esock:socket_id(Immediate), esock:socket_id(Other)),
    ok = esock:release(Other).

dead_listener_port_stops_socket() ->
    Port = free_port(),
    Options = #{local_addrs => [?LOOPBACK], local_port => Port},
    {ok, Socket} = esock:open(Options),
    SocketPid = esock:socket_id(Socket),
    {links, Links} = process_info(SocketPid, links),
    [ListenerPort] = [Link || Link <- Links, is_port(Link)],
    Monitor = erlang:monitor(process, SocketPid),
    SocketPid ! {'EXIT', ListenerPort, closed},
    receive
        {'DOWN', Monitor, process, SocketPid, {shutdown, {socket_closed, closed}}} -> ok
    after ?TIMEOUT ->
        error(listener_did_not_stop)
    end,
    {ok, Replacement} = esock:open(Options),
    ok = esock:release(Replacement).

%% A stopping listener is still the registry's socket for its port until
%% the registry sees it go down. Opening that port in the meantime must
%% start a replacement rather than crash the registry, which would take
%% every other listener down with it.
reopen_while_listener_is_stopping() ->
    Port = free_port(),
    Options = #{local_addrs => [?LOOPBACK], local_port => Port},
    {ok, Unrelated} = esock:open(#{local_addrs => [?LOOPBACK], local_port => 0}),
    {ok, Socket} = esock:open(Options),
    SocketPid = esock:socket_id(Socket),
    Registry = whereis(esock_registry),
    SocketSupervisor = whereis(esock_socket_sup),
    {links, Links} = process_info(SocketPid, links),
    [ListenerPort] = [Link || Link <- Links, is_port(Link)],
    ok = sys:suspend(SocketPid),
    SocketPid ! {'EXIT', ListenerPort, closed},
    Parent = self(),
    Opener = spawn(fun() ->
        Parent ! {reopened, self(), catch esock:open(Options)},
        receive
            stop -> ok
        end
    end),
    ok = wait_until(fun() -> acquire_queued(SocketPid) end),
    ok = sys:resume(SocketPid),
    Reopened =
        receive
            {reopened, Opener, Result} -> Result
        after ?TIMEOUT ->
            error(reopen_timeout)
        end,
    ?assertMatch({ok, _}, Reopened),
    {ok, Replacement} = Reopened,
    ?assertNotEqual(SocketPid, esock:socket_id(Replacement)),
    ?assertEqual(Registry, whereis(esock_registry)),
    ?assertEqual(SocketSupervisor, whereis(esock_socket_sup)),
    ?assert(is_process_alive(esock:socket_id(Unrelated))),
    ok = esock:release(Replacement),
    Opener ! stop,
    ok = esock:release(Unrelated).

%% Whether a call to acquire a lease is waiting in the socket's mailbox.
acquire_queued(SocketPid) ->
    call_queued(SocketPid, acquire).

%% Whether a call of this kind is waiting in the socket's mailbox.
call_queued(SocketPid, Kind) ->
    {messages, Messages} = process_info(SocketPid, messages),
    lists:any(
        fun
            ({'$gen_call', _From, Request}) when element(1, Request) =:= Kind -> true;
            (_Message) -> false
        end,
        Messages
    ).

%% A listener can stop for a reason of its own while the registry waits on
%% it for a lease. The registry must answer with a replacement rather than
%% crash, which would take every other listener down with it.
registry_survives_a_socket_crash_during_acquire() ->
    Port = free_port(),
    Options = #{local_addrs => [?LOOPBACK], local_port => Port},
    {ok, Unrelated} = esock:open(#{local_addrs => [?LOOPBACK], local_port => 0}),
    {ok, Socket} = esock:open(Options),
    SocketPid = esock:socket_id(Socket),
    Registry = whereis(esock_registry),
    ok = sys:suspend(SocketPid),
    Parent = self(),
    Opener = spawn(fun() ->
        Parent ! {reopened, self(), outcome(fun() -> esock:open(Options) end)},
        receive
            stop -> ok
        end
    end),
    ok = wait_until(fun() -> acquire_queued(SocketPid) end),
    ok = sys:terminate(SocketPid, crashed),
    Reopened =
        receive
            {reopened, Opener, Result} -> Result
        after ?TIMEOUT ->
            error(reopen_timeout)
        end,
    ?assertMatch({ok, _}, Reopened),
    {ok, Replacement} = Reopened,
    ?assertNotEqual(SocketPid, esock:socket_id(Replacement)),
    ?assertEqual(Registry, whereis(esock_registry)),
    ?assert(is_process_alive(esock:socket_id(Unrelated))),
    ok = esock:release(Replacement),
    Opener ! stop,
    ok = esock:release(Unrelated).

%% A lease holder waiting on a listener that stops is told the socket is
%% stopping, whatever the reason, instead of being crashed by the call.
socket_crash_during_a_call_returns_an_error() ->
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => free_port()}),
    SocketPid = esock:socket_id(Socket),
    ok = sys:suspend(SocketPid),
    Parent = self(),
    Caller = spawn(fun() ->
        Register = fun() -> esock:register_peer(Socket, #{remote_port => 2905}) end,
        Parent ! {registered, self(), outcome(Register)}
    end),
    ok = wait_until(fun() -> call_queued(SocketPid, register_peer) end),
    ok = sys:terminate(SocketPid, crashed),
    receive
        {registered, Caller, Result} ->
            ?assertEqual({error, socket_stopping}, Result)
    after ?TIMEOUT ->
        error(register_timeout)
    end.

%% A caller's malformed options are its own error. The registry and the
%% listener are shared, so they answer it and keep serving everyone else.
malformed_options_leave_shared_processes_running() ->
    Port = free_port(),
    Options = #{local_addrs => [?LOOPBACK], local_port => Port},
    {ok, Socket} = esock:open(Options),
    Registry = whereis(esock_registry),
    SocketPid = esock:socket_id(Socket),
    Malformed = [{sctp_nodelay, true} | malformed],
    Remote = #{remote_addrs => [?LOOPBACK], remote_port => 2905},
    ?assertMatch(
        {error, {invalid_socket_options, _}},
        invalid_esock_call(open, [Options#{socket_options => Malformed}])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, _}},
        invalid_esock_call(open, [Options#{local_addrs => [?LOOPBACK | malformed]}])
    ),
    ?assertMatch(
        {error, {invalid_peer_options, _}},
        invalid_esock_call(register_peer, [
            Socket, Remote#{remote_addrs => [?LOOPBACK | malformed]}
        ])
    ),
    ?assertMatch(
        {error, {invalid_connect_options, _}},
        invalid_esock_call(connect, [Socket, Remote#{remote_addrs => [?LOOPBACK | malformed]}])
    ),
    ?assertMatch(
        {error, {invalid_connect_options, _}},
        invalid_esock_call(connect, [Socket, Remote#{connect_options => Malformed}])
    ),
    ?assertMatch(
        {error, {invalid_accept_options, _}},
        invalid_esock_call(accept, [Socket, make_ref(), self(), Malformed])
    ),
    ?assertEqual(Registry, whereis(esock_registry)),
    ?assert(is_process_alive(SocketPid)),
    ?assertEqual({ok, {[?LOOPBACK], Port}}, esock:socknames(Socket)),
    ok = esock:release(Socket).

%% Some malformed option values make OTP raise rather than return an
%% error. The shared listener applies the options for an outgoing
%% association and for a handoff, and must survive them.
raising_options_leave_the_listener_running(Backend) ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    NextClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        backend => Backend,
        local_addrs => [?LOOPBACK],
        local_port => ListenPort
    }),
    SocketPid = esock:socket_id(Socket),
    Raising = [raising_option(Backend)],
    {ok, Server} = server_socket(0),
    {ok, ServerPort} = inet:port(Server),
    ?assertMatch(
        {error, _},
        esock:connect(Socket, #{
            remote_addrs => [?LOOPBACK],
            remote_port => ServerPort,
            connect_options => Raising
        })
    ),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    ?assertMatch({error, {handoff, _}}, esock:accept(Socket, Pending, self(), Raising)),
    ?assert(is_process_alive(SocketPid)),
    {ok, NextPeer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => NextClientPort
    }),
    {ok, NextClient} = client_socket(NextClientPort),
    NextAssocId = connect_client(NextClient, ListenPort),
    {NextPending, _NextInfo} = receive_pending(NextPeer),
    {ok, Assoc} = esock:accept(Socket, NextPending, self()),
    ok = esock:activate(Assoc, once),
    ok = client_send(NextClient, NextAssocId, 82, <<"after-raising-options">>),
    ?assertMatch({ok, {data, _, <<"after-raising-options">>}}, receive_data(Assoc)),
    close_all([Assoc], [Client, NextClient, Server], Socket).

%% An option value that OTP 29 raises on instead of rejecting.
raising_option(gen_sctp) ->
    {sctp_default_send_param, #sctp_sndrcvinfo{flags = malformed}};
raising_option(socket) ->
    {sctp_default_send_param, #sctp_sndrcvinfo{ppid = malformed}}.

registry_rejects_unexpected_call() ->
    Registry = whereis(esock_registry),
    ?assertEqual({error, bad_request}, gen_server:call(esock_registry, unexpected)),
    ?assertEqual(Registry, whereis(esock_registry)).

registry_restart_stops_registered_sockets() ->
    Port = free_port(),
    Options = #{local_addrs => [?LOOPBACK], local_port => Port},
    {ok, Socket} = esock:open(Options),
    SocketPid = esock:socket_id(Socket),
    SocketMonitor = erlang:monitor(process, SocketPid),
    Registry = whereis(esock_registry),
    SocketSupervisor = whereis(esock_socket_sup),
    ok = gen_server:stop(Registry, shutdown, infinity),
    receive
        {'DOWN', SocketMonitor, process, SocketPid, shutdown} -> ok
    after ?TIMEOUT ->
        error(orphaned_listener)
    end,
    ok = wait_until(fun() ->
        NewRegistry = whereis(esock_registry),
        NewSocketSupervisor = whereis(esock_socket_sup),
        is_pid(NewRegistry) andalso
            NewRegistry =/= Registry andalso
            is_pid(NewSocketSupervisor) andalso
            NewSocketSupervisor =/= SocketSupervisor
    end),
    {ok, Replacement} = esock:open(Options),
    ok = esock:release(Replacement).

open_without_registry_returns_error() ->
    ok = supervisor:terminate_child(esock_sup, esock_registry),
    try
        ?assertEqual(
            {error, socket_stopping},
            esock:open(#{local_addrs => [?LOOPBACK], local_port => free_port()})
        )
    after
        {ok, _Registry} = supervisor:restart_child(esock_sup, esock_registry)
    end.

fixed_peer_routing() ->
    ListenPort = free_port(),
    ClientPort1 = free_port(),
    ClientPort2 = free_port(),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => ListenPort}),
    {ok, Peer1} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort1
    }),
    {ok, Peer2} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort2
    }),
    {ok, Client1} = client_socket(ClientPort1),
    {ok, Client2} = client_socket(ClientPort2),
    AssocId2 = connect_client(Client2, ListenPort),
    AssocId1 = connect_client(Client1, ListenPort),
    {Pending2, Info2} = receive_pending(Peer2),
    {Pending1, Info1} = receive_pending(Peer1),
    ?assertEqual(ClientPort1, maps:get(remote_port, Info1)),
    ?assertEqual(ClientPort2, maps:get(remote_port, Info2)),
    {ok, Assoc1} = esock:accept(Socket, Pending1, self()),
    {ok, Assoc2} = esock:accept(Socket, Pending2, self()),
    ok = esock:activate(Assoc1, once),
    ok = esock:activate(Assoc2, once),
    ok = client_send(Client1, AssocId1, 46, <<"from-one">>),
    ok = client_send(Client2, AssocId2, 47, <<"from-two">>),
    ?assertMatch({ok, {data, #{ppid := 46}, <<"from-one">>}}, receive_data(Assoc1)),
    ?assertMatch({ok, {data, #{ppid := 47}, <<"from-two">>}}, receive_data(Assoc2)),
    ok = esock:send(Assoc1, #{ppid => 48}, <<"to-one">>),
    {ok, {_Address, _Port, [RecvInfo], <<"to-one">>}} = sctp_recv(Client1, ?TIMEOUT),
    ?assertEqual(48, RecvInfo#sctp_sndrcvinfo.ppid),
    close_all([Assoc1, Assoc2], [Client1, Client2], Socket).

pending_accept_is_limited_to_acceptor() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => ListenPort}),
    {ok, OtherSocket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    ?assertEqual({error, not_owner}, esock:unregister_peer(OtherSocket, Peer)),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    Parent = self(),
    _Attacker = spawn(fun() ->
        Parent ! {hijack, esock:accept(Socket, Pending, self())}
    end),
    receive
        {hijack, Result} ->
            ?assertEqual({error, not_owner}, Result)
    after ?TIMEOUT ->
        error(hijack_timeout)
    end,
    ?assertEqual({error, not_owner}, esock:accept(OtherSocket, Pending, self())),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    lists:foreach(fun esock:close/1, [Assoc]),
    esock_gen_sctp:close(Client),
    ok = esock:release(Socket),
    ok = esock:release(OtherSocket).

direct_association_owner() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => ListenPort}),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    Parent = self(),
    Owner = spawn(fun() -> association_owner(Parent) end),
    {ok, Assoc} = esock:accept(Socket, Pending, Owner),
    Owner ! {association, Assoc, self()},
    receive
        {association_ready, Owner} -> ok
    after ?TIMEOUT ->
        error(owner_ready_timeout)
    end,
    ok = client_send(Client, AssocId, 49, <<"direct">>),
    receive
        {association_data, Owner, {ok, {data, #{ppid := 49}, <<"direct">>}}} -> ok
    after ?TIMEOUT ->
        error(owner_data_timeout)
    end,
    ok = esock_gen_sctp:close(Client),
    ok = esock:release(Socket).

peeled_close_notifies_peer() ->
    peeled_close_notifies_peer(esock_gen_sctp:default_backend()).

peeled_close_notifies_peer(Backend) ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        backend => Backend, local_addrs => [?LOOPBACK], local_port => ListenPort
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK], remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    ok = esock:close(Assoc),
    ?assertMatch(
        {ok, {_, _, [], #sctp_shutdown_event{}}},
        sctp_recv(Client, ?TIMEOUT)
    ),
    ok = esock_gen_sctp:close(Client),
    ok = esock:release(Socket).

isolated_association_owners() ->
    ListenPort = free_port(),
    ClientPort1 = free_port(),
    ClientPort2 = free_port(),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => ListenPort}),
    {ok, Peer1} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort1
    }),
    {ok, Peer2} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort2
    }),
    {ok, Client1} = client_socket(ClientPort1),
    {ok, Client2} = client_socket(ClientPort2),
    AssocId1 = connect_client(Client1, ListenPort),
    AssocId2 = connect_client(Client2, ListenPort),
    {Pending1, _Info1} = receive_pending(Peer1),
    {Pending2, _Info2} = receive_pending(Peer2),
    Parent = self(),
    BlockedOwner = spawn(fun() -> blocked_association_owner(Parent) end),
    FastOwner = spawn(fun() -> association_owner(Parent) end),
    {ok, Assoc1} = esock:accept(Socket, Pending1, BlockedOwner),
    {ok, Assoc2} = esock:accept(Socket, Pending2, FastOwner),
    BlockedOwner ! {association, Assoc1, Parent},
    FastOwner ! {association, Assoc2, Parent},
    ok = wait_owner_ready(BlockedOwner),
    ok = wait_owner_ready(FastOwner),
    ok = client_send(Client1, AssocId1, 60, <<"blocked">>),
    ok = client_send(Client2, AssocId2, 61, <<"independent">>),
    receive
        {association_data, FastOwner, {ok, {data, #{ppid := 61}, <<"independent">>}}} ->
            ok
    after ?TIMEOUT ->
        error(independent_owner_timeout)
    end,
    BlockedOwner ! stop,
    ok = esock_gen_sctp:close(Client1),
    ok = esock_gen_sctp:close(Client2),
    ok = esock:release(Socket).

late_peer_registration() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => ListenPort}),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    ok = wait_for_backlog(Socket, 1),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    close_all([Assoc], [Client], Socket).

explicit_listener() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        start_listening => false,
        reject_unmatched => true
    }),
    {ok, ClosedClient} = client_socket(free_port()),
    assert_cannot_connect(ClosedClient, ListenPort),
    ok = esock_gen_sctp:close(ClosedClient),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK], remote_port => ClientPort
    }),
    ok = esock:listen(Socket, true),
    {ok, Client} = client_socket(ClientPort),
    AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    ok = esock:listen(Socket, false),
    ?assertEqual({error, {invalid_listen_state, invalid}}, esock:listen(Socket, invalid)),
    ok = client_send(Client, AssocId, 46, <<"still-open">>),
    ok = esock:activate(Assoc, once),
    ?assertMatch({ok, {data, #{ppid := 46}, <<"still-open">>}}, receive_data(Assoc)),
    close_all([Assoc], [Client], Socket).

shared_listener_lease() ->
    shared_listener_lease(esock_gen_sctp:default_backend()).

shared_listener_lease(Backend) ->
    ListenPort = free_port(),
    {ok, Socket1} = esock:open(#{
        backend => Backend,
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        start_listening => false
    }),
    {ok, Socket2} = esock:open(#{
        backend => Backend,
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        start_listening => true
    }),
    ?assertEqual(esock:socket_id(Socket1), esock:socket_id(Socket2)),
    ok = esock:listen(Socket1, true),
    ok = esock:listen(Socket2, true),
    ok = esock:listen(Socket1, false),
    {ok, Client} = client_socket(free_port()),
    _AssocId = connect_client(Client, ListenPort),
    ok = esock_gen_sctp:close(Client),
    ok = esock:listen(Socket2, false),
    {ok, Client2} = client_socket(free_port()),
    assert_cannot_connect(Client2, ListenPort),
    ok = esock_gen_sctp:close(Client2),
    ok = esock:release(Socket1),
    ok = esock:release(Socket2).

reject_unmatched_association() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        reject_unmatched => true
    }),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    ?assertMatch(
        {ok, {_, _, [], #sctp_shutdown_event{}}},
        sctp_recv(Client, ?TIMEOUT)
    ),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK], remote_port => ClientPort
    }),
    receive
        {esock, Peer, {association, _Socket, _Pending, _Info}} ->
            error(unmatched_association_was_retained)
    after 100 -> ok
    end,
    ok = esock:unregister_peer(Socket, Peer),
    ok = esock_gen_sctp:close(Client),
    ok = esock:release(Socket).

assert_cannot_connect(Client, Port) ->
    case esock_gen_sctp:connect(Client, ?LOOPBACK, Port, [], 500) of
        {ok, #sctp_assoc_change{state = comm_up}} -> error(unexpected_connection);
        {ok, {_, _, _, #sctp_assoc_change{state = comm_up}}} -> error(unexpected_connection);
        _ -> ok
    end.

pending_association_timeout() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        pending_timeout => 50
    }),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    timer:sleep(150),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    receive
        {esock, Peer, {association, _Socket, _Pending, _Info}} ->
            error(expired_association_was_dispatched)
    after 100 ->
        ok
    end,
    ok = esock:unregister_peer(Socket, Peer),
    ok = esock_gen_sctp:close(Client),
    ok = esock:release(Socket).

%% The cap applies to associations no registration has claimed. Both
%% clients arrive before anyone registers for them, so the second one is
%% above the cap and is closed.
pending_association_limit() ->
    ListenPort = free_port(),
    ClientPort1 = free_port(),
    ClientPort2 = free_port(),
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        pending_timeout => infinity,
        max_pending => 1
    }),
    {ok, Client1} = client_socket(ClientPort1),
    {ok, Client2} = client_socket(ClientPort2),
    _AssocId1 = connect_client(Client1, ListenPort),
    ok = wait_for_backlog(Socket, 1),
    _AssocId2 = connect_client(Client2, ListenPort),
    ?assertMatch(
        {ok, {_, _, [], #sctp_shutdown_event{}}},
        sctp_recv(Client2, ?TIMEOUT)
    ),
    {ok, Peer1} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort1
    }),
    {Pending1, _Info1} = receive_pending(Peer1),
    {ok, Peer2} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort2
    }),
    receive
        {esock, Peer2, {association, _Socket, _Pending, _Info}} ->
            error(excess_pending_association_was_retained)
    after 100 ->
        ok
    end,
    {ok, Assoc1} = esock:accept(Socket, Pending1, self()),
    ok = esock:close(Assoc1),
    ok = esock_gen_sctp:close(Client1),
    ok = esock_gen_sctp:close(Client2),
    ok = esock:release(Socket).

%% An association already handed to an acceptor is bounded by the handoff
%% timeout, not by the backlog, so it must not refuse admission to a peer
%% nobody has registered for.
awaiting_accept_does_not_consume_the_backlog() ->
    ListenPort = free_port(),
    ClientPort1 = free_port(),
    ClientPort2 = free_port(),
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        pending_timeout => infinity,
        max_pending => 1
    }),
    {ok, Client1} = client_socket(ClientPort1),
    {ok, Client2} = client_socket(ClientPort2),
    {ok, Peer1} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort1
    }),
    _AssocId1 = connect_client(Client1, ListenPort),
    {Pending1, _Info1} = receive_pending(Peer1),
    _AssocId2 = connect_client(Client2, ListenPort),
    ok = wait_for_backlog(Socket, 1),
    {ok, Peer2} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort2
    }),
    {Pending2, _Info2} = receive_pending(Peer2),
    {ok, Assoc1} = esock:accept(Socket, Pending1, self()),
    {ok, Assoc2} = esock:accept(Socket, Pending2, self()),
    ok = esock:close(Assoc1),
    ok = esock:close(Assoc2),
    ok = esock_gen_sctp:close(Client1),
    ok = esock_gen_sctp:close(Client2),
    ok = esock:release(Socket).

infinite_pending_timeout() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        pending_timeout => infinity
    }),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    ok = wait_for_backlog(Socket, 1),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    close_all([Assoc], [Client], Socket).

%% A registration that collects a waiting association gets a whole
%% pending_timeout to accept it, not what is left of the backlog wait.
%% The accept below comes after the backlog wait would have run out.
late_registration_gets_a_fresh_accept_window() ->
    Wait = 600,
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        pending_timeout => Wait
    }),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    ok = wait_for_backlog(Socket, 1),
    timer:sleep(Wait * 2 div 3),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {Pending, _Info} = receive_pending(Peer),
    timer:sleep(Wait * 2 div 3),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    close_all([Assoc], [Client], Socket).

%% An acceptor that never calls accept/3 does not hold the association
%% forever. The listener closes it once the handoff wait runs out, and a
%% late accept finds nothing to take.
unaccepted_association_is_closed_after_the_handoff_wait() ->
    Wait = 200,
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        pending_timeout => Wait
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    ?assertMatch(
        {ok, {_, _, [], #sctp_shutdown_event{}}},
        sctp_recv(Client, 10 * Wait)
    ),
    ?assertEqual({error, not_found}, esock:accept(Socket, Pending, self())),
    ok = esock_gen_sctp:close(Client),
    ok = esock:release(Socket).

overlapping_peer_registration() ->
    ListenPort = free_port(),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => ListenPort}),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => 3868
    }),
    ?assertEqual(
        {error, {peer_conflict, Peer}},
        esock:register_peer(Socket, #{remote_addrs => any, remote_port => 3868})
    ),
    {ok, _OtherPeer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => 3869
    }),
    ok = esock:release(Socket).

dead_acceptor_is_removed() ->
    ListenPort = free_port(),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => ListenPort}),
    Acceptor = spawn(fun acceptor_loop/0),
    {ok, _Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => 3868,
        acceptor => Acceptor
    }),
    Monitor = erlang:monitor(process, Acceptor),
    Acceptor ! stop,
    receive
        {'DOWN', Monitor, process, Acceptor, normal} -> ok
    after ?TIMEOUT ->
        error(acceptor_did_not_stop)
    end,
    ok = wait_until(fun() ->
        case esock:register_peer(Socket, #{remote_addrs => [?LOOPBACK], remote_port => 3868}) of
            {ok, NewPeer} ->
                ok = esock:unregister_peer(Socket, NewPeer),
                true;
            {error, {peer_conflict, _}} ->
                false
        end
    end),
    ok = esock:release(Socket).

outgoing_association() ->
    ServerPort = free_port(),
    LocalPort = free_port(),
    {ok, Server} = esock_gen_sctp:open([
        binary,
        {active, false},
        {ip, ?LOOPBACK},
        {port, ServerPort}
    ]),
    ok = esock_gen_sctp:listen(Server, true),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => LocalPort}),
    {ok, ConnectRef} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort
    }),
    {ok, {_Address, _Port, _Ancillary, ServerChange}} = sctp_recv(Server, ?TIMEOUT),
    ?assertEqual(comm_up, ServerChange#sctp_assoc_change.state),
    Assoc = receive_connected(ConnectRef),
    Info = esock:association_info(Assoc),
    ?assertEqual(ServerPort, maps:get(remote_port, Info)),
    ok = esock:activate(Assoc, once),
    ServerAssocId = ServerChange#sctp_assoc_change.assoc_id,
    ok = client_send(Server, ServerAssocId, 51, <<"server-data">>),
    ?assertMatch({ok, {data, #{ppid := 51}, <<"server-data">>}}, receive_data(Assoc)),
    ok = esock:activate(Assoc, once),
    ok = client_send(Server, ServerAssocId, 52, <<"native-decode">>),
    ?assertMatch(
        {ok, {data, ?LOOPBACK, ServerPort, #sctp_sndrcvinfo{ppid = 52}, <<"native-decode">>}},
        receive_sctp_data(Assoc)
    ),
    ok = esock:send(Assoc, #{ppid => 52}, <<"client-data">>),
    {ok, {_Remote, _RemotePort, [RecvInfo], <<"client-data">>}} =
        sctp_recv(Server, ?TIMEOUT),
    ?assertEqual(52, RecvInfo#sctp_sndrcvinfo.ppid),
    ok = esock:send(Assoc, 0, 53, [], <<"fast-send">>),
    {ok, {_Remote2, _RemotePort2, [FastRecvInfo], <<"fast-send">>}} =
        sctp_recv(Server, ?TIMEOUT),
    ?assertEqual(53, FastRecvInfo#sctp_sndrcvinfo.ppid),
    close_all([Assoc], [Server], Socket).

outgoing_address_failover() ->
    AlternateLoopback = {127, 0, 0, 2},
    ServerPort = free_port(),
    LocalPort = free_port(),
    {ok, Server} = server_socket(AlternateLoopback, ServerPort),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => LocalPort}),
    {ok, ConnectRef} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK, AlternateLoopback],
        remote_port => ServerPort
    }),
    {ok, {_Address, _Port, _Ancillary, ServerChange}} = sctp_recv(Server, ?TIMEOUT),
    ?assertEqual(comm_up, ServerChange#sctp_assoc_change.state),
    Assoc = receive_connected(ConnectRef),
    ?assert(lists:member(AlternateLoopback, maps:get(remote_addrs, esock:association_info(Assoc)))),
    close_all([Assoc], [Server], Socket).

canceled_connect_can_retry() ->
    LocalPort = free_port(),
    RemotePort = free_port(),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => LocalPort}),
    Options = #{
        remote_addrs => [?LOOPBACK],
        remote_port => RemotePort
    },
    {ok, FirstRef} = esock:connect(Socket, Options),
    case esock:cancel_connect(Socket, FirstRef) of
        ok -> ok;
        {error, not_found} -> ok
    end,
    {ok, SecondRef} = esock:connect(Socket, Options),
    ?assertNotEqual(FirstRef, SecondRef),
    case esock:cancel_connect(Socket, SecondRef) of
        ok -> ok;
        {error, not_found} -> ok
    end,
    ok = esock:release(Socket).

multiple_outgoing_associations() ->
    ServerPort1 = free_port(),
    ServerPort2 = free_port(),
    LocalPort = free_port(),
    {ok, Server1} = server_socket(ServerPort1),
    {ok, Server2} = server_socket(ServerPort2),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => LocalPort}),
    {ok, ConnectRef1} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort1
    }),
    {ok, ConnectRef2} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort2
    }),
    Assoc1 = receive_connected(ConnectRef1),
    Assoc2 = receive_connected(ConnectRef2),
    {ok, {_Address1, LocalPort, _Ancillary1, Change1}} = sctp_recv(Server1, ?TIMEOUT),
    {ok, {_Address2, LocalPort, _Ancillary2, Change2}} = sctp_recv(Server2, ?TIMEOUT),
    ?assertEqual(LocalPort, maps:get(local_port, esock:association_info(Assoc1))),
    ?assertEqual(LocalPort, maps:get(local_port, esock:association_info(Assoc2))),
    ok = esock:activate(Assoc1, once),
    ok = esock:activate(Assoc2, once),
    ok = client_send(Server2, Change2#sctp_assoc_change.assoc_id, 63, <<"server-two">>),
    ok = client_send(Server1, Change1#sctp_assoc_change.assoc_id, 62, <<"server-one">>),
    ?assertMatch({ok, {data, #{ppid := 62}, <<"server-one">>}}, receive_data(Assoc1)),
    ?assertMatch({ok, {data, #{ppid := 63}, <<"server-two">>}}, receive_data(Assoc2)),
    close_all([Assoc1, Assoc2], [Server1, Server2], Socket).

default_send_parameters() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    DefaultInfo = #sctp_sndrcvinfo{ppid = 77},
    {ok, Socket} = esock:open(#{
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        socket_options => [{sctp_default_send_param, DefaultInfo}]
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    ok = esock:send(Assoc, <<"default-send">>),
    {ok, {_Address, _Port, [RecvInfo], <<"default-send">>}} =
        sctp_recv(Client, ?TIMEOUT),
    ?assertEqual(77, RecvInfo#sctp_sndrcvinfo.ppid),
    close_all([Assoc], [Client], Socket).

socket_backend_incoming() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        backend => socket,
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        socket_options => [{sctp_nodelay, true}]
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    ok = esock:activate(Assoc, once),
    ok = client_send(Client, AssocId, 71, <<"socket-in">>),
    ?assertMatch({ok, {data, #{ppid := 71}, <<"socket-in">>}}, receive_data(Assoc)),
    AssocInfo = esock:association_info(Assoc),
    AssocSocket = maps:get(socket, AssocInfo),
    ServerAssocId = maps:get(assoc_id, AssocInfo),
    ?assertMatch(
        {ok, {event, #sctp_remote_error{error = bad_sid, assoc_id = ServerAssocId, data = [1]}}},
        esock:decode_sctp(
            Assoc,
            {esock_socket_api, AssocSocket, recv, ServerAssocId, #{
                notification => #{
                    type => remote_error,
                    error => bad_sid,
                    assoc_id => ServerAssocId,
                    remote_causes => [1]
                }
            }}
        )
    ),
    ?assertMatch(
        {ok,
            {event, #sctp_send_failed{
                flags = true,
                info = #sctp_sndrcvinfo{stream = 2, context = 7},
                assoc_id = ServerAssocId
            }}},
        esock:decode_sctp(
            Assoc,
            {esock_socket_api, AssocSocket, recv, ServerAssocId, #{
                notification => #{
                    type => send_failed_event,
                    flags => [data_sent],
                    error => 0,
                    info => #{sid => 2, ppid => 0, context => 7, assic_id => ServerAssocId},
                    assoc_id => ServerAssocId,
                    data => <<"undelivered">>
                }
            }}
        )
    ),
    ok = esock:send(Assoc, #{ppid => 72}, <<"socket-out">>),
    {ok, {_Address, _Port, [RecvInfo], <<"socket-out">>}} = sctp_recv(Client, ?TIMEOUT),
    ?assertEqual(72, RecvInfo#sctp_sndrcvinfo.ppid),
    close_all([Assoc], [Client], Socket).

socket_backend_outgoing() ->
    ServerPort = free_port(),
    LocalPort = free_port(),
    {ok, Server} = server_socket(ServerPort),
    {ok, Socket} = esock:open(#{
        backend => socket,
        local_addrs => [?LOOPBACK],
        local_port => LocalPort
    }),
    {ok, ConnectRef} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort
    }),
    {ok, {_Address, _Port, _Ancillary, ServerChange}} = sctp_recv(Server, ?TIMEOUT),
    Assoc = receive_connected(ConnectRef),
    ok = esock:activate(Assoc, once),
    ok = client_send(
        Server, ServerChange#sctp_assoc_change.assoc_id, 73, <<"socket-connect">>
    ),
    ?assertMatch(
        {ok, {data, #{ppid := 73}, <<"socket-connect">>}},
        receive_data(Assoc)
    ),
    close_all([Assoc], [Server], Socket).

socket_backend_failed_connect_can_retry() ->
    ServerPort = free_port(),
    LocalPort = free_port(),
    {ok, Socket} = esock:open(#{
        backend => socket,
        local_addrs => [?LOOPBACK],
        local_port => LocalPort
    }),
    ConnectOptions = #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort
    },
    {ok, FirstRef} = esock:connect(Socket, ConnectOptions),
    ok = receive_connect_error(FirstRef),
    ?assert(is_process_alive(esock:socket_id(Socket))),
    {ok, Server} = server_socket(ServerPort),
    {ok, SecondRef} = esock:connect(Socket, ConnectOptions),
    {ok, {_Address, _Port, _Ancillary, ServerChange}} = sctp_recv(Server, ?TIMEOUT),
    Assoc = receive_connected(SecondRef),
    ?assertEqual(comm_up, ServerChange#sctp_assoc_change.state),
    close_all([Assoc], [Server], Socket).

socket_backend_address_failover() ->
    AlternateLoopback = {127, 0, 0, 2},
    ServerPort = free_port(),
    LocalPort = free_port(),
    {ok, Server} = server_socket(AlternateLoopback, ServerPort),
    {ok, Socket} = esock:open(#{
        backend => socket,
        local_addrs => [?LOOPBACK],
        local_port => LocalPort
    }),
    {ok, ConnectRef} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK, AlternateLoopback],
        remote_port => ServerPort
    }),
    {ok, {_Address, _Port, _Ancillary, ServerChange}} = sctp_recv(Server, ?TIMEOUT),
    ?assertEqual(comm_up, ServerChange#sctp_assoc_change.state),
    Assoc = receive_connected(ConnectRef),
    ?assert(lists:member(AlternateLoopback, maps:get(remote_addrs, esock:association_info(Assoc)))),
    close_all([Assoc], [Server], Socket).

socket_backend_canceled_connect_can_retry() ->
    LocalPort = free_port(),
    RemotePort = free_port(),
    {ok, Socket} = esock:open(#{
        backend => socket,
        local_addrs => [?LOOPBACK],
        local_port => LocalPort
    }),
    Options = #{
        remote_addrs => [?LOOPBACK],
        remote_port => RemotePort
    },
    {ok, FirstRef} = esock:connect(Socket, Options),
    case esock:cancel_connect(Socket, FirstRef) of
        ok -> ok;
        {error, not_found} -> ok
    end,
    {ok, SecondRef} = esock:connect(Socket, Options),
    ?assertNotEqual(FirstRef, SecondRef),
    case esock:cancel_connect(Socket, SecondRef) of
        ok -> ok;
        {error, not_found} -> ok
    end,
    ok = esock:release(Socket).

socket_backend_multiple_outgoing_associations() ->
    ServerPort1 = free_port(),
    ServerPort2 = free_port(),
    LocalPort = free_port(),
    {ok, Server1} = server_socket(ServerPort1),
    {ok, Server2} = server_socket(ServerPort2),
    {ok, Socket} = esock:open(#{
        backend => socket,
        local_addrs => [?LOOPBACK],
        local_port => LocalPort
    }),
    {ok, ConnectRef1} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort1
    }),
    {ok, ConnectRef2} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort2
    }),
    Assoc1 = receive_connected(ConnectRef1),
    Assoc2 = receive_connected(ConnectRef2),
    {ok, {_Address1, LocalPort, _Ancillary1, Change1}} = sctp_recv(Server1, ?TIMEOUT),
    {ok, {_Address2, LocalPort, _Ancillary2, Change2}} = sctp_recv(Server2, ?TIMEOUT),
    ok = esock:activate(Assoc1, once),
    ok = esock:activate(Assoc2, once),
    ok = client_send(Server1, Change1#sctp_assoc_change.assoc_id, 76, <<"socket-one">>),
    ok = client_send(Server2, Change2#sctp_assoc_change.assoc_id, 77, <<"socket-two">>),
    ?assertMatch({ok, {data, #{ppid := 76}, <<"socket-one">>}}, receive_data(Assoc1)),
    ?assertMatch({ok, {data, #{ppid := 77}, <<"socket-two">>}}, receive_data(Assoc2)),
    close_all([Assoc1, Assoc2], [Server1, Server2], Socket).

socket_backend_active_n() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        backend => socket,
        local_addrs => [?LOOPBACK],
        local_port => ListenPort
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    ok = esock:activate(Assoc, 3),
    ok = client_send(Client, AssocId, 74, <<"one">>),
    ok = client_send(Client, AssocId, 74, <<"two">>),
    ok = client_send(Client, AssocId, 74, <<"three">>),
    ?assertMatch({ok, {data, #{ppid := 74}, <<"one">>}}, receive_data(Assoc)),
    ?assertMatch({ok, {data, #{ppid := 74}, <<"two">>}}, receive_data(Assoc)),
    ?assertMatch({ok, {data, #{ppid := 74}, <<"three">>}}, receive_data(Assoc)),
    AssocSocket = maps:get(socket, esock:association_info(Assoc)),
    receive
        {sctp_passive, AssocSocket} -> ok
    after ?TIMEOUT ->
        error(passive_timeout)
    end,
    close_all([Assoc], [Client], Socket).

split_record_costs_one_credit() ->
    split_record_costs_one_credit(esock_gen_sctp:default_backend()).

%% One Active-N credit pays for one whole message, however many reads it
%% takes. A message larger than the 8 KB the socket backend reads at a
%% time is delivered joined, the owner is told the association is
%% passive, and the next message waits for another credit.
split_record_costs_one_credit(Backend) ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        backend => Backend,
        local_addrs => [?LOOPBACK],
        local_port => ListenPort
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    AssocSocket = maps:get(socket, esock:association_info(Assoc)),
    First = rand:bytes(100000),
    Second = rand:bytes(100000),
    ok = esock:activate(Assoc, 1),
    ok = client_send(Client, AssocId, 79, First),
    {ok, {data, #{ppid := 79}, FirstReceived}} = receive_data(Assoc),
    ?assert(FirstReceived =:= First),
    ok = receive_passive(AssocSocket),
    ok = client_send(Client, AssocId, 80, Second),
    ?assertNot(receives_data(Assoc, 100)),
    ok = esock:activate(Assoc, 1),
    {ok, {data, #{ppid := 80}, SecondReceived}} = receive_data(Assoc),
    ?assert(SecondReceived =:= Second),
    ok = receive_passive(AssocSocket),
    close_all([Assoc], [Client], Socket).

socket_backend_reactivation() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        backend => socket,
        local_addrs => [?LOOPBACK],
        local_port => ListenPort
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    lists:foreach(
        fun(_) ->
            ok = esock:activate(Assoc, once)
        end,
        lists:seq(1, 20)
    ),
    ok = client_send(Client, AssocId, 78, <<"reactivated">>),
    ?assertMatch(
        {ok, {data, #{ppid := 78}, <<"reactivated">>}},
        receive_data(Assoc)
    ),
    close_all([Assoc], [Client], Socket).

socket_backend_large_records(Active) ->
    with_socket_association(fun(Assoc, Client, AssocId) ->
        First = binary:copy(<<"first-record">>, 2000),
        Second = binary:copy(<<"second-record">>, 1700),
        Info = #sctp_sndrcvinfo{assoc_id = AssocId, stream = 2, ppid = 16#01020304},
        ok = esock:activate(Assoc, Active),
        ok = gen_sctp:send(Client, Info, First),
        ok = gen_sctp:send(Client, Info#sctp_sndrcvinfo{ppid = 16#05060708}, Second),
        ?assertMatch(
            {ok, {data, _, _, #sctp_sndrcvinfo{stream = 2, ppid = 16#01020304}, First}},
            receive_sctp_data(Assoc)
        ),
        AssocSocket = maps:get(socket, esock:association_info(Assoc)),
        receive
            {sctp_passive, AssocSocket} -> error(premature_passive)
        after 0 ->
            ok
        end,
        case Active of
            once -> ok = esock:activate(Assoc, once);
            2 -> ok
        end,
        ?assertMatch(
            {ok, {data, _, _, #sctp_sndrcvinfo{stream = 2, ppid = 16#05060708}, Second}},
            receive_sctp_data(Assoc)
        ),
        case Active of
            once ->
                ok;
            2 ->
                receive
                    {sctp_passive, AssocSocket} -> ok
                after ?TIMEOUT ->
                    error(passive_timeout)
                end
        end,
        ok = gen_sctp:send(Client, Info, <<"after-large-records">>),
        ok = esock:activate(Assoc, once),
        ?assertMatch(
            {ok, {data, _, _, #sctp_sndrcvinfo{stream = 2}, <<"after-large-records">>}},
            receive_sctp_data(Assoc)
        )
    end).

socket_backend_partial_record_reset() ->
    with_socket_association(fun(Assoc, _Client, _AssocId) ->
        lists:foreach(
            fun(Notification) ->
                ?assertEqual(
                    ignore,
                    decode_socket_result(Assoc, #{
                        iov => [<<"discarded">>], ctrl => [], flags => []
                    })
                ),
                ?assertMatch(
                    {ok, {event, _}},
                    decode_socket_result(Assoc, #{notification => Notification})
                ),
                ?assertMatch(
                    {ok, {data, _, _, _, <<"replacement">>}},
                    decode_socket_result(Assoc, #{
                        iov => [<<"replacement">>], ctrl => [], flags => [eor]
                    })
                )
            end,
            [
                #{type => partial_delivery, indication => 0},
                #{type => assoc_change, state => restart}
            ]
        )
    end).

socket_backend_partial_record_metadata() ->
    with_socket_association(fun(Assoc, _Client, _AssocId) ->
        <<NativePPID:32/native>> = <<16#01020304:32/big>>,
        ?assertEqual(
            ignore,
            decode_socket_result(Assoc, #{
                addr => #{family => inet, addr => ?LOOPBACK, port => 12345},
                iov => [<<"first-">>],
                flags => [],
                ctrl => [
                    #{
                        level => sctp,
                        type => sndrcv,
                        value => #{
                            stream => 3, ppid => NativePPID, flags => [unordered], context => 17
                        }
                    }
                ]
            })
        ),
        ?assertMatch(
            {ok,
                {data, ?LOOPBACK, 12345,
                    #sctp_sndrcvinfo{
                        stream = 3, ppid = 16#01020304, flags = [unordered], context = 17
                    },
                    <<"first-last">>}},
            decode_socket_result(Assoc, #{iov => [<<"last">>], ctrl => [], flags => [eor]})
        )
    end).

socket_backend_partial_record_limit() ->
    with_socket_association(fun(Assoc, _Client, _AssocId) ->
        Fragment = #{iov => [binary:copy(<<0>>, 8192)], ctrl => [], flags => []},
        lists:foreach(
            fun(_) -> ?assertEqual(ignore, decode_socket_result(Assoc, Fragment)) end,
            lists:seq(1, 2048)
        ),
        ?assertMatch(
            {ok, {event, {socket_error, _, {message_too_large, 16777216}}}},
            decode_socket_result(Assoc, Fragment)
        )
    end).

socket_backend_queued_reactivation() ->
    with_socket_association(fun(Assoc, Client, AssocId) ->
        AssocSocket = maps:get(socket, esock:association_info(Assoc)),
        ok = client_send(Client, AssocId, 79, <<"already-buffered">>),
        ok = wait_until(fun() ->
            case socket:recvmsg(AssocSocket, 0, 1024, [peek], 0) of
                {ok, #{iov := _}} -> true;
                _ -> false
            end
        end),
        ok = esock:activate(Assoc, once),
        Queued =
            receive
                {esock_socket_api, AssocSocket, recv, _, _} = Message -> Message
            after ?TIMEOUT ->
                error(queued_receive_timeout)
            end,
        ok = esock:activate(Assoc, once),
        {esock_socket_api, AssocSocket, recv, ServerAssocId, {OldGeneration, _}} = Queued,
        ?assertEqual(
            ignore,
            esock:decode_sctp(Assoc, {
                esock_socket_api, AssocSocket, recv, ServerAssocId, {OldGeneration, {error, closed}}
            })
        ),
        ?assertMatch(
            {ok, {data, _, _, _, <<"already-buffered">>}}, esock:decode_sctp(Assoc, Queued)
        ),
        ok = client_send(Client, AssocId, 79, <<"new-credit">>),
        ?assertMatch({ok, {data, _, <<"new-credit">>}}, receive_data(Assoc))
    end).

with_socket_association(Test) ->
    {ok, Socket} = esock:open(#{backend => socket, local_addrs => [?LOOPBACK], local_port => 0}),
    {ok, {_, ListenPort}} = esock:socknames(Socket),
    {ok, Peer} = esock:register_peer(Socket, #{remote_addrs => [?LOOPBACK]}),
    {ok, Client} = client_socket(0),
    AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    try
        Test(Assoc, Client, AssocId)
    after
        close_all([Assoc], [Client], Socket)
    end.

decode_socket_result(Assoc, Result) ->
    #{socket := Socket, assoc_id := AssocId} = esock:association_info(Assoc),
    esock:decode_sctp(Assoc, {esock_socket_api, Socket, recv, AssocId, Result}).

reserved_connect_options(Backend) ->
    ListenPort = free_port(),
    OpenOptions = #{backend => Backend, local_addrs => [?LOOPBACK], local_port => ListenPort},
    {ok, Socket} = esock:open(OpenOptions),
    {ok, OtherLease} = esock:open(OpenOptions),
    {ok, Peer} = esock:register_peer(OtherLease, #{remote_addrs => [?LOOPBACK]}),
    {ok, Server} = server_socket(0),
    {ok, ServerPort} = inet:port(Server),
    Options = #{remote_addrs => [?LOOPBACK], remote_port => ServerPort},
    lists:foreach(
        fun(Reserved) ->
            ?assertMatch(
                {error, {invalid_connect_options, _}},
                esock:connect(Socket, Options#{connect_options => [Reserved]})
            )
        end,
        [
            {active, false},
            binary,
            list,
            {mode, list},
            {ip, ?LOOPBACK},
            {ifaddr, ?LOOPBACK},
            {port, 0},
            {type, stream},
            {sctp_events, #sctp_event_subscribe{association_event = false}}
        ]
    ),
    {ok, ConnectRef} = esock:connect(Socket, Options#{
        connect_options => [{sctp_initmsg, #sctp_initmsg{num_ostreams = 3}}]
    }),
    Outgoing = receive_connected(ConnectRef),
    {ok, {_, ListenPort, _, #sctp_assoc_change{state = comm_up}}} = sctp_recv(Server, ?TIMEOUT),
    {ok, Client} = client_socket(0),
    AssocId = connect_client(Client, ListenPort),
    {Pending, _PeerInfo} = receive_pending(Peer),
    {ok, Incoming} = esock:accept(OtherLease, Pending, self()),
    ok = esock:activate(Incoming, once),
    ok = client_send(Client, AssocId, 80, <<"listener-still-active">>),
    ?assertMatch({ok, {data, _, <<"listener-still-active">>}}, receive_data(Incoming)),
    close_all([Outgoing, Incoming], [Client, Server], Socket),
    ok = esock:release(OtherLease).

socket_backend_default_send_parameters() ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    DefaultInfo = #sctp_sndrcvinfo{ppid = 75},
    {ok, Socket} = esock:open(#{
        backend => socket,
        local_addrs => [?LOOPBACK],
        local_port => ListenPort,
        socket_options => [{sctp_default_send_param, DefaultInfo}]
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    _AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    ok = esock:send(Assoc, <<"socket-default">>),
    {ok, {_Address, _Port, [RecvInfo], <<"socket-default">>}} =
        sctp_recv(Client, ?TIMEOUT),
    ?assertEqual(75, RecvInfo#sctp_sndrcvinfo.ppid),
    close_all([Assoc], [Client], Socket).

unsupported_socket_backend() ->
    ?assertEqual(
        {error, {unsupported_backend, socket}},
        esock:open(#{
            backend => socket,
            local_addrs => [?LOOPBACK],
            local_port => 0
        })
    ).

invalid_socket_options() ->
    ?assertMatch(
        {error, {invalid_socket_options, _}},
        invalid_esock_call(open, [invalid])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, _}},
        invalid_esock_call(open, [#{socket_options => [{active, true}]}])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, _}},
        invalid_esock_call(open, [#{local_addrs => []}])
    ),
    ?assertMatch(
        {error, {invalid_address, _}},
        invalid_esock_call(open, [#{local_addrs => [{256, 0, 0, 1}]}])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, _}},
        invalid_esock_call(open, [#{pending_timeout => 0}])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, #{start_listening := invalid, reject_unmatched := false}}},
        invalid_esock_call(open, [#{start_listening => invalid}])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, #{start_listening := true, reject_unmatched := invalid}}},
        invalid_esock_call(open, [#{reject_unmatched => invalid}])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, #{stop_linger := -1}}},
        invalid_esock_call(open, [#{stop_linger => -1}])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, #{protocol := tcp, backend := gen_sctp}}},
        invalid_esock_call(open, [#{protocol => tcp, backend => gen_sctp}])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, #{protocol := sctp, backend := gen_tcp}}},
        invalid_esock_call(open, [#{backend => gen_tcp}])
    ),
    ?assertMatch(
        {error, {invalid_socket_options, #{protocol := udp}}},
        invalid_esock_call(open, [#{protocol => udp}])
    ),
    ?assertMatch(
        {error,
            {invalid_socket_options, #{protocol := tcp, local_addrs := [{0, 0, 0, 0}, ?LOOPBACK]}}},
        invalid_esock_call(open, [#{protocol => tcp, local_addrs => [any, loopback]}])
    ),
    {ok, Socket} = esock:open(#{local_addrs => [?LOOPBACK], local_port => free_port()}),
    ?assertMatch(
        {error, {invalid_peer_options, _}},
        invalid_esock_call(register_peer, [Socket, invalid])
    ),
    ?assertMatch(
        {error, {invalid_connect_options, _}},
        invalid_esock_call(connect, [Socket, invalid])
    ),
    ?assertMatch(
        {error, {invalid_accept_options, _}},
        invalid_esock_call(accept, [Socket, make_ref(), invalid, []])
    ),
    ?assertMatch(
        {error, {invalid_peer_options, _}},
        invalid_esock_call(
            register_peer,
            [Socket, #{remote_addrs => [?LOOPBACK], remote_port => 0}]
        )
    ),
    lists:foreach(
        fun(Unspecified) ->
            ?assertEqual(
                {error, {invalid_address, Unspecified}},
                invalid_esock_call(
                    register_peer,
                    [Socket, #{remote_addrs => [Unspecified], remote_port => 2905}]
                )
            ),
            ?assertEqual(
                {error, {invalid_address, Unspecified}},
                invalid_esock_call(
                    connect,
                    [Socket, #{remote_addrs => [?LOOPBACK, Unspecified], remote_port => 2905}]
                )
            )
        end,
        [any, {0, 0, 0, 0}, {0, 0, 0, 0, 0, 0, 0, 0}]
    ),
    ok = esock:release(Socket).

%% esock decodes an association's messages by the payload mode and event
%% subscriptions it set up. Its owner chooses when data arrives, but cannot
%% change those, either at handoff or afterwards.
reserved_association_options(Backend) ->
    ListenPort = free_port(),
    ClientPort = free_port(),
    {ok, Socket} = esock:open(#{
        backend => Backend,
        local_addrs => [?LOOPBACK],
        local_port => ListenPort
    }),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {ok, Client} = client_socket(ClientPort),
    AssocId = connect_client(Client, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    Reserved = [
        binary,
        list,
        {mode, list},
        {port, 0},
        {sctp_events, #sctp_event_subscribe{data_io_event = false}}
    ],
    lists:foreach(
        fun(Option) ->
            ?assertMatch(
                {error, {invalid_accept_options, _}},
                esock:accept(Socket, Pending, self(), [Option])
            )
        end,
        [{active, once} | Reserved]
    ),
    {ok, Assoc} = esock:accept(Socket, Pending, self()),
    lists:foreach(
        fun(Option) ->
            ?assertEqual(
                {error, {invalid_socket_options, [{active, once}, Option]}},
                esock:setopts(Assoc, [{active, once}, Option])
            )
        end,
        Reserved
    ),
    ok = esock:setopts(Assoc, [{active, once}]),
    ok = client_send(Client, AssocId, 81, <<"decoded-as-data">>),
    ?assertMatch({ok, {data, #{ppid := 81}, <<"decoded-as-data">>}}, receive_data(Assoc)),
    close_all([Assoc], [Client], Socket).

%% Two leases share one TCP socket, and each connection reaches the lease
%% that registered its peer, as an SCTP association does.
tcp_fixed_peer_routing() ->
    ListenPort = free_tcp_port(),
    ClientPort1 = free_tcp_port(),
    ClientPort2 = free_tcp_port(),
    {ok, Socket1} = esock:open(tcp_options(ListenPort)),
    {ok, Socket2} = esock:open(tcp_options(ListenPort)),
    ?assertEqual(esock:socket_id(Socket1), esock:socket_id(Socket2)),
    ?assertEqual({ok, {[?LOOPBACK], ListenPort}}, esock:socknames(Socket1)),
    {ok, Peer1} = esock:register_peer(Socket1, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort1
    }),
    {ok, Peer2} = esock:register_peer(Socket2, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort2
    }),
    Client2 = tcp_client(ClientPort2, ListenPort),
    Client1 = tcp_client(ClientPort1, ListenPort),
    {Pending1, Info1} = receive_pending(Peer1),
    {Pending2, Info2} = receive_pending(Peer2),
    ?assertEqual(
        #{
            local_addrs => [?LOOPBACK],
            local_port => ListenPort,
            remote_addrs => [?LOOPBACK],
            remote_port => ClientPort1
        },
        Info1
    ),
    ?assertEqual(ClientPort2, maps:get(remote_port, Info2)),
    ?assertMatch(
        {error, {invalid_accept_options, _}}, esock:accept(Socket1, Pending1, self(), [list])
    ),
    {ok, Conn1} = esock:accept(Socket1, Pending1, self()),
    {ok, Conn2} = esock:accept(Socket2, Pending2, self()),
    ConnInfo = esock:association_info(Conn1),
    ?assertMatch(#{backend := gen_tcp, remote_port := ClientPort1}, ConnInfo),
    ?assertNot(maps:is_key(assoc_id, ConnInfo)),
    ?assertEqual({error, {invalid_socket_options, [list]}}, esock:setopts(Conn1, [list])),
    ok = esock:activate(Conn1, once),
    ok = esock:activate(Conn2, once),
    ok = gen_tcp:send(Client1, <<"from-one">>),
    ok = gen_tcp:send(Client2, <<"from-two">>),
    ?assertEqual(
        {ok, {data, #{remote_addr => ?LOOPBACK, remote_port => ClientPort1}, <<"from-one">>}},
        receive_data(Conn1)
    ),
    ?assertMatch({ok, {data, _, <<"from-two">>}}, receive_data(Conn2)),
    ok = esock:send(Conn1, <<"to-one">>),
    ?assertEqual({ok, <<"to-one">>}, gen_tcp:recv(Client1, 6, ?TIMEOUT)),
    ?assertEqual({error, enotsup}, esock:send(Conn1, #{ppid => 46}, <<"metadata">>)),
    ?assertEqual({error, enotsup}, esock:send(Conn1, 0, 46, [], <<"metadata">>)),
    ok = esock:activate(Conn2, once),
    ok = gen_tcp:close(Client2),
    ?assertEqual({ok, {event, closed}}, receive_data(Conn2)),
    ok = esock:close(Conn1),
    ?assertEqual({error, closed}, gen_tcp:recv(Client1, 0, ?TIMEOUT)),
    ok = gen_tcp:close(Client1),
    ok = esock:close(Conn2),
    ok = esock:release(Socket1),
    ok = esock:release(Socket2).

%% A connection waits in the backlog until a registration collects it, and
%% nothing is read from it before its owner takes it, so what the peer
%% sent meanwhile reaches the owner.
tcp_late_peer_registration() ->
    ListenPort = free_tcp_port(),
    ClientPort = free_tcp_port(),
    {ok, Socket} = esock:open(tcp_options(ListenPort)),
    Client = tcp_client(ClientPort, ListenPort),
    ok = gen_tcp:send(Client, <<"early">>),
    ok = wait_for_backlog(Socket, 1),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Conn} = esock:accept(Socket, Pending, self()),
    ok = esock:activate(Conn, once),
    ?assertMatch({ok, {data, _, <<"early">>}}, receive_data(Conn)),
    ok = esock:close(Conn),
    ok = gen_tcp:close(Client),
    ok = esock:release(Socket).

%% A TCP socket opens its listening sockets when a lease first listens, so
%% until then it refuses connections and only makes outgoing ones, from its
%% port. Starting to listen on that port leaves those connections up. Once
%% it listens it keeps its port: while no lease listens, each new
%% connection is reset at once, and a connection already handed over stays
%% up.
tcp_explicit_listener() ->
    {ok, Server} = gen_tcp:listen(0, [binary, {active, false}, {ip, ?LOOPBACK}]),
    {ok, ServerPort} = inet:port(Server),
    ListenPort = free_tcp_port(),
    ClientPort = free_tcp_port(),
    {ok, Socket} = esock:open((tcp_options(ListenPort))#{start_listening => false}),
    ?assertEqual({error, econnrefused}, gen_tcp:connect(?LOOPBACK, ListenPort, [])),
    {ok, ConnectRef} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort
    }),
    Outgoing = receive_connected(ConnectRef),
    ?assertMatch(#{local_port := ListenPort}, esock:association_info(Outgoing)),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    ok = esock:listen(Socket, true),
    Client = tcp_client(ClientPort, ListenPort),
    {Pending, _Info} = receive_pending(Peer),
    {ok, Conn} = esock:accept(Socket, Pending, self()),
    ok = esock:listen(Socket, false),
    assert_reset(tcp_client(ListenPort)),
    ok = gen_tcp:send(Client, <<"still-open">>),
    ok = esock:activate(Conn, once),
    ?assertMatch({ok, {data, _, <<"still-open">>}}, receive_data(Conn)),
    ok = esock:send(Outgoing, <<"outgoing">>),
    {ok, Accepted} = gen_tcp:accept(Server, ?TIMEOUT),
    ?assertEqual({ok, <<"outgoing">>}, gen_tcp:recv(Accepted, 8, ?TIMEOUT)),
    ok = esock:close(Outgoing),
    ok = esock:close(Conn),
    ok = gen_tcp:close(Accepted),
    ok = gen_tcp:close(Client),
    ok = gen_tcp:close(Server),
    ok = esock:release(Socket),
    {ok, Ephemeral} = esock:open((tcp_options(0))#{start_listening => false}),
    ?assertEqual({ok, {[?LOOPBACK], 0}}, esock:socknames(Ephemeral)),
    ok = esock:listen(Ephemeral, true),
    {ok, {[?LOOPBACK], EphemeralPort}} = esock:socknames(Ephemeral),
    ?assert(EphemeralPort > 0),
    ok = esock:release(Ephemeral).

tcp_reject_unmatched_connection() ->
    ListenPort = free_tcp_port(),
    ClientPort = free_tcp_port(),
    {ok, Socket} = esock:open((tcp_options(ListenPort))#{reject_unmatched => true}),
    assert_reset(tcp_client(ClientPort, ListenPort)),
    {ok, Peer} = esock:register_peer(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ClientPort
    }),
    receive
        {esock, Peer, {association, _Socket, _Pending, _Info}} ->
            error(unmatched_connection_was_retained)
    after 100 -> ok
    end,
    ok = esock:release(Socket).

%% Unmatched connections are held as unmatched associations are: one above
%% max_pending is reset at once, and one that no registration collects is
%% reset when pending_timeout runs out.
tcp_pending_connection_limits() ->
    ListenPort = free_tcp_port(),
    {ok, Socket} = esock:open((tcp_options(ListenPort))#{
        pending_timeout => 500,
        max_pending => 1
    }),
    SocketPid = esock:socket_id(Socket),
    Client = tcp_client(ListenPort),
    ok = wait_for_backlog(Socket, 1),
    assert_reset(tcp_client(ListenPort)),
    ?assertEqual(1, esock_socket:test_unmatched(SocketPid)),
    assert_reset(Client),
    ?assertEqual(0, esock_socket:test_unmatched(SocketPid)),
    ok = esock:release(Socket).

%% An outgoing connection is handed to its owner. It is made from the
%% socket's address and port, here the port the socket listens on, as an
%% SCTP association is.
tcp_outgoing_connection() ->
    {ok, Server} = gen_tcp:listen(0, [binary, {active, false}, {ip, ?LOOPBACK}]),
    {ok, ServerPort} = inet:port(Server),
    LocalPort = free_tcp_port(),
    {ok, Socket} = esock:open(tcp_options(LocalPort)),
    {ok, ConnectRef} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort
    }),
    {ok, Accepted} = gen_tcp:accept(Server, ?TIMEOUT),
    Conn = receive_connected(ConnectRef),
    ?assertMatch(
        #{
            backend := gen_tcp,
            local_addrs := [?LOOPBACK],
            local_port := LocalPort,
            remote_addrs := [?LOOPBACK],
            remote_port := ServerPort
        },
        esock:association_info(Conn)
    ),
    ?assertEqual({ok, {?LOOPBACK, LocalPort}}, inet:peername(Accepted)),
    ok = esock:activate(Conn, once),
    ok = gen_tcp:send(Accepted, <<"server-data">>),
    ?assertMatch({ok, {data, #{remote_port := ServerPort}, <<"server-data">>}}, receive_data(Conn)),
    ok = esock:send(Conn, <<"client-data">>),
    ?assertEqual({ok, <<"client-data">>}, gen_tcp:recv(Accepted, 11, ?TIMEOUT)),
    ok = esock:close(Conn),
    ?assertEqual({error, closed}, gen_tcp:recv(Accepted, 0, ?TIMEOUT)),
    ok = gen_tcp:close(Accepted),
    ok = gen_tcp:close(Server),
    ok = esock:release(Socket).

%% Connections to different peers share the socket's port, also when they
%% are made at the same time.
tcp_multiple_outgoing_connections() ->
    {ok, Server1} = gen_tcp:listen(0, [binary, {active, false}, {ip, ?LOOPBACK}]),
    {ok, Server2} = gen_tcp:listen(0, [binary, {active, false}, {ip, ?LOOPBACK}]),
    {ok, ServerPort1} = inet:port(Server1),
    {ok, ServerPort2} = inet:port(Server2),
    LocalPort = free_tcp_port(),
    {ok, Socket} = esock:open((tcp_options(LocalPort))#{start_listening => false}),
    {ok, ConnectRef1} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort1
    }),
    {ok, ConnectRef2} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK],
        remote_port => ServerPort2
    }),
    Conn1 = receive_connected(ConnectRef1),
    Conn2 = receive_connected(ConnectRef2),
    {ok, Accepted1} = gen_tcp:accept(Server1, ?TIMEOUT),
    {ok, Accepted2} = gen_tcp:accept(Server2, ?TIMEOUT),
    ?assertEqual({ok, {?LOOPBACK, LocalPort}}, inet:peername(Accepted1)),
    ?assertEqual({ok, {?LOOPBACK, LocalPort}}, inet:peername(Accepted2)),
    ok = esock:send(Conn2, <<"to-two">>),
    ok = esock:send(Conn1, <<"to-one">>),
    ?assertEqual({ok, <<"to-one">>}, gen_tcp:recv(Accepted1, 6, ?TIMEOUT)),
    ?assertEqual({ok, <<"to-two">>}, gen_tcp:recv(Accepted2, 6, ?TIMEOUT)),
    ok = esock:close(Conn1),
    ok = esock:close(Conn2),
    lists:foreach(fun gen_tcp:close/1, [Accepted1, Accepted2, Server1, Server2]),
    ok = esock:release(Socket).

%% A failed attempt moves on to the next remote address, and the owner is
%% told why each attempt failed when none succeeds.
tcp_outgoing_address_failover() ->
    AlternateLoopback = {127, 0, 0, 2},
    {ok, Server} = gen_tcp:listen(0, [binary, {active, false}, {ip, AlternateLoopback}]),
    {ok, ServerPort} = inet:port(Server),
    LocalPort = free_tcp_port(),
    {ok, Socket} = esock:open(tcp_options(LocalPort)),
    {ok, ConnectRef} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK, AlternateLoopback],
        remote_port => ServerPort
    }),
    Conn = receive_connected(ConnectRef),
    ?assertMatch(
        #{local_port := LocalPort, remote_addrs := [AlternateLoopback]},
        esock:association_info(Conn)
    ),
    ok = esock:close(Conn),
    ok = gen_tcp:close(Server),
    {ok, FailedRef} = esock:connect(Socket, #{
        remote_addrs => [?LOOPBACK, AlternateLoopback],
        remote_port => free_tcp_port()
    }),
    receive
        {esock, FailedRef, {error, Reason}} ->
            ?assertEqual(
                {connect, [{?LOOPBACK, econnrefused}, {AlternateLoopback, econnrefused}]},
                Reason
            )
    after ?TIMEOUT ->
        error(connect_error_timeout)
    end,
    ok = esock:release(Socket).

%% A connect cancelled while it is under way never reaches its owner, and
%% a new attempt to the same peer can start at once from the same port.
tcp_canceled_connect_can_retry() ->
    {ok, Server} = gen_tcp:listen(0, [binary, {active, false}, {ip, ?LOOPBACK}]),
    {ok, ServerPort} = inet:port(Server),
    LocalPort = free_tcp_port(),
    {ok, Socket} = esock:open(tcp_options(LocalPort)),
    Options = #{remote_addrs => [?LOOPBACK], remote_port => ServerPort},
    {ok, FirstRef} = esock:connect(Socket, Options),
    case esock:cancel_connect(Socket, FirstRef) of
        ok ->
            receive
                {esock, FirstRef, Result} -> error({canceled_connect_reported, Result})
            after 100 -> ok
            end;
        {error, not_found} ->
            %% The connection completed before the cancel. The next attempt
            %% has its addresses and ports, so it is reset, not closed.
            First = receive_connected(FirstRef),
            ok = esock:setopts(First, [{linger, {true, 0}}]),
            ok = esock:close(First)
    end,
    {ok, SecondRef} = esock:connect(Socket, Options),
    Second = receive_connected(SecondRef),
    ?assertMatch(#{local_port := LocalPort}, esock:association_info(Second)),
    ok = esock:close(Second),
    ok = gen_tcp:close(Server),
    ok = esock:release(Socket).

%% When the last lease goes, the socket resets the connections it still
%% holds and closes its listening sockets, so the port is free again.
tcp_lease_owner_cleanup() ->
    Parent = self(),
    Port = free_tcp_port(),
    Owner = spawn(fun() ->
        {ok, Socket} = esock:open(tcp_options(Port)),
        Parent ! {owned_socket, Socket},
        receive
            stop -> ok
        end
    end),
    Socket =
        receive
            {owned_socket, Value} -> Value
        after ?TIMEOUT ->
            error(owner_open_timeout)
        end,
    SocketPid = esock:socket_id(Socket),
    Client = tcp_client(Port),
    ok = wait_for_backlog(Socket, 1),
    Owner ! stop,
    ok = wait_until(fun() -> not is_process_alive(SocketPid) end),
    assert_reset(Client),
    {ok, Listening} = gen_tcp:listen(Port, [{ip, ?LOOPBACK}, {reuseaddr, true}]),
    ok = gen_tcp:close(Listening).

%% A listening socket that can no longer accept stops the shared socket, as
%% a closed SCTP socket does, so that its users can open a new one.
tcp_dead_acceptor_stops_socket() ->
    Port = free_tcp_port(),
    {ok, Socket} = esock:open(tcp_options(Port)),
    SocketPid = esock:socket_id(Socket),
    Supervisor = whereis(esock_socket_sup),
    {links, Links} = process_info(SocketPid, links),
    [Acceptor] = [Link || Link <- Links, is_pid(Link), Link =/= Supervisor],
    Monitor = erlang:monitor(process, SocketPid),
    exit(Acceptor, kill),
    receive
        {'DOWN', Monitor, process, SocketPid, {shutdown, {socket_closed, killed}}} -> ok
    after ?TIMEOUT ->
        error(socket_did_not_stop)
    end,
    {ok, Replacement} = esock:open(tcp_options(Port)),
    ok = esock:release(Replacement).

%% A socket that starts listening only later finds out then that its port
%% is taken.
tcp_port_in_use() ->
    {ok, Taken} = gen_tcp:listen(0, [{ip, ?LOOPBACK}]),
    {ok, Port} = inet:port(Taken),
    ?assertEqual({error, {open, eaddrinuse}}, esock:open(tcp_options(Port))),
    {ok, Socket} = esock:open((tcp_options(Port))#{start_listening => false}),
    ?assertEqual({error, {listen, eaddrinuse}}, esock:listen(Socket, true)),
    ok = esock:release(Socket),
    ok = gen_tcp:close(Taken).

client_socket(Port) ->
    esock_gen_sctp:open([binary, {active, false}, {ip, ?LOOPBACK}, {port, Port}]).

server_socket(Port) ->
    server_socket(?LOOPBACK, Port).

server_socket(Address, Port) ->
    case esock_gen_sctp:open([binary, {active, false}, {ip, Address}, {port, Port}]) of
        {ok, Socket} ->
            ok = esock_gen_sctp:listen(Socket, true),
            {ok, Socket};
        {error, _} = Error ->
            Error
    end.

connect_client(Socket, Port) ->
    connect_assoc_id(sctp_connect(Socket, ?LOOPBACK, Port, [])).

sctp_connect(Socket, Address, Port, Options) ->
    apply(esock_gen_sctp, connect, [Socket, Address, Port, Options]).

connect_assoc_id({ok, #sctp_assoc_change{state = comm_up, assoc_id = AssocId}}) ->
    AssocId;
connect_assoc_id(
    {ok, {_Address, _Port, _Ancillary, #sctp_assoc_change{state = comm_up, assoc_id = AssocId}}}
) ->
    AssocId;
connect_assoc_id(Other) ->
    error({connect_failed, Other}).

client_send(Socket, AssocId, PPID, Data) ->
    esock_gen_sctp:send(Socket, #sctp_sndrcvinfo{assoc_id = AssocId, ppid = PPID}, Data).

sctp_recv(Socket, Timeout) ->
    apply(esock_gen_sctp, recv, [Socket, Timeout]).

invalid_esock_call(Function, Args) ->
    apply(esock, Function, Args).

receive_pending(PeerRef) ->
    receive
        {esock, PeerRef, {association, _Socket, Pending, Info}} ->
            {Pending, Info}
    after ?TIMEOUT ->
        error({association_timeout, PeerRef})
    end.

receive_connected(ConnectRef) ->
    receive
        {esock, ConnectRef, {connected, Assoc, _Info}} ->
            Assoc;
        {esock, ConnectRef, {error, Reason}} ->
            error({connect_failed, Reason})
    after ?TIMEOUT ->
        error({connect_timeout, ConnectRef})
    end.

receive_connect_error(ConnectRef) ->
    receive
        {esock, ConnectRef, {error, _Reason}} ->
            ok;
        {esock, ConnectRef, {connected, Assoc, _Info}} ->
            esock:close(Assoc),
            error(unexpected_connection)
    after ?TIMEOUT ->
        error({connect_error_timeout, ConnectRef})
    end.

receive_data(Assoc) ->
    receive_decoded(Assoc, fun esock:decode/2).

receive_sctp_data(Assoc) ->
    receive_decoded(Assoc, fun esock:decode_sctp/2).

receive_decoded(Assoc, Decoder) ->
    Info = esock:association_info(Assoc),
    receive_decoded(
        Assoc, Decoder, maps:get(backend, Info), maps:get(socket, Info)
    ).

receive_decoded(Assoc, Decoder, gen_sctp, Socket) ->
    receive
        {sctp, Socket, _RemoteAddr, _RemotePort, _Data} = Message ->
            case Decoder(Assoc, Message) of
                ignore -> receive_decoded(Assoc, Decoder, gen_sctp, Socket);
                Decoded -> Decoded
            end
    after ?TIMEOUT ->
        error(data_timeout)
    end;
receive_decoded(Assoc, Decoder, socket, Socket) ->
    receive
        {'$socket', Socket, _Tag, _Data} = Message ->
            decode_or_receive(Assoc, Decoder, socket, Socket, Message);
        {esock_socket_api, Socket, recv, _AssocId, _Result} = Message ->
            decode_or_receive(Assoc, Decoder, socket, Socket, Message)
    after ?TIMEOUT ->
        error(data_timeout)
    end;
receive_decoded(Assoc, Decoder, gen_tcp, Socket) ->
    receive
        {tcp, Socket, _Data} = Message ->
            decode_or_receive(Assoc, Decoder, gen_tcp, Socket, Message);
        {tcp_closed, Socket} = Message ->
            decode_or_receive(Assoc, Decoder, gen_tcp, Socket, Message)
    after ?TIMEOUT ->
        error(data_timeout)
    end.

decode_or_receive(Assoc, Decoder, Backend, Socket, Message) ->
    case Decoder(Assoc, Message) of
        ignore -> receive_decoded(Assoc, Decoder, Backend, Socket);
        Decoded -> Decoded
    end.

%% Whether the owner is handed any data within Timeout.
receives_data(Assoc, Timeout) ->
    receive
        Message ->
            case esock:decode(Assoc, Message) of
                {ok, {data, _Metadata, _Payload}} -> true;
                _Other -> receives_data(Assoc, Timeout)
            end
    after Timeout ->
        false
    end.

receive_passive(AssocSocket) ->
    receive
        {sctp_passive, AssocSocket} -> ok
    after ?TIMEOUT ->
        error(passive_timeout)
    end.

%% Admission to the backlog is silent, so wait until the listener reports
%% it rather than for a fixed time that a registration could win.
wait_for_backlog(Socket, Count) ->
    wait_until(fun() -> esock_socket:test_unmatched(esock:socket_id(Socket)) =:= Count end).

close_all(Assocs, Sockets, SharedSocket) ->
    lists:foreach(fun esock:close/1, Assocs),
    lists:foreach(fun esock_gen_sctp:close/1, Sockets),
    esock:release(SharedSocket).

acceptor_loop() ->
    receive
        stop -> ok
    end.

association_owner(Parent) ->
    receive
        {association, Assoc, Parent} ->
            ok = esock:activate(Assoc, once),
            Parent ! {association_ready, self()},
            association_owner_receive(Parent, Assoc)
    end.

association_owner_receive(Parent, Assoc) ->
    receive
        Message ->
            case esock:decode(Assoc, Message) of
                ignore ->
                    association_owner_receive(Parent, Assoc);
                Decoded ->
                    Parent ! {association_data, self(), Decoded},
                    esock:close(Assoc)
            end
    end.

blocked_association_owner(Parent) ->
    receive
        {association, Assoc, Parent} ->
            ok = esock:activate(Assoc, once),
            Parent ! {association_ready, self()},
            receive
                stop -> esock:close(Assoc)
            end
    end.

wait_owner_ready(Owner) ->
    receive
        {association_ready, Owner} -> ok
    after ?TIMEOUT ->
        error({owner_ready_timeout, Owner})
    end.

free_port() ->
    {ok, Socket} = esock_gen_sctp:open([binary, {active, false}, {ip, ?LOOPBACK}, {port, 0}]),
    {ok, Port} = inet:port(Socket),
    ok = esock_gen_sctp:close(Socket),
    Port.

%% A call's result, or the exception it raised, as a value to assert on.
outcome(Fun) ->
    try
        Fun()
    catch
        Class:Reason -> {raised, Class, Reason}
    end.

tcp_options(Port) ->
    #{protocol => tcp, local_addrs => [?LOOPBACK], local_port => Port}.

free_tcp_port() ->
    {ok, Socket} = gen_tcp:listen(0, [{ip, ?LOOPBACK}]),
    {ok, Port} = inet:port(Socket),
    ok = gen_tcp:close(Socket),
    Port.

tcp_client(ListenPort) ->
    tcp_client(0, ListenPort).

%% A client that reports a reset as one, so that a test can tell a
%% connection esock turned away from one it closed.
tcp_client(ClientPort, ListenPort) ->
    {ok, Client} = gen_tcp:connect(?LOOPBACK, ListenPort, [
        binary,
        {active, false},
        {ip, ?LOOPBACK},
        {port, ClientPort},
        {show_econnreset, true}
    ]),
    Client.

assert_reset(Client) ->
    ?assertEqual({error, econnreset}, gen_tcp:recv(Client, 0, ?TIMEOUT)),
    ok = gen_tcp:close(Client).

wait_until(Predicate) ->
    wait_until(Predicate, 300).

wait_until(_Predicate, 0) ->
    {error, timeout};
wait_until(Predicate, Attempts) ->
    case Predicate() of
        true ->
            ok;
        false ->
            timer:sleep(10),
            wait_until(Predicate, Attempts - 1)
    end.
