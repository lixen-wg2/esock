-module(esock_socket).
-behaviour(gen_server).

-include("esock.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-ifdef(TEST).
-include_lib("eunit/include/eunit.hrl").
-endif.

-export([
    start_link/1,
    normalize_config/1,
    valid_socket_options/1,
    acquire/3,
    release/2,
    stop/1,
    listen/3,
    socknames/1,
    register_peer/4,
    unregister_peer/3,
    connect/4,
    cancel_connect/3,
    accept/5
]).

-export([
    init/1,
    handle_call/3,
    handle_cast/2,
    handle_info/2,
    terminate/2
]).

-ifdef(TEST).
%% Decision logic reached by property tests without opening a socket.
-export([
    normalize_address/1,
    normalize_addresses/1,
    same_family/1,
    normalize_peer/3,
    normalize_connect/4,
    compatible/2,
    canonical_socket_options/1,
    ports_overlap/2,
    addresses_overlap/2,
    routes_overlap/2,
    route_matches/2,
    port_matches/2,
    address_matches/2,
    conflicting_route/2,
    take_matching_route/2,
    take_first/2,
    take_last/2,
    handoff_timeout/1,
    test_route/2,
    test_route_ref/1,
    test_route_selection/1,
    test_unmatched/1
]).
-endif.

-define(DEFAULT_PENDING_TIMEOUT, 10000).
-define(DEFAULT_MAX_PENDING, 1024).
-define(DEFAULT_STOP_LINGER, 1000).
%% How long a socket that was just started waits for its first lease.
-define(FIRST_LEASE_TIMEOUT, 1000).
%% How long stop/1 waits for a socket to stop.
-define(STOP_TIMEOUT, 1000).

-record(route, {
    ref :: reference(),
    lease :: reference(),
    acceptor :: pid(),
    monitor :: reference(),
    remote_addrs :: [inet:ip_address()] | any,
    remote_port :: inet:port_number() | any
}).

-type pending_phase() :: unmatched | dispatched.
%% Which wait a pending association's timer belongs to. An entry is
%% unmatched until a registration claims it, and dispatched afterwards.

-record(pending, {
    ref :: reference(),
    socket :: backend_socket(),
    assoc_id :: gen_sctp:assoc_id() | undefined,
    info :: esock:peer_info(),
    timer :: reference() | undefined,
    peer_ref = undefined :: reference() | undefined,
    acceptor = undefined :: pid() | undefined,
    monitor = undefined :: reference() | undefined,
    lease = undefined :: reference() | undefined
}).

-record(connect, {
    ref :: reference(),
    lease :: reference(),
    owner :: pid(),
    monitor :: reference() | undefined,
    assoc_id = undefined :: gen_sctp:assoc_id() | undefined,
    remote_addrs :: [inet:ip_address()],
    remaining :: [inet:ip_address()],
    current :: inet:ip_address(),
    remote_port :: inet:port_number(),
    options = [] :: [esock:socket_option()],
    errors = [] :: [{inet:ip_address(), term()}],
    canceled = false :: boolean(),
    started = false :: boolean(),
    async = undefined :: esock_socket_api:async_info() | undefined,
    connector = undefined :: pid() | undefined
}).

-record(state, {
    config :: config(),
    socket :: backend_socket(),
    local_addrs :: [inet:ip_address()],
    local_port :: inet:port_number(),
    leases = #{} :: #{reference() => {pid(), reference()}},
    listening_leases = #{} :: #{reference() => true},
    listening = true :: boolean(),
    routes = [] :: [#route{}],
    pending = #{} :: #{reference() => #pending{}},
    pending_order :: queue:queue(reference()),
    unmatched_count = 0 :: non_neg_integer(),
    connects = [] :: [#connect{}],
    stop_timer = undefined :: {reference(), reference() | undefined} | undefined
}).

-type protocol() :: sctp | tcp.
-type backend() :: gen_sctp | socket | tcp | gen_tcp.
%% Dialyzer retains unions with distinct tuple tags. Separate backend and
%% socket arguments (or fields of the same record) lose that correlation.
%% The gen_sctp tag covers both backends with the gen_sctp API: kernel SCTP,
%% and SCTP emulated over TCP. The gen_tcp tag covers a TCP listener and
%% the connections it accepts or makes, each of which has its own socket.
-type gen_sctp_socket() :: {gen_sctp, esock_gen_sctp:socket()}.
-type socket_api_socket() :: {socket, socket:socket()}.
-type gen_tcp_listener() :: {gen_tcp, esock_gen_tcp:listener()}.
-type gen_tcp_socket() :: {gen_tcp, gen_tcp:socket()}.
-type backend_socket() ::
    gen_sctp_socket() | socket_api_socket() | gen_tcp_listener() | gen_tcp_socket().
-type key() ::
    {unique, reference()} | {protocol(), backend(), [inet:ip_address()], inet:port_number()}.
-type config(Backend) :: #{
    key := key(),
    protocol := protocol(),
    backend := Backend,
    local_addrs := nonempty_list(inet:ip_address()),
    local_port := inet:port_number(),
    socket_options := [esock:socket_option()],
    pending_timeout := pos_integer() | infinity,
    max_pending := pos_integer() | infinity,
    start_listening := boolean(),
    reject_unmatched := boolean(),
    stop_linger := non_neg_integer()
}.
-type config() :: config(backend()).
-type gen_sctp_state() :: #state{
    socket :: gen_sctp_socket(),
    config :: config(gen_sctp | tcp),
    pending :: #{reference() => #pending{socket :: gen_sctp_socket()}},
    connects :: [#connect{async :: undefined}]
}.
-type socket_state() :: #state{
    socket :: socket_api_socket(),
    config :: config(socket),
    pending :: #{reference() => #pending{socket :: socket_api_socket(), assoc_id :: integer()}}
}.
-type gen_tcp_state() :: #state{
    socket :: gen_tcp_listener(),
    config :: config(gen_tcp),
    pending :: #{reference() => #pending{socket :: gen_tcp_socket(), assoc_id :: undefined}},
    connects :: [#connect{async :: undefined}]
}.
-type state() :: gen_sctp_state() | socket_state() | gen_tcp_state().
-type result() :: ok | {error, term()}.

-spec start_link(config()) -> {ok, pid()} | ignore | {error, term()}.
start_link(Config) ->
    gen_server:start_link(?MODULE, Config, []).

-spec normalize_config(esock:socket_options()) -> {ok, key(), config()} | {error, term()}.
normalize_config(Options) when is_map(Options) ->
    LocalAddrs0 = maps:get(local_addrs, Options, [loopback]),
    LocalPort = maps:get(local_port, Options, 0),
    SocketOptions = maps:get(socket_options, Options, []),
    PendingTimeout = maps:get(pending_timeout, Options, ?DEFAULT_PENDING_TIMEOUT),
    MaxPending = maps:get(max_pending, Options, ?DEFAULT_MAX_PENDING),
    Protocol = maps:get(protocol, Options, sctp),
    Backend = maps:get(backend, Options, default_backend(Protocol)),
    StartListening = maps:get(start_listening, Options, true),
    RejectUnmatched = maps:get(reject_unmatched, Options, false),
    StopLinger = maps:get(stop_linger, Options, ?DEFAULT_STOP_LINGER),
    case
        normalize_local_config(
            LocalAddrs0,
            LocalPort,
            SocketOptions,
            PendingTimeout,
            MaxPending,
            Protocol,
            Backend,
            StartListening,
            RejectUnmatched,
            StopLinger
        )
    of
        {ok, LocalAddrs} ->
            case backend_supported(Backend) of
                true ->
                    Key =
                        case LocalPort of
                            0 -> {unique, make_ref()};
                            _ -> {Protocol, Backend, LocalAddrs, LocalPort}
                        end,
                    Config = #{
                        key => Key,
                        protocol => Protocol,
                        backend => Backend,
                        local_addrs => LocalAddrs,
                        local_port => LocalPort,
                        socket_options => SocketOptions,
                        pending_timeout => PendingTimeout,
                        max_pending => MaxPending,
                        start_listening => StartListening,
                        reject_unmatched => RejectUnmatched,
                        stop_linger => StopLinger
                    },
                    {ok, Key, Config};
                false ->
                    {error, {unsupported_backend, Backend}}
            end;
        {error, _} = Error ->
            Error
    end;
normalize_config(Options) ->
    {error, {invalid_socket_options, Options}}.

%% Only SCTP has a choice of backend, which the application environment
%% makes. An unknown protocol is rejected with the other options.
default_backend(sctp) -> esock_gen_sctp:default_backend();
default_backend(_Protocol) -> gen_tcp.

-spec backend_supported(backend()) -> boolean().
backend_supported(gen_sctp) -> true;
backend_supported(tcp) -> true;
backend_supported(socket) -> esock_socket_api:supported();
backend_supported(gen_tcp) -> true.

acquire(Pid, Owner, Config) ->
    call(Pid, {acquire, Owner, Config}).

release(Pid, Lease) ->
    call(Pid, {release, Lease}).

-doc """
Stop a socket that holds no lease, releasing its port immediately.

Used when a socket was started but could not be leased. Waiting for the
unused socket linger would keep the port bound after the registry has
already forgotten it.
""".
-spec stop(pid()) -> ok.
stop(Pid) ->
    try
        gen_server:stop(Pid, normal, ?STOP_TIMEOUT)
    catch
        exit:_Reason -> ok
    end.

listen(Pid, Lease, Enabled) ->
    call(Pid, {listen, Lease, Enabled}).

socknames(Pid) ->
    call(Pid, socknames).

register_peer(Pid, Lease, Options, Caller) ->
    call(Pid, {register_peer, Lease, Options, Caller}).

unregister_peer(Pid, Lease, PeerRef) ->
    call(Pid, {unregister_peer, Lease, PeerRef}).

connect(Pid, Lease, Options, Caller) ->
    call(Pid, {connect, Lease, Options, Caller}).

cancel_connect(Pid, Lease, ConnectRef) ->
    call(Pid, {cancel_connect, Lease, ConnectRef}).

accept(Pid, Lease, PendingRef, Owner, Options) ->
    call(Pid, {accept, Lease, PendingRef, Owner, Options}).

-spec init(config()) -> {ok, state()} | {stop, term()}.
init(Config) ->
    process_flag(trap_exit, true),
    case open(Config) of
        {ok, Socket, LocalAddrs, LocalPort} ->
            State = #state{
                config = Config,
                socket = Socket,
                local_addrs = LocalAddrs,
                local_port = LocalPort,
                pending_order = queue:new(),
                listening = maps:get(start_listening, Config)
            },
            %% A socket that is never leased stops by itself, so a caller
            %% that fails between start and acquire cannot leave the port
            %% bound by a process nothing refers to.
            {ok, maybe_schedule_stop(?FIRST_LEASE_TIMEOUT, rearm(State))};
        {error, Reason} ->
            {stop, Reason}
    end.

-spec handle_call(term(), gen_server:from(), state()) -> {reply, term(), state()}.
handle_call({acquire, Owner, Config}, _From, State0) ->
    case compatible(Config, State0#state.config) of
        true ->
            Lease = make_ref(),
            Monitor = erlang:monitor(process, Owner),
            Leases = (State0#state.leases)#{Lease => {Owner, Monitor}},
            ListeningLeases =
                case maps:get(start_listening, Config) of
                    true -> (State0#state.listening_leases)#{Lease => true};
                    false -> State0#state.listening_leases
                end,
            Candidate = State0#state{leases = Leases, listening_leases = ListeningLeases},
            case sync_listening(Candidate) of
                {ok, State} ->
                    {reply, {ok, #esock_socket_ref{pid = self(), lease = Lease}},
                        cancel_stop(State)};
                {error, Reason} ->
                    erlang:demonitor(Monitor, [flush]),
                    {reply, {error, {listen, Reason}}, State0}
            end;
        false ->
            {reply, {error, {socket_option_conflict, State0#state.config, Config}}, State0}
    end;
handle_call({release, Lease}, _From, State0) ->
    State = maybe_schedule_stop(remove_lease(Lease, State0)),
    {reply, ok, State};
handle_call({listen, Lease, Enabled}, _From, State0) ->
    case maps:is_key(Lease, State0#state.leases) of
        false ->
            {reply, {error, invalid_lease}, State0};
        true ->
            ListeningLeases =
                case Enabled of
                    true -> (State0#state.listening_leases)#{Lease => true};
                    false -> maps:remove(Lease, State0#state.listening_leases)
                end,
            case sync_listening(State0#state{listening_leases = ListeningLeases}) of
                {ok, State} -> {reply, ok, State};
                {error, Reason} -> {reply, {error, {listen, Reason}}, State0}
            end
    end;
handle_call(socknames, _From, State) ->
    Reply = {ok, {State#state.local_addrs, State#state.local_port}},
    {reply, Reply, State};
handle_call({register_peer, Lease, Options, Caller}, _From, State0) ->
    case maps:is_key(Lease, State0#state.leases) of
        false ->
            {reply, {error, invalid_lease}, State0};
        true ->
            register_peer_route(Lease, Options, Caller, State0)
    end;
handle_call({unregister_peer, Lease, PeerRef}, _From, State0) ->
    case take_route(PeerRef, State0#state.routes) of
        {value, #route{lease = Lease} = Route, Routes} ->
            erlang:demonitor(Route#route.monitor, [flush]),
            {reply, ok, State0#state{routes = Routes}};
        {value, _Route, _Routes} ->
            {reply, {error, not_owner}, State0};
        false ->
            {reply, {error, not_found}, State0}
    end;
handle_call({connect, Lease, Options, Caller}, _From, State0) ->
    case maps:is_key(Lease, State0#state.leases) of
        false ->
            {reply, {error, invalid_lease}, State0};
        true ->
            start_connect(Lease, Options, Caller, State0)
    end;
handle_call({cancel_connect, Lease, ConnectRef}, _From, State0) ->
    case take_connect(ConnectRef, State0#state.connects) of
        {value, #connect{lease = Lease, started = false} = Connect, Connects} ->
            maybe_demonitor(Connect#connect.monitor),
            {reply, ok, maybe_start_queued(State0#state{connects = Connects})};
        {value, #connect{lease = Lease} = Connect, Connects} ->
            Canceled = cancel_connect_record(
                State0#state.socket, Connect
            ),
            State = maybe_start_queued(State0#state{connects = [Canceled | Connects]}),
            {reply, ok, State};
        {value, _Connect, _Connects} ->
            {reply, {error, not_owner}, State0};
        false ->
            {reply, {error, not_found}, State0}
    end;
handle_call({accept, Lease, PendingRef, Owner, Options}, {Caller, _Tag}, State0) ->
    accept_pending(Lease, Caller, PendingRef, Owner, Options, State0);
handle_call(_Request, _From, State) ->
    {reply, {error, bad_request}, State}.

-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(_Message, State) ->
    {noreply, State}.

-spec handle_socket_message(term(), socket_state()) -> socket_state().
handle_socket_message(Message, State0) ->
    case take_connect_by_async(Message, State0#state.connects) of
        {value, Connect, Connects} ->
            handle_connect_message(Message, Connect, Connects, State0);
        false ->
            handle_listener_message(Message, State0)
    end.

handle_connect_message(Message, Connect, Connects, #state{socket = {socket, Socket}} = State0) ->
    Result = connect_message_result(Socket, Message),
    case Result of
        {ok, AssocId} ->
            Updated = Connect#connect{assoc_id = AssocId, async = undefined},
            maybe_start_queued(State0#state{connects = [Updated | Connects]});
        {error, _Reason} when Connect#connect.canceled =:= true ->
            maybe_start_queued(State0#state{connects = Connects});
        {error, Reason} ->
            Error = {Connect#connect.current, Reason},
            Retry = Connect#connect{
                assoc_id = undefined,
                async = undefined,
                errors = [Error | Connect#connect.errors]
            },
            case connect_next(Retry, State0) of
                {ok, Next} ->
                    maybe_start_queued(State0#state{connects = [Next | Connects]});
                {error, ConnectReason} ->
                    maybe_demonitor(Connect#connect.monitor),
                    Connect#connect.owner !
                        {esock, Connect#connect.ref, {error, ConnectReason}},
                    maybe_start_queued(State0#state{connects = Connects})
            end
    end.

-spec connect_message_result(socket:socket(), term()) ->
    {ok, integer() | undefined} | {error, term()}.
connect_message_result(Socket, {'$socket', Socket, select, _Handle}) ->
    esock_socket_api:finish_connect(Socket);
connect_message_result(_Socket, {'$socket', _SocketRef, completion, {_Handle, ok}}) ->
    {ok, undefined};
connect_message_result(_Socket, {'$socket', _SocketRef, completion, {_Handle, {ok, AssocId}}}) ->
    {ok, AssocId};
connect_message_result(_Socket, {'$socket', _SocketRef, completion, {_Handle, {error, Reason}}}) ->
    {error, Reason};
connect_message_result(_Socket, {'$socket', _SocketRef, abort, {_Handle, Reason}}) ->
    {error, Reason}.

-spec handle_listener_message(term(), socket_state()) -> socket_state().
handle_listener_message(Message, #state{socket = {socket, Socket}} = State0) ->
    case esock_socket_api:listener_message(Socket, Message) of
        {ok, {event, RemoteAddr, RemotePort, Event}} ->
            rearm(handle_sctp(RemoteAddr, RemotePort, {[], Event}, State0));
        {ok, {data, RemoteAddr, RemotePort, Info, Data}} ->
            rearm(handle_sctp(RemoteAddr, RemotePort, {[Info], Data}, State0));
        pending ->
            State0;
        ignore ->
            State0;
        {error, closed} ->
            exit({shutdown, {socket_closed, closed}});
        {error, Reason} ->
            exit({recvmsg, Reason})
    end.

take_connect_by_async(Message, Connects) ->
    case socket_message_handle(Message) of
        undefined ->
            false;
        Handle ->
            take_first(
                fun(Connect) -> async_handle(Connect#connect.async) =:= Handle end,
                Connects
            )
    end.

-spec socket_message_handle(term()) -> reference() | undefined.
socket_message_handle({'$socket', _Socket, select, Handle}) -> Handle;
socket_message_handle({'$socket', _Socket, completion, {Handle, _Result}}) -> Handle;
socket_message_handle({'$socket', _Socket, abort, {Handle, _Reason}}) -> Handle;
socket_message_handle(_Message) -> undefined.

-spec async_handle(esock_socket_api:async_info() | undefined) -> reference() | undefined.
async_handle({select_info, _Operation, Handle}) -> Handle;
async_handle({completion_info, _Operation, Handle}) -> Handle;
async_handle(_) -> undefined.

cancel_async(#connect{async = undefined}, State) ->
    State;
cancel_async(#connect{async = Async}, #state{socket = {socket, Socket}} = State) ->
    _ = esock_socket_api:cancel(Socket, Async),
    State.

-spec handle_info(term(), state()) -> {noreply, state()} | {stop, term(), state()}.
handle_info(
    {sctp, Socket, RemoteAddr, RemotePort, Data},
    #state{socket = {_Backend, Socket}} = State0
) ->
    State = handle_sctp(RemoteAddr, RemotePort, Data, State0),
    {noreply, rearm(State)};
handle_info(
    {'$socket', Socket, _Tag, _Info} = Message,
    #state{socket = {socket, Socket}} = State0
) ->
    {noreply, handle_socket_message(Message, State0)};
handle_info({esock_gen_tcp, accepted, Socket}, #state{socket = {gen_tcp, _Listener}} = State0) ->
    {noreply, tcp_accepted(Socket, State0)};
handle_info(
    {esock_gen_tcp, connected, Connector, Socket},
    #state{socket = {gen_tcp, _Listener}} = State0
) ->
    {noreply, tcp_connected(Connector, Socket, State0)};
handle_info(
    {esock_gen_tcp, connect_failed, Connector, Reason},
    #state{socket = {gen_tcp, _Listener}} = State0
) ->
    {noreply, tcp_connect_failed(Connector, Reason, State0)};
handle_info({pending_timeout, PendingRef, Phase}, State0) ->
    {noreply, pending_timed_out(PendingRef, Phase, State0)};
handle_info(
    {'EXIT', Socket, Reason},
    #state{socket = {gen_sctp, Socket}} = State
) ->
    {stop, {shutdown, {socket_closed, Reason}}, State};
%% A listening socket or acceptor that exits stops the socket. A connector
%% that exits before it reports has failed, or was killed because its
%% connect was cancelled. Connections this process closed exit here too.
handle_info({'EXIT', From, Reason}, #state{socket = {gen_tcp, Listener}} = State0) ->
    case esock_gen_tcp:member(From, Listener) of
        true -> {stop, {shutdown, {socket_closed, Reason}}, State0};
        false -> {noreply, tcp_connect_failed(From, Reason, State0)}
    end;
handle_info(
    {stop_if_unused, StopRef},
    #state{stop_timer = {StopRef, _TimerRef}, leases = Leases} = State
) ->
    case map_size(Leases) of
        0 -> {stop, normal, State#state{stop_timer = undefined}};
        _ -> {noreply, State#state{stop_timer = undefined}}
    end;
handle_info({'DOWN', Monitor, process, _Pid, _Reason}, State0) ->
    State1 = remove_monitor(Monitor, State0),
    {noreply, maybe_schedule_stop(State1)};
handle_info(_Message, State) ->
    {noreply, State}.

-spec terminate(term(), state()) -> ok.
terminate(_Reason, State) ->
    maps:foreach(
        fun(_Ref, #pending{socket = Socket}) ->
            close_socket(Socket)
        end,
        State#state.pending
    ),
    close_socket(State#state.socket),
    try esock_registry:socket_down(self()) of
        ok -> ok
    catch
        _:_ -> ok
    end,
    ok.

%% A socket that stops during a call has stopped serving its leases,
%% whatever the reason it stopped for.
call(Pid, Request) ->
    try gen_server:call(Pid, Request, infinity) of
        Reply -> Reply
    catch
        exit:{_Reason, {gen_server, call, _}} -> {error, socket_stopping}
    end.

normalize_local_config(
    LocalAddrs0,
    LocalPort,
    SocketOptions,
    PendingTimeout,
    MaxPending,
    Protocol,
    Backend,
    StartListening,
    RejectUnmatched,
    StopLinger
) when
    ?IS_PROPER_LIST(LocalAddrs0),
    LocalAddrs0 =/= [],
    is_integer(LocalPort),
    0 =< LocalPort,
    LocalPort =< 65535,
    ?IS_PROPER_LIST(SocketOptions),
    (Protocol =:= sctp andalso
        (Backend =:= gen_sctp orelse Backend =:= socket orelse Backend =:= tcp)) orelse
        (Protocol =:= tcp andalso Backend =:= gen_tcp),
    is_boolean(StartListening),
    is_boolean(RejectUnmatched),
    (is_integer(PendingTimeout) andalso 0 < PendingTimeout) orelse PendingTimeout =:= infinity,
    (is_integer(MaxPending) andalso 0 < MaxPending) orelse MaxPending =:= infinity,
    is_integer(StopLinger),
    0 =< StopLinger
->
    case normalize_addresses(LocalAddrs0) of
        {ok, LocalAddrs} ->
            case same_family(LocalAddrs) andalso valid_socket_options(SocketOptions) of
                true -> bindable(Protocol, LocalAddrs);
                false -> {error, {invalid_socket_options, SocketOptions}}
            end;
        {error, _} = Error ->
            Error
    end;
normalize_local_config(
    LocalAddrs,
    LocalPort,
    SocketOptions,
    PendingTimeout,
    MaxPending,
    Protocol,
    Backend,
    StartListening,
    RejectUnmatched,
    StopLinger
) ->
    {error,
        {invalid_socket_options, #{
            local_addrs => LocalAddrs,
            local_port => LocalPort,
            socket_options => SocketOptions,
            pending_timeout => PendingTimeout,
            max_pending => MaxPending,
            protocol => Protocol,
            backend => Backend,
            start_listening => StartListening,
            reject_unmatched => RejectUnmatched,
            stop_linger => StopLinger
        }}}.

%% A TCP socket binds one address. One bound to a wildcard address holds
%% the port on every address, so the sockets for the other addresses could
%% not bind it.
bindable(tcp, [_, _ | _] = LocalAddrs) ->
    case lists:any(fun is_wildcard/1, LocalAddrs) of
        true -> {error, {invalid_socket_options, #{protocol => tcp, local_addrs => LocalAddrs}}};
        false -> {ok, LocalAddrs}
    end;
bindable(_Protocol, LocalAddrs) ->
    {ok, LocalAddrs}.

is_wildcard({0, 0, 0, 0}) -> true;
is_wildcard({0, 0, 0, 0, 0, 0, 0, 0}) -> true;
is_wildcard(_Address) -> false.

normalize_addresses(Addrs) ->
    try
        {ok, lists:usort([normalize_address(Addr) || Addr <- Addrs])}
    catch
        throw:{invalid_address, _} = Error -> {error, Error}
    end.

%% A remote address names the peer itself. The unspecified address names
%% no peer: a registration holding it can never match an association.
normalize_remote_addresses(Addrs) ->
    case lists:search(fun unspecified_address/1, Addrs) of
        {value, Address} -> {error, {invalid_address, Address}};
        false -> normalize_addresses(Addrs)
    end.

unspecified_address(any) -> true;
unspecified_address({0, 0, 0, 0}) -> true;
unspecified_address({0, 0, 0, 0, 0, 0, 0, 0}) -> true;
unspecified_address(_Address) -> false.

normalize_address(loopback) ->
    {127, 0, 0, 1};
normalize_address(any) ->
    {0, 0, 0, 0};
normalize_address({A, B, C, D} = Address) when
    is_integer(A),
    0 =< A,
    A =< 255,
    is_integer(B),
    0 =< B,
    B =< 255,
    is_integer(C),
    0 =< C,
    C =< 255,
    is_integer(D),
    0 =< D,
    D =< 255
->
    Address;
normalize_address({A, B, C, D, E, F, G, H} = Address) when
    is_integer(A),
    0 =< A,
    A =< 65535,
    is_integer(B),
    0 =< B,
    B =< 65535,
    is_integer(C),
    0 =< C,
    C =< 65535,
    is_integer(D),
    0 =< D,
    D =< 65535,
    is_integer(E),
    0 =< E,
    E =< 65535,
    is_integer(F),
    0 =< F,
    F =< 65535,
    is_integer(G),
    0 =< G,
    G =< 65535,
    is_integer(H),
    0 =< H,
    H =< 65535
->
    Address;
normalize_address(Address) ->
    throw({invalid_address, Address}).

same_family([First | Rest]) ->
    Size = tuple_size(First),
    lists:all(fun(Address) -> tuple_size(Address) =:= Size end, Rest).

valid_socket_options(Options) ->
    Reserved = [active, binary, list, mode, ip, ifaddr, port, sctp_events, type],
    not lists:any(
        fun
            ({Key, _}) -> lists:member(Key, Reserved);
            (Key) -> lists:member(Key, Reserved)
        end,
        Options
    ).

compatible(New, Existing) ->
    Keys = [
        protocol,
        backend,
        local_addrs,
        local_port,
        pending_timeout,
        max_pending,
        reject_unmatched,
        stop_linger
    ],
    maps:with(Keys, New) =:= maps:with(Keys, Existing) andalso
        canonical_socket_options(New) =:= canonical_socket_options(Existing).

-doc """
The settings a lease asks for, independent of how it wrote them down.

Options that write separate settings on the socket can be listed in any
order, so two leases that list them in a different order ask for the
same thing. Repeats of one name are kept in order and in full: an SCTP
struct option such as `sctp_rtoinfo` leaves the fields it does not set
alone, so an earlier entry can still be in effect after a later one, and
collapsing the repeats would call two different sockets equal. Options
with different names that write one setting between them are kept in
order for the same reason.
""".
canonical_socket_options(Config) ->
    Options = maps:get(socket_options, Config, []),
    Grouped = lists:foldl(
        fun(Option, Acc) ->
            Setting = socket_option_setting(socket_option_name(Option)),
            maps:update_with(Setting, fun(Listed) -> [Option | Listed] end, [Option], Acc)
        end,
        #{},
        Options
    ),
    lists:sort([{Setting, lists:reverse(Listed)} || {Setting, Listed} <- maps:to_list(Grouped)]).

socket_option_name(Option) when is_tuple(Option), tuple_size(Option) > 0 ->
    element(1, Option);
socket_option_name(Option) ->
    Option.

%% The setting an option writes, named after one of the options that
%% write it. `recbuf` also raises the gen_sctp driver `buffer`, Linux
%% applies both reuse port options to SO_REUSEPORT, and the delayed SACK
%% time is also one of the peer address parameters, so in each pair the
%% order the options are written in can change the socket.
socket_option_setting(recbuf) -> buffer;
socket_option_setting(reuseport_lb) -> reuseport;
socket_option_setting(sctp_delayed_ack_time) -> sctp_peer_addr_params;
socket_option_setting(Name) -> Name.

-spec open(config()) ->
    {ok, backend_socket(), [inet:ip_address()], inet:port_number()} | {error, term()}.
open(Config) ->
    case maps:get(backend, Config) of
        gen_sctp -> open_gen_sctp(gen_sctp, Config);
        tcp -> open_gen_sctp(esock_tcp, Config);
        socket -> open_socket_api(Config);
        gen_tcp -> open_gen_tcp(Config)
    end.

-spec open_gen_sctp(gen_sctp | esock_tcp, config(gen_sctp | tcp)) ->
    {ok, gen_sctp_socket(), [inet:ip_address()], inet:port_number()} | {error, term()}.
open_gen_sctp(Module, Config) ->
    LocalAddrs = maps:get(local_addrs, Config),
    LocalPort = maps:get(local_port, Config),
    UserOptions = maps:get(socket_options, Config),
    AddressOptions = [{ip, Address} || Address <- LocalAddrs],
    Options = [binary, {active, once}, {port, LocalPort} | AddressOptions ++ UserOptions],
    case Module:open(Options) of
        {ok, Socket} ->
            ListenResult =
                case maps:get(start_listening, Config) of
                    true -> esock_gen_sctp:listen(Socket, true);
                    false -> ok
                end,
            case ListenResult of
                ok ->
                    case socket_names(Socket, LocalAddrs, LocalPort) of
                        {ok, ActualAddrs, ActualPort} ->
                            {ok, {gen_sctp, Socket}, ActualAddrs, ActualPort};
                        {error, Reason} ->
                            esock_gen_sctp:close(Socket),
                            {error, Reason}
                    end;
                {error, Reason} ->
                    esock_gen_sctp:close(Socket),
                    {error, {listen, Reason}}
            end;
        {error, Reason} ->
            {error, {open, Reason}}
    end.

-spec open_socket_api(config(socket)) ->
    {ok, socket_api_socket(), [inet:ip_address()], inet:port_number()} | {error, term()}.
open_socket_api(Config) ->
    case
        esock_socket_api:open(
            maps:get(local_addrs, Config),
            maps:get(local_port, Config),
            maps:get(socket_options, Config),
            maps:get(start_listening, Config)
        )
    of
        {ok, Socket, LocalAddrs, LocalPort} ->
            {ok, {socket, Socket}, LocalAddrs, LocalPort};
        {error, _} = Error ->
            Error
    end.

%% A TCP socket opens its listening sockets when a lease first listens, so
%% one that only makes outgoing connections does not listen.
-spec open_gen_tcp(config(gen_tcp)) ->
    {ok, gen_tcp_listener(), [inet:ip_address()], inet:port_number()} | {error, term()}.
open_gen_tcp(Config) ->
    LocalAddrs = maps:get(local_addrs, Config),
    LocalPort = maps:get(local_port, Config),
    Listener = esock_gen_tcp:new(),
    case maps:get(start_listening, Config) of
        true ->
            Options = maps:get(socket_options, Config),
            case esock_gen_tcp:listen(Listener, LocalAddrs, LocalPort, Options) of
                {ok, Listening, Port} -> {ok, {gen_tcp, Listening}, LocalAddrs, Port};
                {error, Reason} -> {error, {open, Reason}}
            end;
        false ->
            {ok, {gen_tcp, Listener}, LocalAddrs, LocalPort}
    end.

-spec socket_names(esock_gen_sctp:socket(), [inet:ip_address()], inet:port_number()) ->
    {ok, [inet:ip_address()], inet:port_number()} | {error, term()}.
socket_names(Socket, ConfiguredAddrs, ConfiguredPort) ->
    esock_names:socket(esock_gen_sctp:socknames(Socket), ConfiguredAddrs, ConfiguredPort).

register_peer_route(Lease, Options, Caller, State0) when is_map(Options) ->
    Acceptor = maps:get(acceptor, Options, Caller),
    RemoteAddrs0 = maps:get(remote_addrs, Options, any),
    RemotePort = maps:get(remote_port, Options, any),
    case normalize_peer(RemoteAddrs0, RemotePort, Acceptor) of
        {ok, RemoteAddrs} ->
            Route = #route{
                ref = make_ref(),
                lease = Lease,
                acceptor = Acceptor,
                monitor = erlang:monitor(process, Acceptor),
                remote_addrs = RemoteAddrs,
                remote_port = RemotePort
            },
            case conflicting_route(Route, State0#state.routes) of
                false ->
                    State = assign_pending(Route, State0),
                    {reply, {ok, Route#route.ref}, State};
                #route{ref = ExistingRef} ->
                    erlang:demonitor(Route#route.monitor, [flush]),
                    {reply, {error, {peer_conflict, ExistingRef}}, State0}
            end;
        {error, _} = Error ->
            {reply, Error, State0}
    end;
register_peer_route(_Lease, Options, _Caller, State) ->
    {reply, {error, {invalid_peer_options, Options}}, State}.

normalize_peer(any, RemotePort, Acceptor) when
    is_pid(Acceptor), RemotePort =:= any
->
    {ok, any};
normalize_peer(any, RemotePort, Acceptor) when
    is_pid(Acceptor), is_integer(RemotePort), 0 < RemotePort, RemotePort =< 65535
->
    {ok, any};
normalize_peer(RemoteAddrs0, RemotePort, Acceptor) when
    is_pid(Acceptor),
    ?IS_PROPER_LIST(RemoteAddrs0),
    RemoteAddrs0 =/= [],
    ((is_integer(RemotePort) andalso 0 < RemotePort andalso RemotePort =< 65535) orelse
        RemotePort =:= any)
->
    normalize_remote_addresses(RemoteAddrs0);
normalize_peer(RemoteAddrs, RemotePort, Acceptor) ->
    {error,
        {invalid_peer_options, #{
            remote_addrs => RemoteAddrs,
            remote_port => RemotePort,
            acceptor => Acceptor
        }}}.

conflicting_route(Route, Routes) ->
    case [Existing || Existing <- Routes, routes_overlap(Route, Existing)] of
        [] -> false;
        [Existing | _] -> Existing
    end.

routes_overlap(
    #route{remote_addrs = Addrs1, remote_port = Port1},
    #route{remote_addrs = Addrs2, remote_port = Port2}
) ->
    ports_overlap(Port1, Port2) andalso addresses_overlap(Addrs1, Addrs2).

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

assign_pending(Route, State0) ->
    Pending = State0#state.pending,
    case
        take_first(
            fun(PendingRef) ->
                case maps:get(PendingRef, Pending) of
                    #pending{peer_ref = undefined, info = Info} ->
                        route_matches(Route, Info);
                    #pending{} ->
                        false
                end
            end,
            queue:to_list(State0#state.pending_order)
        )
    of
        {value, PendingRef, PendingOrder} ->
            dispatch(
                Route,
                maps:get(PendingRef, Pending),
                State0#state{
                    pending_order = queue:from_list(PendingOrder),
                    unmatched_count = State0#state.unmatched_count - 1
                }
            );
        false ->
            State0#state{routes = State0#state.routes ++ [Route]}
    end.

route_matches(#route{remote_addrs = Addrs, remote_port = Port}, Info) ->
    PeerAddrs = maps:get(remote_addrs, Info),
    PeerPort = maps:get(remote_port, Info),
    port_matches(Port, PeerPort) andalso address_matches(Addrs, PeerAddrs).

port_matches(any, _Port) -> true;
port_matches(Port, Port) -> true;
port_matches(_Configured, _Actual) -> false.

address_matches(any, _Addrs) ->
    true;
address_matches(Configured, Actual) ->
    lists:any(fun(Address) -> lists:member(Address, Actual) end, Configured).

dispatch(Route, Pending0, State0) ->
    SocketRef = #esock_socket_ref{pid = self(), lease = Route#route.lease},
    Info = Pending0#pending.info,
    Route#route.acceptor !
        {
            esock,
            Route#route.ref,
            {association, SocketRef, Pending0#pending.ref, Info}
        },
    cancel_timer(Pending0#pending.timer),
    Pending = Pending0#pending{
        timer = start_pending_timer(
            handoff_timeout(State0#state.config), Pending0#pending.ref, dispatched
        ),
        peer_ref = Route#route.ref,
        acceptor = Route#route.acceptor,
        monitor = Route#route.monitor,
        lease = Route#route.lease
    },
    PendingMap = (State0#state.pending)#{Pending#pending.ref => Pending},
    State0#state{pending = PendingMap}.

start_connect(Lease, Options, Caller, #state{socket = {Backend, _Socket}} = State0) when
    is_map(Options)
->
    Owner = maps:get(owner, Options, Caller),
    RemoteAddrs0 = maps:get(remote_addrs, Options, undefined),
    RemotePort = maps:get(remote_port, Options, undefined),
    ConnectOptions = maps:get(connect_options, Options, []),
    case normalize_connect(RemoteAddrs0, RemotePort, Owner, ConnectOptions) of
        {ok, RemoteAddrs} ->
            case conflicting_connect(RemoteAddrs, RemotePort, State0#state.connects) of
                false ->
                    Ref = make_ref(),
                    Monitor = erlang:monitor(process, Owner),
                    Connect0 = #connect{
                        ref = Ref,
                        lease = Lease,
                        owner = Owner,
                        monitor = Monitor,
                        remote_addrs = RemoteAddrs,
                        remaining = RemoteAddrs,
                        current = hd(RemoteAddrs),
                        remote_port = RemotePort,
                        options = ConnectOptions
                    },
                    case connect_can_start(Connect0, State0#state.connects, Backend) of
                        false ->
                            {reply, {ok, Ref}, State0#state{
                                connects = [Connect0 | State0#state.connects]
                            }};
                        true ->
                            case connect_next(Connect0, State0) of
                                {ok, Connect} ->
                                    State = maybe_start_queued(State0#state{
                                        connects = [Connect | State0#state.connects]
                                    }),
                                    {reply, {ok, Ref}, State};
                                {error, Reason} ->
                                    erlang:demonitor(Monitor, [flush]),
                                    {reply, {error, Reason}, State0}
                            end
                    end;
                #connect{ref = ExistingRef} ->
                    {reply, {error, {connect_conflict, ExistingRef}}, State0}
            end;
        {error, _} = Error ->
            {reply, Error, State0}
    end;
start_connect(_Lease, Options, _Caller, State) ->
    {reply, {error, {invalid_connect_options, Options}}, State}.

normalize_connect(RemoteAddrs0, RemotePort, Owner, ConnectOptions) when
    ?IS_PROPER_LIST(RemoteAddrs0),
    RemoteAddrs0 =/= [],
    is_pid(Owner),
    is_integer(RemotePort),
    0 < RemotePort,
    RemotePort =< 65535,
    ?IS_PROPER_LIST(ConnectOptions)
->
    case valid_socket_options(ConnectOptions) of
        true -> normalize_remote_addresses(RemoteAddrs0);
        false -> invalid_connect_options(RemoteAddrs0, RemotePort, Owner, ConnectOptions)
    end;
normalize_connect(RemoteAddrs, RemotePort, Owner, ConnectOptions) ->
    invalid_connect_options(RemoteAddrs, RemotePort, Owner, ConnectOptions).

invalid_connect_options(RemoteAddrs, RemotePort, Owner, ConnectOptions) ->
    {error,
        {invalid_connect_options, #{
            remote_addrs => RemoteAddrs,
            remote_port => RemotePort,
            owner => Owner,
            connect_options => ConnectOptions
        }}}.

conflicting_connect(RemoteAddrs, RemotePort, Connects) ->
    case
        [
            Connect
         || Connect <- Connects,
            Connect#connect.canceled =:= false,
            Connect#connect.remote_port =:= RemotePort,
            addresses_overlap(RemoteAddrs, Connect#connect.remote_addrs)
        ]
    of
        [] -> false;
        [Connect | _] -> Connect
    end.

connect_next(#connect{remaining = []} = Connect, _State) ->
    {error, {connect, lists:reverse(Connect#connect.errors)}};
connect_next(#connect{remaining = [Address | Rest]} = Connect0, State) ->
    case
        contain(fun() ->
            connect_init(State, Address, Connect0#connect.remote_port, Connect0#connect.options)
        end)
    of
        {ok, AssocId} ->
            {ok, Connect0#connect{
                assoc_id = AssocId,
                started = true,
                async = undefined,
                current = Address,
                remaining = Rest
            }};
        {ok, AssocId, Async} ->
            {ok, Connect0#connect{
                assoc_id = AssocId,
                started = true,
                async = Async,
                current = Address,
                remaining = Rest
            }};
        {connector, Connector} ->
            {ok, Connect0#connect{
                connector = Connector,
                started = true,
                current = Address,
                remaining = Rest
            }};
        {error, Reason} ->
            Error = {Address, Reason},
            connect_next(
                Connect0#connect{remaining = Rest, errors = [Error | Connect0#connect.errors]},
                State
            )
    end.

connect_can_start(Connect, Connects, gen_sctp) ->
    not ambiguous_canceled_connect(Connect, Connects);
connect_can_start(Connect, Connects, socket) ->
    not socket_connect_pending(Connects) andalso
        not ambiguous_canceled_connect(Connect, Connects);
%% A new TCP connection to a peer can have the addresses and ports of a
%% cancelled attempt to that peer, so it waits until the connector of the
%% cancelled attempt, and with it its connection, is gone.
connect_can_start(Connect, Connects, gen_tcp) ->
    not ambiguous_canceled_connect(Connect, Connects).

socket_connect_pending(Connects) ->
    lists:any(
        fun
            (#connect{started = true, async = Async}) ->
                Async =/= undefined;
            (_) ->
                false
        end,
        Connects
    ).

ambiguous_canceled_connect(Connect, Connects) ->
    lists:any(
        fun
            (#connect{canceled = true, started = true, assoc_id = undefined} = Existing) ->
                Existing#connect.remote_port =:= Connect#connect.remote_port andalso
                    addresses_overlap(
                        Existing#connect.remote_addrs, Connect#connect.remote_addrs
                    );
            (_) ->
                false
        end,
        Connects
    ).

maybe_start_queued(#state{socket = {Backend, _Socket}, connects = Connects} = State0) ->
    case socket_connect_pending(Connects) of
        true ->
            State0;
        false ->
            case
                take_last(
                    fun(Connect) ->
                        Connect#connect.started =:= false andalso
                            connect_can_start(Connect, Connects, Backend)
                    end,
                    Connects
                )
            of
                {value, Connect0, Rest} ->
                    case connect_next(Connect0, State0) of
                        {ok, Connect} ->
                            maybe_start_queued(State0#state{connects = [Connect | Rest]});
                        {error, Reason} ->
                            maybe_demonitor(Connect0#connect.monitor),
                            Connect0#connect.owner !
                                {esock, Connect0#connect.ref, {error, Reason}},
                            maybe_start_queued(State0#state{connects = Rest})
                    end;
                false ->
                    State0
            end
    end.

accept_pending(Lease, Caller, PendingRef, Owner, Options, State0) ->
    case maps:take(PendingRef, State0#state.pending) of
        {#pending{peer_ref = undefined}, _PendingMap} ->
            {reply, {error, not_assigned}, State0};
        {#pending{acceptor = Acceptor, lease = PendingLease}, _PendingMap} when
            Acceptor =/= Caller; PendingLease =/= Lease
        ->
            {reply, {error, not_owner}, State0};
        {Pending, PendingMap} ->
            cancel_timer(Pending#pending.timer),
            maybe_demonitor(Pending#pending.monitor),
            Socket = Pending#pending.socket,
            case
                contain(fun() ->
                    prepare_handoff(Socket, Pending#pending.assoc_id, Owner, Options)
                end)
            of
                ok ->
                    Assoc = make_assoc(
                        Socket,
                        Pending#pending.assoc_id,
                        Pending#pending.info
                    ),
                    {reply, {ok, Assoc}, State0#state{pending = PendingMap}};
                {error, Reason} ->
                    close_socket(Socket),
                    {reply, {error, {handoff, Reason}}, State0#state{pending = PendingMap}}
            end;
        error ->
            {reply, {error, not_found}, State0}
    end.

%% Caller supplied options reach OTP calls that raise on some malformed
%% values instead of returning an error. The socket process is shared, so
%% such an exception is returned to the caller as an error.
contain(Fun) ->
    try
        Fun()
    catch
        error:Reason -> {error, Reason}
    end.

-spec prepare_handoff
    (
        gen_sctp_socket(),
        gen_sctp:assoc_id(),
        pid(),
        [esock:socket_option()]
    ) -> result();
    (socket_api_socket(), integer(), pid(), [esock:socket_option()]) -> result();
    (gen_tcp_socket(), undefined, pid(), [esock:socket_option()]) -> result().
prepare_handoff({gen_sctp, Socket}, _AssocId, Owner, Options) ->
    PassiveOptions = proplists:delete(active, Options) ++ [{active, false}],
    case inet:setopts(Socket, PassiveOptions) of
        ok -> esock_gen_sctp:controlling_process(Socket, Owner);
        {error, _} = Error -> Error
    end;
prepare_handoff({socket, Socket}, _AssocId, Owner, Options) ->
    PassiveOptions = proplists:delete(active, Options),
    case esock_socket_api:setopts(Socket, PassiveOptions) of
        ok -> esock_socket_api:controlling_process(Socket, Owner);
        {error, _} = Error -> Error
    end;
prepare_handoff({gen_tcp, Socket}, _AssocId, Owner, Options) ->
    PassiveOptions = proplists:delete(active, Options) ++ [{active, false}],
    case inet:setopts(Socket, PassiveOptions) of
        ok -> gen_tcp:controlling_process(Socket, Owner);
        {error, _} = Error -> Error
    end.

handle_sctp(
    RemoteAddr,
    RemotePort,
    {_Ancillary, #sctp_assoc_change{state = comm_up} = Change},
    State0
) ->
    association_up(RemoteAddr, RemotePort, Change, State0);
handle_sctp(
    RemoteAddr,
    RemotePort,
    {_Ancillary, #sctp_assoc_change{} = Change},
    State0
) ->
    association_failed(RemoteAddr, RemotePort, Change, State0);
handle_sctp(_RemoteAddr, _RemotePort, _Data, State) ->
    State.

association_up(RemoteAddr, RemotePort, Change, State0) ->
    AssocId = Change#sctp_assoc_change.assoc_id,
    case peeloff(State0#state.socket, AssocId) of
        {ok, AssocSocket} ->
            case prepare_peeled(AssocSocket) of
                ok ->
                    route_association(AssocSocket, RemoteAddr, RemotePort, Change, State0);
                {error, Reason} ->
                    close_socket(AssocSocket),
                    association_setup_failed(
                        RemoteAddr, RemotePort, Change, {setopts, Reason}, State0
                    )
            end;
        {error, Reason} ->
            _ = abort(State0#state.socket, AssocId),
            association_setup_failed(
                RemoteAddr, RemotePort, Change, {peeloff, Reason}, State0
            )
    end.

association_setup_failed(RemoteAddr, RemotePort, Change, Reason, State0) ->
    AssocId = Change#sctp_assoc_change.assoc_id,
    case take_connect_for_event(AssocId, RemoteAddr, RemotePort, State0#state.connects) of
        {value, Connect, Connects} ->
            maybe_demonitor(Connect#connect.monitor),
            State1 = cancel_async(Connect, State0#state{connects = Connects}),
            case Connect#connect.canceled of
                true ->
                    ok;
                false ->
                    Connect#connect.owner !
                        {esock, Connect#connect.ref, {error, {association_setup, Reason}}}
            end,
            maybe_start_queued(State1);
        false ->
            State0
    end.

route_association(AssocSocket, RemoteAddr, RemotePort, Change, State0) ->
    Info = peer_info(AssocSocket, RemoteAddr, RemotePort, Change, State0),
    AssocId = Change#sctp_assoc_change.assoc_id,
    case take_connect_for_event(AssocId, RemoteAddr, RemotePort, State0#state.connects) of
        {value, #connect{canceled = true} = Connect, Connects} ->
            close_socket(AssocSocket),
            maybe_start_queued(cancel_async(Connect, State0#state{connects = Connects}));
        {value, Connect, Connects} ->
            maybe_start_queued(
                complete_connect(
                    AssocSocket, Change, Info, Connect, State0#state{connects = Connects}
                )
            );
        false ->
            queue_incoming(AssocSocket, AssocId, Info, State0)
    end.

complete_connect(AssocSocket, Change, Info, Connect, State0) ->
    maybe_demonitor(Connect#connect.monitor),
    State1 = cancel_async(Connect, State0),
    case controlling_process(AssocSocket, Connect#connect.owner) of
        ok ->
            Assoc = make_assoc(
                AssocSocket,
                Change#sctp_assoc_change.assoc_id,
                Info
            ),
            Connect#connect.owner ! {esock, Connect#connect.ref, {connected, Assoc, Info}},
            State1;
        {error, Reason} ->
            close_socket(AssocSocket),
            Connect#connect.owner ! {esock, Connect#connect.ref, {error, {handoff, Reason}}},
            State1
    end.

queue_incoming(AssocSocket, AssocId, Info, State0) ->
    PendingRef = make_ref(),
    Timeout = maps:get(pending_timeout, State0#state.config),
    Timer = start_pending_timer(Timeout, PendingRef, unmatched),
    Pending = #pending{
        ref = PendingRef,
        socket = AssocSocket,
        assoc_id = AssocId,
        info = Info,
        timer = Timer
    },
    case take_matching_route(Pending#pending.info, State0#state.routes) of
        {value, Route, Routes} ->
            PendingMap = (State0#state.pending)#{PendingRef => Pending},
            dispatch(
                Route,
                Pending,
                State0#state{pending = PendingMap, routes = Routes}
            );
        {error, {ambiguous_peer, Matching}} ->
            cancel_timer(Timer),
            logger:warning(
                "Dropping SCTP association from ~p:~p: it matches ~p registered "
                "peers ~p, so esock cannot tell which one owns it. A multihomed "
                "peer announcing addresses from more than one registration must "
                "be registered once with all of its addresses.",
                [
                    maps:get(remote_addrs, Info),
                    maps:get(remote_port, Info),
                    length(Matching),
                    [
                        #{
                            peer_ref => Route#route.ref,
                            remote_addrs => Route#route.remote_addrs,
                            remote_port => Route#route.remote_port
                        }
                     || Route <- Matching
                    ]
                ]
            ),
            close_socket(AssocSocket),
            State0;
        false ->
            case
                maps:get(reject_unmatched, State0#state.config) orelse
                    pending_limit_reached(State0)
            of
                true ->
                    cancel_timer(Timer),
                    close_socket(AssocSocket),
                    State0;
                false ->
                    PendingMap = (State0#state.pending)#{PendingRef => Pending},
                    State0#state{
                        pending = PendingMap,
                        pending_order = queue:in(PendingRef, State0#state.pending_order),
                        unmatched_count = State0#state.unmatched_count + 1
                    }
            end
    end.

%% The cap applies to the unmatched backlog, which is what `pending_order`
%% holds and `unmatched_count` counts. Associations already handed to an
%% acceptor are bounded by the handoff timeout instead, and must not
%% shrink the backlog available to peers nobody has registered for yet.
pending_limit_reached(#state{config = Config, unmatched_count = Unmatched}) ->
    MaxPending = maps:get(max_pending, Config),
    MaxPending =/= infinity andalso Unmatched >= MaxPending.

association_failed(RemoteAddr, RemotePort, Change, State0) ->
    AssocId = Change#sctp_assoc_change.assoc_id,
    case take_connect_for_event(AssocId, RemoteAddr, RemotePort, State0#state.connects) of
        {value, #connect{canceled = true} = Connect, Connects} ->
            maybe_start_queued(cancel_async(Connect, State0#state{connects = Connects}));
        {value, Connect0, Connects} ->
            State1 = cancel_async(Connect0, State0#state{connects = Connects}),
            Error = {Connect0#connect.current, Change},
            Connect1 = Connect0#connect{
                assoc_id = undefined,
                async = undefined,
                errors = [Error | Connect0#connect.errors]
            },
            case connect_next(Connect1, State1) of
                {ok, Connect} ->
                    maybe_start_queued(State1#state{connects = [Connect | Connects]});
                {error, Reason} ->
                    erlang:demonitor(Connect0#connect.monitor, [flush]),
                    Connect0#connect.owner ! {esock, Connect0#connect.ref, {error, Reason}},
                    maybe_start_queued(State1)
            end;
        false ->
            State0
    end.

%% A TCP listener cannot refuse a connection, because the kernel completes
%% the handshake before the connection is accepted. While no lease
%% listens, a connection is reset at once instead, as kernel SCTP aborts
%% an association. A connection whose peer has already gone is dropped.
-spec tcp_accepted(gen_tcp:socket(), gen_tcp_state()) -> gen_tcp_state().
tcp_accepted(Socket, #state{listening = false} = State) ->
    ok = esock_gen_tcp:reset(Socket),
    State;
tcp_accepted(Socket, State) ->
    case esock_gen_tcp:peer_info(Socket) of
        {ok, Info} ->
            queue_incoming({gen_tcp, Socket}, undefined, Info, State);
        {error, _Reason} ->
            ok = esock_gen_tcp:reset(Socket),
            State
    end.

%% The connector holds the connection until it is told who gets it, so a
%% connect that was cancelled meanwhile never reaches its owner.
-spec tcp_connected(pid(), gen_tcp:socket(), gen_tcp_state()) -> gen_tcp_state().
tcp_connected(Connector, Socket, State0) ->
    case take_connect_by_connector(Connector, State0#state.connects) of
        {value, #connect{canceled = false} = Connect, Connects} ->
            State = State0#state{connects = Connects},
            case esock_gen_tcp:peer_info(Socket) of
                {ok, Info} ->
                    maybe_demonitor(Connect#connect.monitor),
                    Assoc = make_assoc({gen_tcp, Socket}, undefined, Info),
                    ok = esock_gen_tcp:hand_over(
                        Connector,
                        Connect#connect.owner,
                        Connect#connect.ref,
                        {connected, Assoc, Info}
                    ),
                    State;
                {error, Reason} ->
                    ok = esock_gen_tcp:drop(Connector),
                    retry_tcp_connect(Connect, Reason, State)
            end;
        {value, #connect{canceled = true}, _Connects} ->
            ok = esock_gen_tcp:drop(Connector),
            State0;
        false ->
            ok = esock_gen_tcp:drop(Connector),
            State0
    end.

%% A cancelled connect is kept until its connector exits, and then lets a
%% new attempt to the same peer start.
-spec tcp_connect_failed(pid() | port(), term(), gen_tcp_state()) -> gen_tcp_state().
tcp_connect_failed(Connector, Reason, State0) ->
    case take_connect_by_connector(Connector, State0#state.connects) of
        {value, #connect{canceled = true}, Connects} ->
            maybe_start_queued(State0#state{connects = Connects});
        {value, Connect, Connects} ->
            retry_tcp_connect(Connect, Reason, State0#state{connects = Connects});
        false ->
            State0
    end.

retry_tcp_connect(Connect0, Reason, State0) ->
    Retry = Connect0#connect{
        connector = undefined,
        errors = [{Connect0#connect.current, Reason} | Connect0#connect.errors]
    },
    case connect_next(Retry, State0) of
        {ok, Connect} ->
            State0#state{connects = [Connect | State0#state.connects]};
        {error, ConnectReason} ->
            maybe_demonitor(Connect0#connect.monitor),
            Connect0#connect.owner ! {esock, Connect0#connect.ref, {error, ConnectReason}},
            State0
    end.

peer_info(Socket, RemoteAddr, RemotePort, Change, State) ->
    AssocId = Change#sctp_assoc_change.assoc_id,
    {RemoteAddrs, ActualRemotePort} = names(
        Socket, peernames, AssocId, [RemoteAddr], RemotePort
    ),
    {LocalAddrs, ActualLocalPort} = names(
        Socket,
        socknames,
        AssocId,
        State#state.local_addrs,
        State#state.local_port
    ),
    #{
        local_addrs => LocalAddrs,
        local_port => ActualLocalPort,
        remote_addrs => RemoteAddrs,
        remote_port => ActualRemotePort,
        inbound_streams => Change#sctp_assoc_change.inbound_streams,
        outbound_streams => Change#sctp_assoc_change.outbound_streams
    }.

-spec names
    (
        gen_sctp_socket(),
        socknames | peernames,
        gen_sctp:assoc_id(),
        [inet:ip_address()],
        inet:port_number()
    ) ->
        {[inet:ip_address()], inet:port_number()};
    (
        socket_api_socket(),
        socknames | peernames,
        integer(),
        [inet:ip_address()],
        inet:port_number()
    ) ->
        {[inet:ip_address()], inet:port_number()}.
names({gen_sctp, Socket}, Function, _AssocId, DefaultAddrs, DefaultPort) ->
    esock_names:association(esock_gen_sctp:Function(Socket), DefaultAddrs, DefaultPort);
names({socket, Socket}, Function, AssocId, DefaultAddrs, DefaultPort) ->
    Result =
        case Function of
            socknames -> esock_socket_api:socknames(Socket, AssocId);
            peernames -> esock_socket_api:peernames(Socket, AssocId)
        end,
    esock_names:association(Result, DefaultAddrs, DefaultPort).

-spec make_assoc
    (gen_sctp_socket(), gen_sctp:assoc_id(), esock:peer_info()) ->
        #esock_assoc_ref{backend :: gen_sctp, socket :: esock_gen_sctp:socket()};
    (socket_api_socket(), integer(), esock:peer_info()) ->
        #esock_assoc_ref{backend :: socket, socket :: socket:socket(), assoc_id :: integer()};
    (gen_tcp_socket(), undefined, esock:peer_info()) ->
        #esock_assoc_ref{backend :: gen_tcp, socket :: gen_tcp:socket(), assoc_id :: undefined}.
make_assoc({gen_tcp, Socket}, undefined, Info) ->
    #esock_assoc_ref{
        backend = gen_tcp,
        socket = Socket,
        assoc_id = undefined,
        local_addrs = maps:get(local_addrs, Info),
        local_port = maps:get(local_port, Info),
        remote_addrs = maps:get(remote_addrs, Info),
        remote_port = maps:get(remote_port, Info)
    };
make_assoc({Backend, Socket}, AssocId, Info) ->
    #esock_assoc_ref{
        backend = Backend,
        socket = Socket,
        assoc_id = AssocId,
        local_addrs = maps:get(local_addrs, Info),
        local_port = maps:get(local_port, Info),
        remote_addrs = maps:get(remote_addrs, Info),
        remote_port = maps:get(remote_port, Info),
        inbound_streams = maps:get(inbound_streams, Info),
        outbound_streams = maps:get(outbound_streams, Info)
    }.

%% An association that several registrations could own is reported with
%% all of them, so the caller can say which registrations collided rather
%% than only that something did.
take_matching_route(Info, Routes) ->
    case [Route || Route <- Routes, route_matches(Route, Info)] of
        [] -> false;
        [#route{ref = Ref}] -> take_route(Ref, Routes);
        Matching -> {error, {ambiguous_peer, Matching}}
    end.

take_connect_by_assoc_id(AssocId, Connects) ->
    take_first(
        fun(Connect) ->
            Connect#connect.assoc_id =/= undefined andalso Connect#connect.assoc_id =:= AssocId
        end,
        Connects
    ).

take_connect_by_endpoint(RemoteAddr, RemotePort, Connects) ->
    take_last(
        fun(Connect) ->
            Connect#connect.started =:= true andalso
                Connect#connect.assoc_id =:= undefined andalso
                Connect#connect.remote_port =:= RemotePort andalso
                lists:member(RemoteAddr, Connect#connect.remote_addrs)
        end,
        Connects
    ).

take_connect_for_event(AssocId, RemoteAddr, RemotePort, Connects) ->
    case take_connect_by_assoc_id(AssocId, Connects) of
        false -> take_connect_by_endpoint(RemoteAddr, RemotePort, Connects);
        Match -> Match
    end.

take_route(Ref, Routes) ->
    take_first(fun(Route) -> Route#route.ref =:= Ref end, Routes).

take_connect(Ref, Connects) ->
    take_first(fun(Connect) -> Connect#connect.ref =:= Ref end, Connects).

take_connect_by_connector(Connector, Connects) ->
    take_first(fun(Connect) -> Connect#connect.connector =:= Connector end, Connects).

take_first(Predicate, List) ->
    take_first(Predicate, List, []).

take_last(Predicate, List) ->
    case take_first(Predicate, lists:reverse(List)) of
        {value, Value, Rest} -> {value, Value, lists:reverse(Rest)};
        false -> false
    end.

take_first(_Predicate, [], _Before) ->
    false;
take_first(Predicate, [Value | Rest], Before) ->
    case Predicate(Value) of
        true -> {value, Value, lists:reverse(Before, Rest)};
        false -> take_first(Predicate, Rest, [Value | Before])
    end.

drop_pending(PendingRef, State0) ->
    case maps:take(PendingRef, State0#state.pending) of
        {Pending, PendingMap} ->
            maybe_demonitor(Pending#pending.monitor),
            close_socket(Pending#pending.socket),
            remove_pending_order(Pending, State0#state{pending = PendingMap});
        error ->
            State0
    end.

%% Only an association that no registration has claimed is in the backlog.
remove_pending_order(#pending{ref = PendingRef, peer_ref = undefined}, State) ->
    State#state{
        pending_order = queue:delete(PendingRef, State#state.pending_order),
        unmatched_count = State#state.unmatched_count - 1
    };
remove_pending_order(#pending{}, State) ->
    State.

remove_monitor(Monitor, State0) ->
    LeaseRefs = [
        Lease
     || {Lease, {_Owner, LeaseMonitor}} <- maps:to_list(State0#state.leases),
        LeaseMonitor =:= Monitor
    ],
    State1 = lists:foldl(fun remove_lease/2, State0, LeaseRefs),
    Routes = [Route || Route <- State1#state.routes, Route#route.monitor =/= Monitor],
    StateWithConnects = cancel_matching_connects(
        fun(Connect) -> Connect#connect.monitor =:= Monitor end, State1
    ),
    PendingRefs = [
        Ref
     || {Ref, Pending} <- maps:to_list(State1#state.pending),
        Pending#pending.monitor =:= Monitor
    ],
    State2 = StateWithConnects#state{routes = Routes},
    maybe_start_queued(lists:foldl(fun drop_pending/2, State2, PendingRefs)).

remove_lease(Lease, State0) ->
    case maps:take(Lease, State0#state.leases) of
        {{_Owner, Monitor}, Leases} ->
            erlang:demonitor(Monitor, [flush]),
            Routes0 = State0#state.routes,
            {RemovedRoutes, Routes} = lists:partition(
                fun(Route) -> Route#route.lease =:= Lease end,
                Routes0
            ),
            lists:foreach(
                fun(Route) -> erlang:demonitor(Route#route.monitor, [flush]) end,
                RemovedRoutes
            ),
            StateWithConnects = cancel_matching_connects(
                fun(Connect) -> Connect#connect.lease =:= Lease end, State0
            ),
            PendingRefs = [
                Ref
             || {Ref, Pending} <- maps:to_list(State0#state.pending),
                Pending#pending.lease =:= Lease
            ],
            ListeningLeases = maps:remove(Lease, State0#state.listening_leases),
            State1 = StateWithConnects#state{
                leases = Leases, routes = Routes, listening_leases = ListeningLeases
            },
            State2 = maybe_start_queued(lists:foldl(fun drop_pending/2, State1, PendingRefs)),
            case sync_listening(State2) of
                {ok, State3} ->
                    State3;
                {error, Reason} ->
                    logger:warning("Could not update SCTP listen state: ~p", [Reason]),
                    State2
            end;
        error ->
            State0
    end.

cancel_matching_connects(Predicate, State) ->
    Connects = lists:foldr(
        fun(Connect, Acc) ->
            case Predicate(Connect) of
                false ->
                    [Connect | Acc];
                true when Connect#connect.started =:= false ->
                    maybe_demonitor(Connect#connect.monitor),
                    Acc;
                true ->
                    [
                        cancel_connect_record(
                            State#state.socket, Connect
                        )
                        | Acc
                    ]
            end
        end,
        [],
        State#state.connects
    ),
    State#state{connects = Connects}.

maybe_schedule_stop(State) ->
    maybe_schedule_stop(maps:get(stop_linger, State#state.config), State).

maybe_schedule_stop(Linger, #state{leases = Leases, stop_timer = undefined} = State) when
    map_size(Leases) =:= 0
->
    StopRef = make_ref(),
    State#state{stop_timer = {StopRef, start_stop_timer(Linger, StopRef)}};
maybe_schedule_stop(_Linger, State) ->
    State.

%% Without a linger the socket stops once it has handled the messages it
%% holds already, so a caller that releases its last lease and then opens
%% the port again, with other options too, gets a new socket.
start_stop_timer(0, StopRef) ->
    self() ! {stop_if_unused, StopRef},
    undefined;
start_stop_timer(Linger, StopRef) ->
    erlang:send_after(Linger, self(), {stop_if_unused, StopRef}).

cancel_stop(#state{stop_timer = undefined} = State) ->
    State;
cancel_stop(#state{stop_timer = {_StopRef, TimerRef}} = State) ->
    cancel_timer(TimerRef),
    State#state{stop_timer = undefined}.

sync_listening(#state{listening = Listening, listening_leases = Leases} = State0) ->
    Enabled = map_size(Leases) > 0,
    case Enabled =:= Listening of
        true ->
            {ok, State0};
        false ->
            case set_listening(Enabled, State0) of
                {ok, State} -> {ok, State#state{listening = Enabled}};
                {error, _} = Error -> Error
            end
    end.

-spec set_listening(boolean(), state()) -> {ok, state()} | {error, term()}.
set_listening(Enabled, #state{socket = {gen_sctp, Socket}} = State) ->
    case esock_gen_sctp:listen(Socket, Enabled) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end;
set_listening(Enabled, #state{socket = {socket, Socket}} = State) ->
    case socket:listen(Socket, Enabled) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end;
%% Once a TCP socket listens, it keeps its listening sockets and its port.
%% tcp_accepted/2 resets the connections that arrive while no lease listens.
set_listening(true, #state{socket = {gen_tcp, Listener}} = State) ->
    Options = maps:get(socket_options, State#state.config),
    LocalAddrs = State#state.local_addrs,
    case esock_gen_tcp:listen(Listener, LocalAddrs, State#state.local_port, Options) of
        {ok, Listening, LocalPort} ->
            {ok, State#state{socket = {gen_tcp, Listening}, local_port = LocalPort}};
        {error, _} = Error ->
            Error
    end;
set_listening(false, #state{socket = {gen_tcp, _Listener}} = State) ->
    {ok, State}.

-spec rearm
    (gen_sctp_state()) -> gen_sctp_state();
    (socket_state()) -> socket_state();
    (gen_tcp_state()) -> gen_tcp_state().
rearm(#state{socket = {gen_sctp, Socket}} = State) ->
    case inet:setopts(Socket, [{active, once}]) of
        ok -> State;
        {error, closed} -> exit({shutdown, {socket_closed, closed}});
        {error, Reason} -> exit({setopts, Reason})
    end;
rearm(#state{socket = {socket, Socket}} = State) ->
    ok = esock_socket_api:arm_listener(Socket),
    State;
rearm(#state{socket = {gen_tcp, _Listener}} = State) ->
    State.

maybe_demonitor(undefined) ->
    ok;
maybe_demonitor(Monitor) ->
    erlang:demonitor(Monitor, [flush]),
    ok.

-spec start_pending_timer(pos_integer() | infinity, reference(), pending_phase()) ->
    reference() | undefined.
start_pending_timer(infinity, _PendingRef, _Phase) ->
    undefined;
start_pending_timer(Timeout, PendingRef, Phase) ->
    erlang:send_after(Timeout, self(), {pending_timeout, PendingRef, Phase}).

-doc """
Evict an association whose wait has run out, if that wait still applies.

A backlog timer that fires at the same moment a registration collects the
association is already in the mailbox when the handoff timer replaces it.
Both name the same pending entry, so cancelling cannot tell them apart and
the phase has to: once an association has been dispatched, only the
handoff timer may evict it.
""".
-spec pending_timed_out(reference(), pending_phase(), #state{}) -> #state{}.
pending_timed_out(PendingRef, unmatched, State) ->
    case maps:get(PendingRef, State#state.pending, undefined) of
        #pending{peer_ref = undefined} -> drop_pending(PendingRef, State);
        _Dispatched -> State
    end;
pending_timed_out(PendingRef, dispatched, State) ->
    drop_pending(PendingRef, State).

-doc """
How long an acceptor may take to call `accept/3`.

The acceptor has already been told about the association, and accepting
it is a local call, so unlike the wait for a registration this is never
unbounded. A peeled socket would otherwise be held for the lifetime of
the listener.
""".
-spec handoff_timeout(config()) -> pos_integer().
handoff_timeout(Config) ->
    case maps:get(pending_timeout, Config) of
        infinity -> ?DEFAULT_PENDING_TIMEOUT;
        Timeout -> Timeout
    end.

cancel_timer(undefined) ->
    ok;
cancel_timer(Timer) ->
    erlang:cancel_timer(Timer),
    ok.

-spec cancel_connect_record(backend_socket(), #connect{}) -> #connect{}.
cancel_connect_record(_Socket, #connect{canceled = true} = Connect) ->
    Connect;
cancel_connect_record(
    {gen_sctp, Socket}, #connect{monitor = Monitor, assoc_id = AssocId} = Connect
) ->
    maybe_demonitor(Monitor),
    _ = abort({gen_sctp, Socket}, AssocId),
    Connect#connect{monitor = undefined, canceled = true};
cancel_connect_record(
    {socket, Socket},
    #connect{monitor = Monitor, assoc_id = AssocId} = Connect
) ->
    maybe_demonitor(Monitor),
    %% Canceling a pending socket:connect/3 leaves the kernel destination
    %% uncertain. Keep the operation alive and consume its completion before
    %% another connect is started on this one-to-many socket.
    _ = esock_socket_api:abort(Socket, AssocId),
    Connect#connect{monitor = undefined, canceled = true};
cancel_connect_record(
    {gen_tcp, _Listener}, #connect{monitor = Monitor, connector = Connector} = Connect
) ->
    maybe_demonitor(Monitor),
    %% The connection goes down with its connector, and the connector's
    %% exit removes the record.
    exit(Connector, kill),
    Connect#connect{monitor = undefined, canceled = true}.

-spec connect_init
    (
        gen_sctp_state(),
        inet:ip_address(),
        inet:port_number(),
        [esock:socket_option()]
    ) -> {ok, gen_sctp:assoc_id()} | {error, term()};
    (socket_state(), inet:ip_address(), inet:port_number(), [esock:socket_option()]) ->
        esock_socket_api:connect_result();
    (gen_tcp_state(), inet:ip_address(), inet:port_number(), [esock:socket_option()]) ->
        {connector, pid()}.
connect_init(#state{socket = {gen_sctp, Socket}}, Address, Port, Options) ->
    case esock_gen_sctp:connectx_init(Socket, [Address], Port, Options) of
        {error, enotsup} ->
            case esock_gen_sctp:connect_init(Socket, Address, Port, Options) of
                ok -> {ok, undefined};
                {error, _} = Error -> Error
            end;
        Result ->
            Result
    end;
connect_init(#state{socket = {socket, Socket}}, Address, Port, Options) ->
    esock_socket_api:connect(Socket, Address, Port, Options);
%% An outgoing TCP connection is made from the lowest local address and the
%% configured port, as an SCTP association is made from the port of its
%% socket. With port 0 the kernel picks a port for each connection.
connect_init(
    #state{socket = {gen_tcp, _Listener}, config = Config} = State, Address, Port, Options
) ->
    {connector,
        esock_gen_tcp:connect(
            hd(State#state.local_addrs),
            maps:get(local_port, Config),
            Address,
            Port,
            maps:get(socket_options, Config) ++ Options
        )}.

-spec peeloff
    (gen_sctp_socket(), gen_sctp:assoc_id()) ->
        {ok, gen_sctp_socket()} | {error, term()};
    (socket_api_socket(), integer()) -> {ok, socket_api_socket()} | {error, term()}.
peeloff({gen_sctp, Socket}, AssocId) ->
    case esock_gen_sctp:peeloff(Socket, AssocId) of
        {ok, AssocSocket} -> {ok, {gen_sctp, AssocSocket}};
        {error, _} = Error -> Error
    end;
peeloff({socket, Socket}, AssocId) ->
    case esock_socket_api:peeloff(Socket, AssocId) of
        {ok, AssocSocket} -> {ok, {socket, AssocSocket}};
        {error, _} = Error -> Error
    end.

-spec prepare_peeled(backend_socket()) -> result().
prepare_peeled({gen_sctp, Socket}) ->
    inet:setopts(Socket, [{active, false}]);
prepare_peeled({socket, _Socket}) ->
    ok.

-spec controlling_process(backend_socket(), pid()) -> result().
controlling_process({gen_sctp, Socket}, Owner) ->
    esock_gen_sctp:controlling_process(Socket, Owner);
controlling_process({socket, Socket}, Owner) ->
    esock_socket_api:controlling_process(Socket, Owner).

-spec abort
    (gen_sctp_socket(), gen_sctp:assoc_id()) -> result();
    (socket_api_socket(), integer() | undefined) -> result().
abort({gen_sctp, _Socket}, undefined) ->
    ok;
abort({gen_sctp, Socket}, AssocId) ->
    esock_gen_sctp:abort(Socket, #sctp_assoc_change{assoc_id = AssocId});
abort({socket, Socket}, AssocId) ->
    esock_socket_api:abort(Socket, AssocId).

-spec close_socket(backend_socket()) -> result().
close_socket({gen_sctp, Socket}) ->
    esock_gen_sctp:close(Socket);
close_socket({socket, Socket}) ->
    esock_socket_api:close(Socket);
close_socket({gen_tcp, Socket}) ->
    esock_gen_tcp:close(Socket).

-ifdef(TEST).
-spec test_route([inet:ip_address()] | any, inet:port_number() | any) -> #route{}.
test_route(RemoteAddrs, RemotePort) ->
    #route{
        ref = make_ref(),
        lease = make_ref(),
        acceptor = self(),
        monitor = make_ref(),
        remote_addrs = RemoteAddrs,
        remote_port = RemotePort
    }.

-spec test_route_ref(#route{}) -> reference().
test_route_ref(#route{ref = Ref}) ->
    Ref.

-spec test_route_selection(#route{}) ->
    {[inet:ip_address()] | any, inet:port_number() | any}.
test_route_selection(#route{remote_addrs = RemoteAddrs, remote_port = RemotePort}) ->
    {RemoteAddrs, RemotePort}.

%% The number of associations in a running socket's unmatched backlog.
%% Admission to the backlog is silent, so this is how a test knows that an
%% association has reached it. The count the cap is checked against must
%% agree with the backlog it counts.
-spec test_unmatched(pid()) -> non_neg_integer().
test_unmatched(Pid) ->
    #state{pending_order = PendingOrder, unmatched_count = Unmatched} = sys:get_state(Pid),
    ?assertEqual(queue:len(PendingOrder), Unmatched),
    Unmatched.

counter_wrap_is_not_an_async_connect_message_test() ->
    with_test_socket(fun(Socket) ->
        Message = {'$socket', Socket, counter_wrap, recv_oct},
        State = (test_state(Socket))#state{connects = [test_connect()]},
        ?assertEqual(State, handle_socket_message(Message, State))
    end).

pending_assignment_is_fifo_test() ->
    with_test_socket(fun pending_assignment_is_fifo/1).

pending_assignment_is_fifo(Socket) ->
    FirstRef = make_ref(),
    SecondRef = make_ref(),
    RouteRef = make_ref(),
    Lease = make_ref(),
    Info = #{
        local_addrs => [{127, 0, 0, 1}],
        local_port => 0,
        remote_addrs => [{127, 0, 0, 1}],
        inbound_streams => 0,
        outbound_streams => 0
    },
    Info1 = Info#{remote_port => 1111},
    Info2 = Info#{remote_port => 2222},
    Pending = #{
        FirstRef => #pending{ref = FirstRef, socket = {socket, Socket}, assoc_id = 0, info = Info1},
        SecondRef => #pending{
            ref = SecondRef, socket = {socket, Socket}, assoc_id = 0, info = Info2
        }
    },
    Route = #route{
        ref = RouteRef,
        lease = Lease,
        acceptor = self(),
        monitor = make_ref(),
        remote_addrs = any,
        remote_port = any
    },
    State = assign_pending(Route, (test_state(Socket))#state{
        pending = Pending,
        pending_order = queue:from_list([FirstRef, SecondRef]),
        unmatched_count = 2
    }),
    ?assertMatch(
        #pending{peer_ref = RouteRef},
        maps:get(FirstRef, State#state.pending)
    ),
    ?assertEqual([SecondRef], queue:to_list(State#state.pending_order)),
    ?assertEqual(1, State#state.unmatched_count),
    receive
        {esock, RouteRef, {association, _SocketRef, FirstRef, Info1}} -> ok
    after 1000 ->
        error(pending_not_dispatched)
    end.

%% The backlog timer and the handoff timer name the same pending entry.
%% A backlog timer that fires just as a registration collects the
%% association is already in the mailbox when dispatch cancels it, so the
%% listener has to decide on the phase rather than on the reference.
stale_backlog_timeout_does_not_evict_a_dispatched_association_test() ->
    with_test_socket(fun stale_backlog_timeout_does_not_evict_a_dispatched_association/1).

stale_backlog_timeout_does_not_evict_a_dispatched_association(Socket) ->
    with_test_association(Socket, fun(PendingRef, State) ->
        Dispatched = maps:get(PendingRef, State#state.pending),
        Claimed = State#state{
            pending = #{
                PendingRef => Dispatched#pending{
                    peer_ref = make_ref(),
                    acceptor = self(),
                    lease = make_ref()
                }
            },
            pending_order = queue:new(),
            unmatched_count = 0
        },
        ?assertEqual(Claimed, pending_timed_out(PendingRef, unmatched, Claimed)),
        Evicted = pending_timed_out(PendingRef, dispatched, Claimed),
        ?assertEqual(#{}, Evicted#state.pending),
        ?assertEqual(0, Evicted#state.unmatched_count)
    end).

%% An association nobody has claimed is still evicted when its backlog
%% wait runs out, which is the case the phase must not disable.
backlog_timeout_evicts_an_unmatched_association_test() ->
    with_test_socket(fun backlog_timeout_evicts_an_unmatched_association/1).

backlog_timeout_evicts_an_unmatched_association(Socket) ->
    with_test_association(Socket, fun(PendingRef, State) ->
        Evicted = pending_timed_out(PendingRef, unmatched, State),
        ?assertEqual(#{}, Evicted#state.pending),
        ?assertEqual([], queue:to_list(Evicted#state.pending_order)),
        ?assertEqual(0, Evicted#state.unmatched_count)
    end).

conflicting_connect_ignores_canceled_test() ->
    RemoteAddrs = [{127, 0, 0, 1}],
    RemotePort = 3868,
    Canceled = (test_connect())#connect{
        remote_addrs = RemoteAddrs,
        remote_port = RemotePort,
        canceled = true
    },
    ?assertEqual(false, conflicting_connect(RemoteAddrs, RemotePort, [Canceled])).

%% Use real sockets and complete records so fixtures obey production types.
with_test_socket(Fun) ->
    {ok, Socket} = socket:open(inet, dgram, udp),
    try
        Fun(Socket)
    after
        ok = socket:close(Socket)
    end.

test_state(Socket) ->
    {ok, _Key, Config} = normalize_config(#{}),
    #state{
        socket = {socket, Socket},
        config = Config#{backend => socket},
        local_addrs = maps:get(local_addrs, Config),
        local_port = 0,
        pending_order = queue:new()
    }.

%% A state holding one unmatched association, on a socket of its own so
%% that evicting it closes the association rather than the listener.
with_test_association(Socket, Fun) ->
    {ok, AssocSocket} = socket:open(inet, dgram, udp),
    PendingRef = make_ref(),
    Pending = #pending{
        ref = PendingRef,
        socket = {socket, AssocSocket},
        assoc_id = 0,
        info = #{
            local_addrs => [{127, 0, 0, 1}],
            local_port => 0,
            remote_addrs => [{127, 0, 0, 1}],
            remote_port => 3868,
            inbound_streams => 0,
            outbound_streams => 0
        }
    },
    State = (test_state(Socket))#state{
        pending = #{PendingRef => Pending},
        pending_order = queue:from_list([PendingRef]),
        unmatched_count = 1
    },
    try
        Fun(PendingRef, State)
    after
        _ = socket:close(AssocSocket)
    end.

test_connect() ->
    #connect{
        ref = make_ref(),
        lease = make_ref(),
        owner = self(),
        remote_addrs = [{127, 0, 0, 1}],
        remaining = [{127, 0, 0, 1}],
        current = {127, 0, 0, 1},
        remote_port = 3868
    }.
-endif.
