-module(esock_tcp_endpoint).

-moduledoc false.

%% An emulated SCTP endpoint: the TCP listening sockets bound to one local
%% address set and port, the emulated SCTP sockets that share them, and their
%% associations.
%%
%% Each association is a TCP connection from or to the port of the endpoint,
%% which carries length prefixed frames. A two-way INIT/INIT ACK handshake
%% sets up the association and negotiates the number of streams, and DATA
%% frames carry the stream and payload protocol identifier of each message.
%% TCP makes the delivery reliable and ordered. Shutdown and abort follow
%% SCTP, and so do the events and errors that gen_sctp users see, including
%% those of Linux that differ from the RFC.
%%
%% The listening sockets accept connections for as long as the endpoint
%% exists, which keeps its port bound. When no socket of the endpoint
%% listens, an INIT is answered by closing the connection, which the peer
%% reports as cant_assoc, as it reports the ABORT of kernel SCTP.
%%
%% The accepting end of a connection closes it first, and the connecting end
%% closes when it sees that close. TIME_WAIT is then left at the accepting
%% end, so that the connecting end can connect from the same port to the same
%% peer again at once, as SCTP associations can. Resets are kept for the
%% connections that time out: macOS does not always report a reset of a
%% connection between ports that an earlier connection used just before. For
%% the same reason, a connect to a peer whose earlier association is still
%% shutting down waits for that association to end.
%%
%% One slow peer never blocks the endpoint. A frame that a connection has no
%% room for waits until it drains, and a socket stops reading from the
%% connections of its associations while it holds as much unread data as its
%% receive buffer takes. TCP then holds the peer back, as the receive window
%% of SCTP does.

-behaviour(gen_server).

-include_lib("kernel/include/inet_sctp.hrl").

-export([start/3, start_link/1, add_socket/4, in_use/1, stop_if_idle/1, kill/1, call/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

%% Linux reports SCTP cause codes without converting them from network byte
%% order, so a user initiated abort (cause 12) shows up as 3072, and an
%% invalid stream identifier (cause 1) as 256.
-define(USER_ABORT, 3072).
-define(INVALID_STREAM, 256).

-define(MAGIC, "esock-sctp").
-define(VERSION, 1).

-define(INIT, 1).
-define(INIT_ACK, 2).
-define(DATA, 3).
-define(SHUTDOWN, 4).
-define(SHUTDOWN_ACK, 5).
-define(ABORT, 6).

-define(UNORDERED, 1).

-define(HANDSHAKE_TIMEOUT, 10000).
-define(SHUTDOWN_TIMEOUT, 5000).
-define(CLOSE_TIMEOUT, 5000).
%% The frames read from a connection before it is checked for room again.
-define(ACTIVE_N, 32).
%% The driver queue of a connection, which holds what the kernel had no room
%% for. A connection whose queue is below the low watermark is not busy.
-define(LOW_WATERMARK, 65536).
-define(HIGH_WATERMARK, 131072).
%% How often the connections with frames waiting for room are tried again.
-define(RETRY_INTERVAL, 10).
%% The smallest receive buffer, for sockets whose recbuf is set lower.
-define(MIN_RECBUF, 65536).
-define(FIRST_ASSOC_ID, 1000).
-define(FRAGMENTATION_POINT, 65484).

-define(SOCKET_MODULE, esock_tcp).

-type assoc_state() ::
    waiting
    | connecting
    | init_sent
    | established
    | shutdown_sent
    | shutdown_ack_sent
    | closing.

-type peer() :: {inet:ip_address(), inet:port_number()}.

-record(sock, {
    pid :: pid(),
    handle :: tuple(),
    owner :: pid(),
    type = seqpacket :: seqpacket | stream,
    listening = false :: boolean(),
    opts :: #{atom() => term()},
    aopts = #{} :: #{{atom(), pos_integer()} => term()},
    queue = queue:new() :: queue:queue(),
    %% The bytes of data in the queue, which count against the receive buffer.
    queued = 0 :: non_neg_integer(),
    %% Whether connections of its associations stopped reading for lack of room.
    paused = false :: boolean(),
    waiters = queue:new() :: queue:queue(),
    recv_oct = 0 :: non_neg_integer(),
    recv_cnt = 0 :: non_neg_integer(),
    recv_max = 0 :: non_neg_integer(),
    send_oct = 0 :: non_neg_integer(),
    send_cnt = 0 :: non_neg_integer(),
    send_max = 0 :: non_neg_integer()
}).

-record(assoc, {
    id :: pos_integer(),
    %% The id in a failed setup event; 0 unless the setup used connectx.
    report_id = 0 :: non_neg_integer(),
    sock :: pid() | undefined,
    state :: assoc_state(),
    %% Whether this end made the connection or accepted it.
    side :: connect | accept,
    conn :: undefined | inet:socket(),
    connector :: undefined | pid() | {taking, pid()},
    peer_ip :: inet:ip_address(),
    peer_port :: inet:port_number(),
    peer_addrs = [] :: [inet:ip_address()],
    my_os = 0 :: non_neg_integer(),
    my_mis = 0 :: non_neg_integer(),
    os = 0 :: non_neg_integer(),
    is = 0 :: non_neg_integer(),
    waiter :: undefined | gen_server:from(),
    waiter_timer :: undefined | reference(),
    %% The handshake, shutdown or close in progress.
    timer :: undefined | reference(),
    pending = [] :: [{non_neg_integer(), non_neg_integer(), boolean(), binary()}],
    %% The frames that the connection had no room for yet, each with the
    %% caller that waits for it, if any.
    out = queue:new() :: queue:queue({undefined | gen_server:from(), iodata()}),
    %% Whether the connection stopped reading for lack of room.
    paused = false :: boolean(),
    ssn = #{} :: #{non_neg_integer() => non_neg_integer()},
    tsn = 0 :: non_neg_integer()
}).

-record(state, {
    family :: inet | inet6,
    port :: inet:port_number(),
    addrs :: [inet:ip_address()],
    listeners :: [inet:socket()],
    sockets = #{} :: #{pid() => #sock{}},
    assocs = #{} :: #{pos_integer() => #assoc{}},
    peers = #{} :: #{peer() => pos_integer()},
    %% Connects that wait for an earlier association with the peer to end.
    waiting = #{} :: #{peer() => pos_integer()},
    conns = #{} :: #{inet:socket() => pos_integer()},
    %% Accepted connections that have not sent their INIT yet.
    handshakes = #{} :: #{inet:socket() => {reference(), inet:ip_address(), inet:port_number()}},
    %% The timer for frames that wait for room.
    retry :: undefined | reference(),
    idle = false :: boolean()
}).

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% API, used by the registry and by esock_tcp

-spec start(inet | inet6, [inet:ip_address()], inet:port_number()) ->
    {ok, pid(), inet:port_number()} | {error, term()}.
start(Family, Addrs, Port) ->
    case esock_tcp_endpoint_sup:start_endpoint(Family, Addrs, Port) of
        {ok, Pid} -> {ok, Pid, call(Pid, port)};
        {error, _} = Error -> Error
    end.

-spec start_link({inet | inet6, [inet:ip_address()], inet:port_number()}) ->
    {ok, pid()} | {error, term()}.
start_link(Args) ->
    gen_server:start_link(?MODULE, Args, []).

-spec add_socket(pid(), pid(), seqpacket | stream, map()) -> {ok, tuple()} | {error, term()}.
add_socket(Endpoint, Owner, Type, Opts) ->
    call(Endpoint, {add_socket, Owner, Type, Opts}).

%% Whether the endpoint has open sockets.
-spec in_use(pid()) -> boolean().
in_use(Endpoint) ->
    try
        call(Endpoint, in_use)
    catch
        exit:_ -> false
    end.

-spec stop_if_idle(pid()) -> stopped | busy.
stop_if_idle(Endpoint) ->
    try
        call(Endpoint, stop_if_idle)
    catch
        exit:_ -> stopped
    end.

%% Resets all connections and stops, so that the addresses can be bound by
%% a new endpoint.
-spec kill(pid()) -> ok.
kill(Endpoint) ->
    try
        call(Endpoint, kill)
    catch
        exit:_ -> ok
    end.

-spec call(pid(), term()) -> term().
call(Endpoint, Request) ->
    gen_server:call(Endpoint, Request, infinity).

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% gen_server callbacks

init({Family, Addrs, Port}) ->
    process_flag(trap_exit, true),
    case listen(Family, Addrs, Port) of
        {ok, Listeners, ActualPort} ->
            Endpoint = self(),
            _ = [proc_lib:spawn_link(fun() -> accept_loop(Endpoint, L) end) || L <- Listeners],
            {ok, #state{family = Family, port = ActualPort, addrs = Addrs, listeners = Listeners}};
        {error, Reason} ->
            {error, Reason}
    end.

handle_call(port, _From, S) ->
    {reply, S#state.port, S};
handle_call({add_socket, Owner, Type, Opts}, _From, S0) ->
    S = drain_exits(S0),
    Live = maps:values(S#state.sockets),
    Reuse = maps:get(reuseaddr, Opts, false) =:= true,
    case Live =:= [] orelse (Reuse andalso lists:all(fun(K) -> opt(reuseaddr, K) end, Live)) of
        true ->
            AllOpts = maps:fold(fun merge_opt/3, esock_tcp_opts:defaults(), Opts),
            {Sock, S1} = new_socket(Owner, Type, AllOpts, S),
            {reply, {ok, Sock#sock.handle}, S1};
        false ->
            {reply, {error, eaddrinuse}, S}
    end;
handle_call(in_use, _From, S0) ->
    S = drain_exits(S0),
    {reply, map_size(S#state.sockets) > 0, S};
handle_call(stop_if_idle, _From, S) ->
    case map_size(S#state.sockets) =:= 0 andalso map_size(S#state.assocs) =:= 0 of
        true -> {stop, normal, stopped, S};
        false -> {reply, busy, S#state{idle = false}}
    end;
handle_call(kill, _From, S) ->
    S1 = maps:fold(fun(_Id, A, Acc) -> reset_assoc(A, Acc) end, S, S#state.assocs),
    {stop, normal, ok, S1};
handle_call({close, Pid}, _From, S) ->
    {reply, ok, close_socket(Pid, S)};
handle_call(Request, From, S) ->
    Pid = element(2, Request),
    case maps:find(Pid, S#state.sockets) of
        {ok, Sock} -> socket_call(Request, Sock, From, S);
        error -> {reply, closed_reply(Request), S}
    end.

handle_cast(_Msg, S) ->
    {noreply, S}.

handle_info({tcp, Conn, Frame}, S) ->
    {noreply, handle_frame(Conn, Frame, S)};
handle_info({tcp_passive, Conn}, S) ->
    {noreply, rearm(Conn, S)};
handle_info({tcp_closed, Conn}, S) ->
    {noreply, conn_closed(Conn, S)};
handle_info({tcp_error, Conn, _Reason}, S) ->
    {noreply, conn_closed(Conn, S)};
handle_info({accepted, Conn}, S) ->
    {noreply, accepted(Conn, S)};
handle_info({connected, Id, Connector}, S) ->
    {noreply, connected(Id, Connector, S)};
handle_info({taken, Id, Conn}, S) ->
    {noreply, taken(Id, Conn, S)};
handle_info({connect_failed, Id}, S) ->
    {noreply,
        with_assoc(Id, S, fun
            (#assoc{state = connecting} = A) -> setup_failed(A#assoc{connector = undefined}, 0, S);
            (_) -> S
        end)};
handle_info({timeout, TRef, Timer}, S) ->
    {noreply, handle_timer(TRef, Timer, S)};
handle_info({'DOWN', MRef, process, _, _}, S) ->
    {noreply, drop_waiter(MRef, S)};
handle_info({'EXIT', Pid, _Reason}, S) ->
    %% The port process of a socket, which terminates with the owner.
    {noreply, close_socket(Pid, S)};
handle_info(_Info, S) ->
    {noreply, S}.

terminate(_Reason, S) ->
    _ = [reset_conn(Conn) || #assoc{side = connect, conn = Conn} <- maps:values(S#state.assocs)],
    _ = [gen_tcp:close(Conn) || Conn <- maps:keys(S#state.conns)],
    _ = [gen_tcp:close(Conn) || Conn <- maps:keys(S#state.handshakes)],
    _ = [gen_tcp:close(L) || L <- S#state.listeners],
    ok.

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% socket requests

socket_call({listen, _Pid, IsServer}, Sock0, _From, S0) ->
    S = drain_exits(S0),
    case maps:find(Sock0#sock.pid, S#state.sockets) of
        error ->
            {reply, {error, closed}, S};
        {ok, #sock{type = stream}} ->
            {reply, {error, einval}, S};
        {ok, Sock} ->
            Listen = IsServer =:= true orelse (is_integer(IsServer) andalso IsServer > 0),
            Others = [K || K <- maps:values(S#state.sockets), K#sock.pid =/= Sock#sock.pid],
            case Listen andalso lists:any(fun(K) -> K#sock.listening end, Others) of
                true -> {reply, {error, eaddrinuse}, S};
                false -> {reply, ok, put_sock(Sock#sock{listening = Listen}, S)}
            end
    end;
socket_call({family, _Pid}, _Sock, _From, S) ->
    {reply, {ok, S#state.family}, S};
socket_call({connect, _Pid, IP, Port, Opts, Mode, Timeout}, Sock0, From, S) ->
    case apply_opts(Opts, Sock0, S) of
        {ok, Sock1, Passive} ->
            Sock = activate(Sock1, Passive),
            connect(Sock, IP, Port, Mode, Timeout, From, put_sock(Sock, S));
        {error, _} = Error ->
            {reply, Error, S}
    end;
socket_call({send, _Pid, SndRcvInfo, Bin}, Sock, From, S) ->
    send(Sock, SndRcvInfo, Bin, From, S);
socket_call({send, _Pid, AssocId, Stream, Bin}, Sock, From, S) ->
    %% gen_sctp:send/4 takes the other send parameters from the defaults.
    Defaults = assoc_opt(sctp_default_send_param, AssocId, Sock),
    SndRcvInfo = Defaults#sctp_sndrcvinfo{assoc_id = AssocId, stream = Stream},
    send(Sock, SndRcvInfo, Bin, From, S);
socket_call({recv, _Pid, Timeout}, Sock, From, S) ->
    recv(Sock, Timeout, From, S);
socket_call({peeloff, _Pid, AssocId}, Sock, {Caller, _}, S) ->
    peeloff(Sock, AssocId, Caller, S);
socket_call({cp_prepare, _Pid, NewOwner}, Sock, {Caller, _}, S) ->
    if
        Caller =/= Sock#sock.owner ->
            {reply, {error, not_owner}, S};
        NewOwner =:= Sock#sock.owner ->
            {reply, noop, S};
        true ->
            Active = opt(active, Sock),
            {reply, {ok, Active}, put_sock(set_opt(active, false, Sock), S)}
    end;
socket_call({cp_commit, Pid, NewOwner, Active}, Sock, {Caller, _}, S) ->
    case Caller =:= Sock#sock.owner of
        true ->
            ok = esock_tcp_port:set_owner(Pid, NewOwner),
            Sock1 = flush_queue(set_opt(active, Active, Sock#sock{owner = NewOwner})),
            {reply, ok, put_sock(Sock1, S)};
        false ->
            {reply, {error, not_owner}, S}
    end;
socket_call({setopts, _Pid, Opts}, Sock0, _From, S) ->
    case apply_opts(Opts, Sock0, S) of
        {ok, Sock, Passive} -> {reply, ok, put_sock(activate(Sock, Passive), S)};
        {error, _} = Error -> {reply, Error, S}
    end;
socket_call({getopts, _Pid, Opts}, Sock, _From, S) ->
    {reply, get_opts(Opts, Sock, S), S};
socket_call({getstat, _Pid, What}, Sock, _From, S) ->
    {reply, get_stats(What, Sock), S};
socket_call({sockname, _Pid}, _Sock, _From, S) ->
    [Addr | _] = S#state.addrs,
    {reply, {ok, {Addr, S#state.port}}, S};
socket_call({socknames, _Pid, AssocId}, Sock, _From, S) ->
    Names = {ok, [{Addr, S#state.port} || Addr <- local_addrs(S)]},
    case AssocId of
        0 ->
            {reply, Names, S};
        _ ->
            case sock_assoc(Sock, AssocId, S) of
                {ok, _} -> {reply, Names, S};
                error -> {reply, {error, einval}, S}
            end
    end;
socket_call({peername, _Pid}, Sock, _From, S) ->
    case sock_assoc(Sock, 0, S) of
        {ok, A} -> {reply, {ok, {A#assoc.peer_ip, A#assoc.peer_port}}, S};
        error -> {reply, {error, enotconn}, S}
    end;
socket_call({peernames, _Pid, AssocId}, Sock, _From, S) ->
    case sock_assoc(Sock, AssocId, S) of
        {ok, A} -> {reply, {ok, [{Addr, A#assoc.peer_port} || Addr <- A#assoc.peer_addrs]}, S};
        error -> {reply, {error, einval}, S}
    end.

%% The replies for a socket that is closed.
closed_reply({setopts, _, _}) -> {error, einval};
closed_reply({getopts, _, _}) -> {error, einval};
closed_reply({getstat, _, _}) -> {error, einval};
closed_reply({sockname, _}) -> {error, einval};
closed_reply({socknames, _, _}) -> {error, einval};
closed_reply({peername, _}) -> {error, einval};
closed_reply({peernames, _, _}) -> {error, einval};
closed_reply(_) -> {error, closed}.

%% An Active-N count in the options takes effect as setopts applies it.
new_socket(Owner, Type, Opts, S) ->
    Pid = esock_tcp_port:start_link(Owner),
    Handle = {'$inet', ?SOCKET_MODULE, {self(), Pid}},
    Sock0 = #sock{
        pid = Pid,
        handle = Handle,
        owner = Owner,
        type = Type,
        opts = Opts#{active => false}
    },
    {Sock1, Passive} = set_active(maps:get(active, Opts), Sock0),
    Sock = activate(Sock1, Passive),
    {Sock, put_sock(Sock, S#state{idle = false})}.

put_sock(#sock{pid = Pid} = Sock, S) ->
    resume(Sock, S#state{sockets = maps:put(Pid, Sock, S#state.sockets)}).

%% Closes the sockets whose owners have terminated, before a request that
%% depends on which sockets are open.
drain_exits(S) ->
    receive
        {'EXIT', Pid, _} when is_map_key(Pid, S#state.sockets) ->
            drain_exits(close_socket(Pid, S))
    after 0 ->
        S
    end.

close_socket(Pid, S0) ->
    case maps:take(Pid, S0#state.sockets) of
        error ->
            S0;
        {Sock, Sockets} ->
            _ = [reply_waiter(W, {error, closed}) || W <- queue:to_list(Sock#sock.waiters)],
            S1 = S0#state{sockets = Sockets},
            Abortive = opt(linger, Sock) =:= {true, 0},
            S2 = maps:fold(
                fun
                    (Id, #assoc{sock = P}, Acc) when P =:= Pid ->
                        with_assoc(Id, Acc, fun(A) -> close_assoc(A, Abortive, Acc) end);
                    (_Id, _A, Acc) ->
                        Acc
                end,
                S1,
                S1#state.assocs
            ),
            ok = esock_tcp_port:close(Pid),
            maybe_idle(S2)
    end.

close_assoc(#assoc{state = State} = A, _Abortive, S) when
    State =:= waiting; State =:= connecting; State =:= init_sent
->
    reply_setup(A, {error, closed}),
    reset_assoc(A, S);
close_assoc(#assoc{state = established} = A, true, S) ->
    send_abort(A, S);
close_assoc(A, true, S) ->
    reset_assoc(A, S);
close_assoc(A0, false, S0) ->
    {A, S} = orphan(A0, S0),
    start_shutdown(A, S).

maybe_idle(#state{sockets = Sockets, assocs = Assocs, idle = false} = S) when
    map_size(Sockets) =:= 0, map_size(Assocs) =:= 0
->
    gen_server:cast(esock_tcp_registry, {idle, self()}),
    S#state{idle = true};
maybe_idle(S) ->
    S.

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% options

opt(Name, #sock{opts = Opts}) ->
    maps:get(Name, Opts).

set_opt(Name, Value, #sock{opts = Opts} = Sock) ->
    Sock#sock{opts = maps:put(Name, Value, Opts)}.

merge_opt(Name, Value, Opts) ->
    Merged =
        case maps:find(Name, Opts) of
            {ok, Old} -> esock_tcp_opts:merge(Old, Value);
            error -> Value
        end,
    maps:put(Name, normalize(Name, Merged), Opts).

normalize(Name, Value) ->
    case esock_tcp_opts:is_assoc_option(Name) andalso is_tuple(Value) of
        true -> esock_tcp_opts:with_assoc_id(Value, 0);
        false -> Value
    end.

%% The value of an association option for one association.
assoc_opt(Name, AssocId, #sock{aopts = AOpts} = Sock) ->
    case maps:find({Name, AssocId}, AOpts) of
        {ok, Value} -> Value;
        error -> esock_tcp_opts:with_assoc_id(opt(Name, Sock), AssocId)
    end.

%% Applies all options or none. Nothing is delivered before all of them
%% apply: the caller activates the socket afterwards, and Passive tells
%% whether an Active-N count ran out.
apply_opts(Opts, Sock, S) when is_list(Opts) ->
    try lists:foldl(fun(Opt, Acc) -> apply_opt(Opt, Acc, S) end, {Sock, false}, Opts) of
        {Sock1, Passive} -> {ok, Sock1, Passive}
    catch
        throw:einval -> {error, einval}
    end;
apply_opts(_Opts, _Sock, _S) ->
    {error, einval}.

apply_opt({active, Active}, {Sock, _Passive}, _S) ->
    set_active(Active, Sock);
apply_opt(binary, {Sock, Passive}, _S) ->
    {set_opt(mode, binary, Sock), Passive};
apply_opt(list, {Sock, Passive}, _S) ->
    {set_opt(mode, list, Sock), Passive};
apply_opt({Name, Value}, {Sock, Passive}, S) when is_atom(Name) ->
    case esock_tcp_opts:valid(Name, Value) of
        true -> {apply_option(Name, Value, Sock, S), Passive};
        false -> throw(einval)
    end;
apply_opt(_Opt, _Acc, _S) ->
    throw(einval).

apply_option(Name, Value, Sock, S) when is_tuple(Value) ->
    case esock_tcp_opts:is_assoc_option(Name) andalso esock_tcp_opts:assoc_id(Value) of
        Id when is_integer(Id), Id > 0 ->
            case sock_assoc(Sock, Id, S) of
                {ok, A} ->
                    Key = {Name, A#assoc.id},
                    Merged = esock_tcp_opts:merge(assoc_opt(Name, A#assoc.id, Sock), Value),
                    Value1 = esock_tcp_opts:with_assoc_id(Merged, A#assoc.id),
                    Sock#sock{aopts = maps:put(Key, Value1, Sock#sock.aopts)};
                error ->
                    throw(einval)
            end;
        _ ->
            Sock#sock{opts = merge_opt(Name, Value, Sock#sock.opts)}
    end;
apply_option(Name, Value, Sock, _S) ->
    Sock#sock{opts = maps:put(Name, Value, Sock#sock.opts)}.

set_active(Active, Sock) when Active =:= true; Active =:= false; Active =:= once ->
    {set_opt(active, Active, Sock), false};
set_active(N, Sock) when is_integer(N), N >= -32768, N =< 32767 ->
    Current =
        case opt(active, Sock) of
            C when is_integer(C) -> C;
            _ -> 0
        end,
    case Current + N of
        New when New > 32767 -> throw(einval);
        New when New =< 0 -> {set_opt(active, false, Sock), true};
        New -> {set_opt(active, New, Sock), false}
    end;
set_active(_, _Sock) ->
    throw(einval).

%% Tells the owner that an Active-N count ran out, and delivers what an
%% active socket takes.
activate(Sock, true) ->
    Sock#sock.owner ! {sctp_passive, Sock#sock.handle},
    flush_queue(Sock);
activate(Sock, false) ->
    flush_queue(Sock).

get_opts(Opts, Sock, S) when is_list(Opts) ->
    try
        {ok, lists:flatmap(fun(Opt) -> get_opt(Opt, Sock, S) end, Opts)}
    catch
        throw:einval -> {error, einval}
    end;
get_opts(_Opts, _Sock, _S) ->
    {error, einval}.

get_opt({sctp_status, Request}, Sock, S) when is_tuple(Request) ->
    case sock_assoc(Sock, esock_tcp_opts:assoc_id(Request), S) of
        {ok, A} -> [{sctp_status, status(A)}];
        error -> []
    end;
get_opt({sctp_get_peer_addr_info, #sctp_paddrinfo{address = Address} = Request}, Sock, S) ->
    case peer_addr_assoc(Sock, esock_tcp_opts:assoc_id(Request), Address, S) of
        {ok, A} -> [{sctp_get_peer_addr_info, paddrinfo(A, Address)}];
        error -> []
    end;
get_opt({Name, Request}, Sock, S) when is_atom(Name), is_tuple(Request) ->
    case {esock_tcp_opts:is_option(Name), esock_tcp_opts:is_assoc_option(Name)} of
        {false, _} ->
            throw(einval);
        {true, false} ->
            [{Name, opt(Name, Sock)}];
        {true, true} ->
            case {esock_tcp_opts:assoc_id(Request), Sock#sock.type} of
                {0, seqpacket} ->
                    [{Name, with_address(opt(Name, Sock), Request)}];
                {Id, _} ->
                    case sock_assoc(Sock, Id, S) of
                        {ok, A} ->
                            Value = assoc_opt(Name, A#assoc.id, Sock),
                            [{Name, with_address(Value, Request)}];
                        error when Id =:= 0 ->
                            [{Name, with_address(opt(Name, Sock), Request)}];
                        error ->
                            []
                    end
            end
    end;
get_opt(Name, Sock, _S) when is_atom(Name) ->
    case maps:find(Name, Sock#sock.opts) of
        {ok, Value} -> [{Name, Value}];
        error -> throw(einval)
    end;
get_opt(_Opt, _Sock, _S) ->
    throw(einval).

%% A sctp_peer_addr_params request names a peer address, echoed in the reply.
with_address(#sctp_paddrparams{} = Value, #sctp_paddrparams{address = Address}) when
    Address =/= undefined
->
    Value#sctp_paddrparams{address = Address};
with_address(Value, _Request) ->
    Value.

status(A) ->
    #sctp_status{
        assoc_id = A#assoc.id,
        state = A#assoc.state,
        rwnd = 106496,
        unackdata = 0,
        penddata = 0,
        instrms = A#assoc.is,
        outstrms = A#assoc.os,
        fragmentation_point = ?FRAGMENTATION_POINT,
        primary = paddrinfo(A, {A#assoc.peer_ip, A#assoc.peer_port})
    }.

paddrinfo(A, Address) ->
    #sctp_paddrinfo{
        assoc_id = A#assoc.id,
        address = Address,
        state = active,
        cwnd = 131064,
        srtt = 0,
        rto = 1000,
        mtu = 65532
    }.

get_stats(What, Sock) when is_list(What) ->
    try
        {ok, [{Stat, stat(Stat, Sock)} || Stat <- What]}
    catch
        error:function_clause -> {error, einval}
    end;
get_stats(_What, _Sock) ->
    {error, einval}.

stat(recv_oct, Sock) -> Sock#sock.recv_oct;
stat(recv_cnt, Sock) -> Sock#sock.recv_cnt;
stat(recv_max, Sock) -> Sock#sock.recv_max;
stat(recv_avg, Sock) -> Sock#sock.recv_oct div max(1, Sock#sock.recv_cnt);
stat(recv_dvi, _Sock) -> 0;
stat(send_oct, Sock) -> Sock#sock.send_oct;
stat(send_cnt, Sock) -> Sock#sock.send_cnt;
stat(send_max, Sock) -> Sock#sock.send_max;
stat(send_avg, Sock) -> Sock#sock.send_oct div max(1, Sock#sock.send_cnt);
stat(send_pend, _Sock) -> 0.

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% association lookup

with_assoc(Id, S, Fun) ->
    case maps:find(Id, S#state.assocs) of
        {ok, A} -> Fun(A);
        error -> S
    end.

put_assoc(#assoc{id = Id} = A, S) ->
    S#state{assocs = maps:put(Id, A, S#state.assocs)}.

%% The association of a socket. One-to-one sockets ignore the id.
sock_assoc(#sock{type = stream, pid = Pid}, _AssocId, S) ->
    case [A || A <- maps:values(S#state.assocs), A#assoc.sock =:= Pid] of
        [A | _] -> {ok, A};
        [] -> error
    end;
sock_assoc(#sock{pid = Pid}, AssocId, S) ->
    case maps:find(AssocId, S#state.assocs) of
        {ok, #assoc{sock = Pid} = A} -> {ok, A};
        _ -> error
    end.

peer_addr_assoc(Sock, 0, {IP, Port}, S) ->
    case maps:find({IP, Port}, S#state.peers) of
        {ok, Id} -> peer_addr_assoc(Sock, Id, {IP, Port}, S);
        error -> sock_assoc(Sock, 0, S)
    end;
peer_addr_assoc(Sock, AssocId, {IP, Port}, S) ->
    case sock_assoc(Sock, AssocId, S) of
        {ok, #assoc{peer_port = Port, peer_addrs = Addrs} = A} ->
            case lists:member(IP, Addrs) of
                true -> {ok, A};
                false -> error
            end;
        _ ->
            error
    end;
peer_addr_assoc(_Sock, _AssocId, _Address, _S) ->
    error.

peer_assoc(Peer, S) ->
    case maps:find(Peer, S#state.peers) of
        {ok, Id} -> maps:get(Id, S#state.assocs, undefined);
        error -> undefined
    end.

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% association setup

connect(#sock{type = stream} = Sock, IP, Port, Mode, Timeout, From, S) ->
    case sock_assoc(Sock, 0, S) of
        {ok, _} -> {reply, {error, eisconn}, S};
        error -> start_connect(Sock, IP, Port, Mode, Timeout, From, S)
    end;
connect(Sock, IP, Port, Mode, Timeout, From, S) ->
    start_connect(Sock, IP, Port, Mode, Timeout, From, S).

%% A connect to a peer whose earlier association of a closed socket is still
%% shutting down waits for that association to end, rather than cut its
%% shutdown short.
start_connect(Sock, IP, Port, Mode, Timeout, From, S) ->
    Peer = {IP, Port},
    case {peer_assoc(Peer, S), maps:is_key(Peer, S#state.waiting)} of
        {undefined, false} ->
            new_connect(Sock, IP, Port, Mode, Timeout, From, connecting, S);
        {#assoc{sock = undefined}, false} ->
            new_connect(Sock, IP, Port, Mode, Timeout, From, waiting, S);
        _ ->
            {reply, {error, eisconn}, S}
    end.

new_connect(Sock, IP, Port, Mode, Timeout, From, State, S0) ->
    Id = new_assoc_id(),
    Init = opt(sctp_initmsg, Sock),
    A0 = (new_assoc(Id, Sock, IP, Port))#assoc{
        state = State,
        side = connect,
        report_id =
            case Mode of
                initx -> Id;
                _ -> 0
            end,
        my_os = Init#sctp_initmsg.num_ostreams,
        my_mis = Init#sctp_initmsg.max_instreams,
        timer = start_timer(?HANDSHAKE_TIMEOUT, {init, Id})
    },
    {A, S} =
        case State of
            connecting ->
                launch(A0, S0);
            waiting ->
                Waiting = maps:put({IP, Port}, Id, S0#state.waiting),
                {A0, put_assoc(A0, S0#state{waiting = Waiting})}
        end,
    case Mode of
        init ->
            {reply, ok, S};
        initx ->
            {reply, {ok, Id}, S};
        wait ->
            Timer = start_timer(Timeout, {connect, Id}),
            {noreply, put_assoc(A#assoc{waiter = From, waiter_timer = Timer}, S)}
    end.

%% Starts making the connection of an association.
launch(A0, S) ->
    Connector = start_connector(A0#assoc.id, A0#assoc.peer_ip, A0#assoc.peer_port, S),
    A = A0#assoc{state = connecting, connector = Connector},
    {A, register_assoc(A, S)}.

%% Starts the connect that waited for an association with Peer to end.
start_waiting(Peer, S) ->
    case maps:take(Peer, S#state.waiting) of
        {Id, Waiting} ->
            S1 = S#state{waiting = Waiting},
            with_assoc(Id, S1, fun(A) -> element(2, launch(A, S1)) end);
        error ->
            S
    end.

new_assoc(Id, Sock, IP, Port) ->
    #assoc{
        id = Id,
        sock = Sock#sock.pid,
        state = established,
        side = accept,
        peer_ip = IP,
        peer_port = Port,
        peer_addrs = [IP]
    }.

register_assoc(#assoc{id = Id, peer_ip = IP, peer_port = Port} = A, S) ->
    put_assoc(A, add_conn(A, S#state{peers = maps:put({IP, Port}, Id, S#state.peers)})).

remove_assoc(#assoc{id = Id, peer_ip = IP, peer_port = Port} = A, S0) ->
    _ = [cancel_timer(T) || T <- [A#assoc.waiter_timer, A#assoc.timer]],
    stop_connector(A),
    fail_sends(A),
    S1 = forget_conn(A, forget_aopts(A, S0)),
    S2 = S1#state{assocs = maps:remove(Id, S1#state.assocs)},
    Peer = {IP, Port},
    S3 =
        case {A#assoc.state, maps:find(Peer, S2#state.peers)} of
            {waiting, _} ->
                S2#state{waiting = remove_value(Peer, Id, S2#state.waiting)};
            {_, {ok, Id}} ->
                start_waiting(Peer, S2#state{peers = maps:remove(Peer, S2#state.peers)});
            _ ->
                S2
        end,
    maybe_idle(S3).

remove_value(Key, Value, Map) ->
    case maps:find(Key, Map) of
        {ok, Value} -> maps:remove(Key, Map);
        _ -> Map
    end.

add_conn(#assoc{conn = undefined}, S) ->
    S;
add_conn(#assoc{id = Id, conn = Conn}, S) ->
    S#state{conns = maps:put(Conn, Id, S#state.conns)}.

forget_conn(#assoc{conn = undefined}, S) ->
    S;
forget_conn(#assoc{conn = Conn}, S) ->
    close_conn(Conn),
    S#state{conns = maps:remove(Conn, S#state.conns)}.

%% The options that a socket set for an association that it no longer has.
forget_aopts(#assoc{sock = Pid, id = Id}, S) ->
    case maps:find(Pid, S#state.sockets) of
        {ok, #sock{aopts = AOpts} = Sock} ->
            Kept = maps:filter(fun({_Name, AssocId}, _Value) -> AssocId =/= Id end, AOpts),
            S#state{sockets = maps:put(Pid, Sock#sock{aopts = Kept}, S#state.sockets)};
        error ->
            S
    end.

%% Detaches an association from its socket, which sees no more of it. Its
%% connection reads on, for the frames that end the association.
orphan(#assoc{sock = undefined} = A, S) ->
    {unpause(A), S};
orphan(A, S) ->
    {unpause(A#assoc{sock = undefined}), forget_aopts(A, S)}.

%% Ends an association whose connection the peer may not have closed yet.
%% The accepting end closes it once the frames for it are out, and the
%% connecting end waits for that close.
end_assoc(#assoc{side = accept, out = Out} = A, S) ->
    case queue:is_empty(Out) of
        true -> remove_assoc(A, S);
        false -> close_later(A, S)
    end;
end_assoc(#assoc{side = connect, conn = Conn} = A, S) when Conn =/= undefined ->
    close_later(A, S);
end_assoc(A, S) ->
    remove_assoc(A, S).

close_later(A0, S0) ->
    {A, S} = orphan(A0, S0),
    _ = [cancel_timer(T) || T <- [A#assoc.waiter_timer, A#assoc.timer]],
    Timer = start_timer(?CLOSE_TIMEOUT, {close, A#assoc.id}),
    Closing = A#assoc{
        state = closing,
        waiter = undefined,
        waiter_timer = undefined,
        timer = Timer
    },
    put_assoc(Closing, S).

%% Ends an association at once, without waiting for the peer.
reset_assoc(#assoc{conn = undefined} = A, S) ->
    remove_assoc(A, S);
reset_assoc(#assoc{conn = Conn} = A, S) ->
    reset_conn(Conn),
    remove_assoc(A, S).

%% A connector that has not been asked for its connection is killed, which
%% resets the connection it holds, if any. One that has been asked hands the
%% connection over, and the endpoint resets it when it arrives.
stop_connector(#assoc{connector = Pid}) when is_pid(Pid) ->
    unlink(Pid),
    exit(Pid, kill),
    ok;
stop_connector(_A) ->
    ok.

%% Connects from the port of the endpoint, so that the peer sees the same
%% port as it would for SCTP.
start_connector(Id, IP, Port, #state{family = Family, port = LocalPort} = S) ->
    Endpoint = self(),
    Opts = [Family, {ip, local_ip(IP, S)}, {port, LocalPort}, {linger, {true, 0}} | tcp_opts()],
    proc_lib:spawn_link(fun() -> connector(Endpoint, Id, IP, Port, Opts) end).

%% Hands the connection over only when the endpoint takes it, so that an
%% endpoint that kills a connector it no longer needs never loses a
%% connection on the way. Until then a close resets the connection, which
%% leaves no TIME_WAIT at this, the connecting end.
connector(Endpoint, Id, IP, Port, Opts) ->
    case gen_tcp:connect(IP, Port, Opts, ?HANDSHAKE_TIMEOUT) of
        {ok, Conn} ->
            Endpoint ! {connected, Id, self()},
            receive
                {take, Id} ->
                    ok = gen_tcp:controlling_process(Conn, Endpoint),
                    Endpoint ! {taken, Id, Conn};
                {drop, Id} ->
                    gen_tcp:close(Conn)
            end;
        {error, _} ->
            Endpoint ! {connect_failed, Id}
    end.

connected(Id, Connector, S) ->
    case maps:find(Id, S#state.assocs) of
        {ok, #assoc{state = connecting, connector = Connector} = A} ->
            Connector ! {take, Id},
            put_assoc(A#assoc{connector = {taking, Connector}}, S);
        _ ->
            Connector ! {drop, Id},
            S
    end.

taken(Id, Conn, S) ->
    case maps:find(Id, S#state.assocs) of
        {ok, #assoc{state = connecting} = A0} ->
            A = A0#assoc{state = init_sent, conn = Conn, connector = undefined},
            case inet:setopts(Conn, [{linger, {false, 0}}, {active, ?ACTIVE_N}]) of
                ok ->
                    element(2, send_frame(A, init_frame(A), add_conn(A, S)));
                {error, _} ->
                    setup_failed(A, 0, S)
            end;
        _ ->
            reset_conn(Conn),
            S
    end.

accepted(Conn, S) ->
    case {inet:peername(Conn), inet:setopts(Conn, [{active, ?ACTIVE_N}])} of
        {{ok, {IP, Port}}, ok} ->
            TRef = start_timer(?HANDSHAKE_TIMEOUT, {handshake, Conn}),
            S#state{handshakes = maps:put(Conn, {TRef, IP, Port}, S#state.handshakes)};
        _ ->
            close_conn(Conn),
            S
    end.

handle_init(Conn, IP, Port, PeerOS, PeerMIS, S0) ->
    S = drain_exits(S0),
    case maps:find({IP, Port}, S#state.peers) of
        {ok, Id} ->
            known_init(maps:get(Id, S#state.assocs), Conn, PeerOS, PeerMIS, S);
        error ->
            accept(Conn, IP, Port, PeerOS, PeerMIS, S)
    end.

known_init(#assoc{sock = undefined} = A, Conn, PeerOS, PeerMIS, S) ->
    accept(Conn, A#assoc.peer_ip, A#assoc.peer_port, PeerOS, PeerMIS, remove_assoc(A, S));
known_init(#assoc{state = established} = A0, Conn, PeerOS, PeerMIS, S0) ->
    %% The peer restarted, and its old connection is gone even if its close
    %% has not arrived yet. The frames for that connection are lost with it.
    fail_sends(A0),
    S1 = forget_conn(A0, S0),
    Fresh = A0#assoc{
        conn = Conn,
        side = accept,
        out = queue:new(),
        paused = false,
        ssn = #{},
        tsn = 0
    },
    A = established(Fresh, PeerOS, PeerMIS),
    {A1, S2} = send_frame(A, init_ack_frame(A), add_conn(A, S1)),
    Event = assoc_change(restart, 0, A1#assoc.os, A1#assoc.is, A1#assoc.id),
    deliver_event(A1, Event, S2);
known_init(_A, Conn, _PeerOS, _PeerMIS, S) ->
    close_conn(Conn),
    S.

accept(Conn, IP, Port, PeerOS, PeerMIS, S) ->
    case [K || K <- maps:values(S#state.sockets), K#sock.listening] of
        [] ->
            close_conn(Conn),
            S;
        [Sock | _] ->
            Init = opt(sctp_initmsg, Sock),
            A0 = (new_assoc(new_assoc_id(), Sock, IP, Port))#assoc{
                conn = Conn,
                my_os = Init#sctp_initmsg.num_ostreams,
                my_mis = Init#sctp_initmsg.max_instreams
            },
            A = established(A0, PeerOS, PeerMIS),
            {A1, S1} = send_frame(A, init_ack_frame(A), register_assoc(A, S)),
            Event = assoc_change(comm_up, 0, A1#assoc.os, A1#assoc.is, A1#assoc.id),
            deliver_event(A1, Event, S1)
    end.

%% Applies the stream counts of the peer's INIT or INIT ACK.
established(A, PeerOS, PeerMIS) ->
    cancel_timer(A#assoc.timer),
    A#assoc{
        state = established,
        timer = undefined,
        os = min(A#assoc.my_os, PeerMIS),
        is = min(PeerOS, A#assoc.my_mis)
    }.

complete_setup(A, S0) ->
    Event = assoc_change(comm_up, 0, A#assoc.os, A#assoc.is, A#assoc.id),
    S1 =
        case A#assoc.waiter of
            undefined ->
                deliver_event(A, Event, put_assoc(A, S0));
            From ->
                cancel_timer(A#assoc.waiter_timer),
                gen_server:reply(From, {ok, Event}),
                put_assoc(A#assoc{waiter = undefined, waiter_timer = undefined}, S0)
        end,
    flush_pending(A#assoc.id, S1).

%% Sends what was sent before the association came up.
flush_pending(Id, S) ->
    with_assoc(Id, S, fun(#assoc{pending = Pending} = A) ->
        lists:foldl(
            fun(Message, Acc) ->
                with_assoc(Id, Acc, fun(A1) -> send_pending(A1, Message, Acc) end)
            end,
            put_assoc(A#assoc{pending = []}, S),
            lists:reverse(Pending)
        )
    end).

%% A message on a stream that the peer turned out not to take fails, as
%% SCTP reports it.
send_pending(A, {Stream, PPID, _Unordered, Bin}, S) when Stream >= A#assoc.os ->
    deliver_event(A, send_failed(A, Stream, PPID, Bin), S);
send_pending(A, {Stream, PPID, Unordered, Bin}, S) ->
    element(2, send_frame(A, data_frame(Stream, PPID, Unordered, Bin), S)).

setup_failed(A, Error, S) ->
    Event = assoc_change(cant_assoc, Error, 0, 0, A#assoc.report_id),
    S1 =
        case A#assoc.waiter of
            undefined ->
                deliver_event(A, Event, S);
            From ->
                gen_server:reply(From, {error, Event}),
                S
        end,
    remove_assoc(A#assoc{waiter = undefined}, S1).

reply_setup(#assoc{waiter = undefined}, _Reply) ->
    ok;
reply_setup(#assoc{waiter = From}, Reply) ->
    gen_server:reply(From, Reply).

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% received frames

handle_frame(Conn, Frame, S) ->
    case maps:find(Conn, S#state.conns) of
        {ok, Id} ->
            with_assoc(Id, S, fun(A) -> assoc_frame(Frame, A, S) end);
        error ->
            case maps:take(Conn, S#state.handshakes) of
                {{TRef, IP, Port}, Handshakes} ->
                    cancel_timer(TRef),
                    handshake_frame(Frame, Conn, IP, Port, S#state{handshakes = Handshakes});
                error ->
                    S
            end
    end.

handshake_frame(<<?MAGIC, ?VERSION, ?INIT, OS:16, MIS:16>>, Conn, IP, Port, S) ->
    handle_init(Conn, IP, Port, OS, MIS, S);
handshake_frame(_Frame, Conn, _IP, _Port, S) ->
    close_conn(Conn),
    S.

assoc_frame(<<?INIT_ACK, OS:16, MIS:16>>, #assoc{state = init_sent} = A, S) ->
    complete_setup(established(A, OS, MIS), S);
assoc_frame(<<?DATA, Flags, Stream:16, PPID:32, Bin/binary>>, A, S) ->
    receive_data(A, Flags, Stream, PPID, Bin, S);
assoc_frame(<<?SHUTDOWN>>, A, S) ->
    handle_shutdown(A, S);
assoc_frame(<<?SHUTDOWN_ACK>>, A, S) ->
    handle_shutdown_ack(A, S);
assoc_frame(<<?ABORT, Error:16>>, A, S) ->
    handle_abort(A, Error, S);
assoc_frame(_Frame, A, S) ->
    handle_abort(A, 0, S).

conn_closed(Conn, S) ->
    case maps:find(Conn, S#state.conns) of
        {ok, Id} ->
            with_assoc(Id, S, fun(A) -> assoc_closed(A, S) end);
        error ->
            case maps:take(Conn, S#state.handshakes) of
                {{TRef, _IP, _Port}, Handshakes} ->
                    cancel_timer(TRef),
                    close_conn(Conn),
                    S#state{handshakes = Handshakes};
                error ->
                    S
            end
    end.

assoc_closed(#assoc{state = init_sent} = A, S) ->
    setup_failed(A, 0, S);
assoc_closed(#assoc{state = shutdown_ack_sent} = A, S) ->
    remove_assoc(A, deliver_shutdown_comp(A, S));
assoc_closed(#assoc{state = closing} = A, S) ->
    remove_assoc(A, S);
assoc_closed(A, S) ->
    Event = assoc_change(comm_lost, 0, 0, 0, A#assoc.id),
    remove_assoc(A, deliver_event(A, Event, S)).

%% Reads on from a connection unless the socket of its association holds as
%% much unread data as its receive buffer takes.
rearm(Conn, S) ->
    case maps:find(Conn, S#state.conns) of
        {ok, Id} ->
            with_assoc(Id, S, fun(A) -> rearm_assoc(A, S) end);
        error ->
            activate_conn(Conn),
            S
    end.

rearm_assoc(#assoc{sock = Pid, conn = Conn} = A, S) ->
    case maps:find(Pid, S#state.sockets) of
        {ok, Sock} ->
            case Sock#sock.queued >= recbuf(Sock) of
                true ->
                    Sockets = maps:put(Pid, Sock#sock{paused = true}, S#state.sockets),
                    put_assoc(A#assoc{paused = true}, S#state{sockets = Sockets});
                false ->
                    activate_conn(Conn),
                    S
            end;
        error ->
            activate_conn(Conn),
            S
    end.

%% Reads on from the connections that stopped for lack of room, once the
%% socket's unread data is down to half of its receive buffer.
resume(#sock{paused = true, pid = Pid} = Sock, S) ->
    case Sock#sock.queued =< recbuf(Sock) div 2 of
        true ->
            Assocs = maps:map(
                fun
                    (_Id, #assoc{sock = P} = A) when P =:= Pid -> unpause(A);
                    (_Id, A) -> A
                end,
                S#state.assocs
            ),
            Sockets = maps:put(Pid, Sock#sock{paused = false}, S#state.sockets),
            S#state{assocs = Assocs, sockets = Sockets};
        false ->
            S
    end;
resume(_Sock, S) ->
    S.

unpause(#assoc{paused = true, conn = Conn} = A) ->
    activate_conn(Conn),
    A#assoc{paused = false};
unpause(A) ->
    A.

recbuf(Sock) ->
    max(opt(recbuf, Sock), ?MIN_RECBUF).

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% data transfer

send(Sock, #sctp_sndrcvinfo{assoc_id = AssocId} = SRI, Bin, From, S) ->
    Flags = default(SRI#sctp_sndrcvinfo.flags, []),
    case sock_assoc(Sock, default(AssocId, 0), S) of
        error ->
            {reply, {error, epipe}, S};
        {ok, A} ->
            case {lists:member(abort, Flags), lists:member(eof, Flags), Bin} of
                {true, _, _} ->
                    {reply, ok, abort(A, S)};
                {false, true, <<>>} ->
                    {reply, ok, start_shutdown(A, S)};
                {false, true, _} ->
                    case send_user_data(Sock, A, SRI, Flags, Bin, undefined, S) of
                        {ok, S1} ->
                            {reply, ok,
                                with_assoc(A#assoc.id, S1, fun(A1) -> start_shutdown(A1, S1) end)};
                        {error, _} = Error ->
                            {reply, Error, S}
                    end;
                {false, false, <<>>} ->
                    {reply, {error, einval}, S};
                {false, false, _} ->
                    case send_user_data(Sock, A, SRI, Flags, Bin, From, S) of
                        {ok, S1} -> {reply, ok, S1};
                        {wait, S1} -> {noreply, S1};
                        {error, _} = Error -> {reply, Error, S}
                    end
            end
    end.

send_user_data(Sock, A, SRI, Flags, Bin, From, S) ->
    Stream = default(SRI#sctp_sndrcvinfo.stream, 0),
    PPID = default(SRI#sctp_sndrcvinfo.ppid, 0),
    Unordered = lists:member(unordered, Flags),
    case A#assoc.state of
        State when State =:= waiting; State =:= connecting; State =:= init_sent ->
            Pending = [{Stream, PPID, Unordered, Bin} | A#assoc.pending],
            {ok, count_send(Sock, Bin, put_assoc(A#assoc{pending = Pending}, S))};
        established when Stream >= A#assoc.os ->
            {error, einval};
        established ->
            Frame = data_frame(Stream, PPID, Unordered, Bin),
            case transmit(A, Frame, From, opt(non_block_send, Sock), S) of
                {error, _} = Error -> Error;
                {Result, _A, S1} -> {Result, count_send(Sock, Bin, S1)}
            end;
        _ ->
            {error, epipe}
    end.

count_send(#sock{pid = Pid}, Bin, S) ->
    Size = byte_size(Bin),
    case maps:find(Pid, S#state.sockets) of
        {ok, Sock} ->
            put_sock(
                Sock#sock{
                    send_oct = Sock#sock.send_oct + Size,
                    send_cnt = Sock#sock.send_cnt + 1,
                    send_max = max(Sock#sock.send_max, Size)
                },
                S
            );
        error ->
            S
    end.

%% Hands a frame to the connection of an association. A connection without
%% room takes no more until it drains: a non-blocking send then fails with
%% eagain, as it does for SCTP, and other frames wait in turn, their callers
%% with them, without blocking the endpoint.
transmit(#assoc{conn = Conn, out = Out} = A, Frame, From, NonBlocking, S) ->
    case queue:is_empty(Out) andalso port_send(Conn, Frame) of
        sent ->
            {ok, A, S};
        closed ->
            {error, epipe};
        _Busy when NonBlocking ->
            {error, eagain};
        _Busy ->
            A1 = A#assoc{out = queue:in({From, Frame}, Out)},
            Result =
                case From of
                    undefined -> ok;
                    _ -> wait
                end,
            {Result, A1, put_assoc(A1, retry_later(S))}
    end.

%% gen_tcp:send/2 blocks only while the connection is busy, so it is only
%% called when the driver queue is below the low watermark.
port_send(Conn, Frame) ->
    case erlang:port_info(Conn, queue_size) of
        {queue_size, Queued} when Queued < ?LOW_WATERMARK ->
            case gen_tcp:send(Conn, Frame) of
                ok -> sent;
                {error, _} -> closed
            end;
        {queue_size, _} ->
            busy;
        undefined ->
            closed
    end.

%% Sends a frame that no caller waits for, and returns the association as it
%% is stored.
send_frame(A, Frame, S) ->
    case transmit(A, Frame, undefined, false, S) of
        {_Result, A1, S1} -> {A1, put_assoc(A1, S1)};
        {error, _} -> {A, put_assoc(A, S)}
    end.

retry_later(#state{retry = undefined} = S) ->
    S#state{retry = start_timer(?RETRY_INTERVAL, retry)};
retry_later(S) ->
    S.

%% Hands waiting frames to the connection while it has room.
drain(#assoc{conn = Conn, out = Out} = A, S) ->
    case queue:out(Out) of
        {empty, _} ->
            drained(A, S);
        {{value, {From, Frame}}, Rest} ->
            case port_send(Conn, Frame) of
                sent ->
                    reply_send(From, ok),
                    drain(A#assoc{out = Rest}, S);
                busy ->
                    put_assoc(A, retry_later(S));
                closed ->
                    fail_sends(A),
                    put_assoc(A#assoc{out = queue:new()}, S)
            end
    end.

%% An accepting end that ended its association closes the connection once
%% the frames for it are out.
drained(#assoc{side = accept, state = closing} = A, S) ->
    remove_assoc(A, S);
drained(A, S) ->
    put_assoc(A, S).

reply_send(undefined, _Reply) ->
    ok;
reply_send(From, Reply) ->
    gen_server:reply(From, Reply).

%% The callers that wait for frames that will not go out.
fail_sends(#assoc{out = Out}) ->
    _ = [reply_send(From, {error, epipe}) || {From, _Frame} <- queue:to_list(Out)],
    ok.

receive_data(A0, Flags, Stream, PPID, Bin, S) ->
    Unordered = Flags band ?UNORDERED =/= 0,
    {SSN, A1} =
        case Unordered of
            true ->
                {0, A0};
            false ->
                Next = maps:get(Stream, A0#assoc.ssn, 0),
                {Next, A0#assoc{ssn = maps:put(Stream, (Next + 1) band 16#FFFF, A0#assoc.ssn)}}
        end,
    TSN = A1#assoc.tsn,
    A = A1#assoc{tsn = (TSN + 1) band 16#FFFFFFFF},
    Meta = #{stream => Stream, ssn => SSN, unordered => Unordered, ppid => PPID, tsn => TSN},
    deliver_data(A, Meta, Bin, put_assoc(A, S)).

deliver_data(#assoc{sock = undefined}, _Meta, _Bin, S) ->
    S;
deliver_data(#assoc{sock = Pid} = A, Meta, Bin, S) ->
    case maps:find(Pid, S#state.sockets) of
        {ok, Sock} ->
            Events = opt(sctp_events, Sock),
            Anc =
                case Events#sctp_event_subscribe.data_io_event of
                    false ->
                        [];
                    _ ->
                        [
                            #sctp_sndrcvinfo{
                                stream = maps:get(stream, Meta),
                                ssn = maps:get(ssn, Meta),
                                flags =
                                    case maps:get(unordered, Meta) of
                                        true -> [unordered];
                                        false -> []
                                    end,
                                ppid = maps:get(ppid, Meta),
                                context = 0,
                                timetolive = 0,
                                tsn = maps:get(tsn, Meta),
                                cumtsn = 0,
                                assoc_id = A#assoc.id
                            }
                        ]
                end,
            Size = byte_size(Bin),
            Sock1 = Sock#sock{
                recv_oct = Sock#sock.recv_oct + Size,
                recv_cnt = Sock#sock.recv_cnt + 1,
                recv_max = max(Sock#sock.recv_max, Size)
            },
            Item = {A#assoc.peer_ip, A#assoc.peer_port, Anc, Bin},
            put_sock(push(Sock1, A#assoc.id, Item), S);
        error ->
            S
    end.

send_failed(A, Stream, PPID, Bin) ->
    #sctp_send_failed{
        flags = false,
        error = ?INVALID_STREAM,
        info = #sctp_sndrcvinfo{stream = Stream, ppid = PPID, assoc_id = A#assoc.id},
        assoc_id = A#assoc.id,
        data = Bin
    }.

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% shutdown and abort

abort(#assoc{state = State} = A, S) when
    State =:= waiting; State =:= connecting; State =:= init_sent
->
    setup_failed(reset(A), ?USER_ABORT, S);
abort(A, S) ->
    Event = assoc_change(comm_lost, ?USER_ABORT, 0, 0, A#assoc.id),
    send_abort(A, deliver_event(A, Event, S)).

%% An abort discards the frames still waiting for room.
send_abort(A, S) ->
    fail_sends(A),
    {A1, S1} = send_frame(A#assoc{out = queue:new()}, <<?ABORT, ?USER_ABORT:16>>, S),
    end_assoc(A1, S1).

start_shutdown(#assoc{state = State} = A, S) when
    State =:= waiting; State =:= connecting; State =:= init_sent
->
    reply_setup(A, {error, closed}),
    reset_assoc(A, S);
start_shutdown(#assoc{state = established} = A, S) ->
    Timer = start_timer(?SHUTDOWN_TIMEOUT, {shutdown, A#assoc.id}),
    element(2, send_frame(A#assoc{state = shutdown_sent, timer = Timer}, <<?SHUTDOWN>>, S));
start_shutdown(A, S) ->
    put_assoc(A, S).

%% The accepting end is done when it has acknowledged the shutdown, and the
%% connecting end when the accepting end closes the connection.
handle_shutdown(#assoc{state = State} = A, S) when
    State =:= established; State =:= shutdown_sent
->
    S1 =
        case State of
            established -> deliver_shutdown_event(A, S);
            shutdown_sent -> S
        end,
    case A#assoc.side of
        accept ->
            {A1, S2} = send_frame(A, <<?SHUTDOWN_ACK>>, S1),
            shutdown_complete(A1, S2);
        connect ->
            cancel_timer(A#assoc.timer),
            Timer = start_timer(?SHUTDOWN_TIMEOUT, {shutdown, A#assoc.id}),
            Acked = A#assoc{state = shutdown_ack_sent, timer = Timer},
            element(2, send_frame(Acked, <<?SHUTDOWN_ACK>>, S1))
    end;
handle_shutdown(_A, S) ->
    S.

handle_shutdown_ack(#assoc{state = State} = A, S) when
    State =:= shutdown_sent; State =:= shutdown_ack_sent
->
    shutdown_complete(A, S);
handle_shutdown_ack(_A, S) ->
    S.

shutdown_complete(A, S) ->
    end_assoc(A, deliver_shutdown_comp(A, S)).

deliver_shutdown_comp(A, S) ->
    deliver_event(A, assoc_change(shutdown_comp, 0, 0, 0, A#assoc.id), S).

handle_abort(#assoc{state = init_sent} = A, Error, S) ->
    setup_failed(A, Error, S);
handle_abort(A, Error, S) ->
    Event = assoc_change(comm_lost, Error, 0, 0, A#assoc.id),
    fail_sends(A),
    end_assoc(A#assoc{out = queue:new()}, deliver_event(A, Event, S)).

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% timers

handle_timer(_TRef, {init, Id}, S) ->
    with_assoc(Id, S, fun
        (#assoc{state = State} = A) when
            State =:= waiting; State =:= connecting; State =:= init_sent
        ->
            setup_failed(reset(A), 0, S);
        (_) ->
            S
    end);
handle_timer(TRef, {connect, Id}, S) ->
    with_assoc(Id, S, fun
        (#assoc{waiter_timer = T, waiter = From} = A) when T =:= TRef ->
            gen_server:reply(From, {error, timeout}),
            put_assoc(A#assoc{waiter = undefined, waiter_timer = undefined}, S);
        (_) ->
            S
    end);
handle_timer(TRef, {handshake, Conn}, S) ->
    case maps:find(Conn, S#state.handshakes) of
        {ok, {TRef, _IP, _Port}} ->
            close_conn(Conn),
            S#state{handshakes = maps:remove(Conn, S#state.handshakes)};
        _ ->
            S
    end;
handle_timer(TRef, {shutdown, Id}, S) ->
    with_assoc(Id, S, fun
        (#assoc{timer = T} = A) when T =:= TRef ->
            Event = assoc_change(comm_lost, 0, 0, 0, Id),
            reset_assoc(A, deliver_event(A, Event, S));
        (_) ->
            S
    end);
handle_timer(TRef, {close, Id}, S) ->
    with_assoc(Id, S, fun
        (#assoc{timer = T} = A) when T =:= TRef -> reset_assoc(A, S);
        (_) -> S
    end);
handle_timer(TRef, retry, #state{retry = TRef} = S0) ->
    S = S0#state{retry = undefined},
    maps:fold(
        fun(Id, #assoc{out = Out}, Acc) ->
            case queue:is_empty(Out) of
                true -> Acc;
                false -> with_assoc(Id, Acc, fun(A) -> drain(A, Acc) end)
            end
        end,
        S,
        S#state.assocs
    );
handle_timer(TRef, {recv, Pid, MRef}, S) ->
    case maps:find(Pid, S#state.sockets) of
        {ok, Sock} ->
            {Timedout, Waiters} = lists:partition(
                fun({_From, M, T}) -> M =:= MRef andalso T =:= TRef end,
                queue:to_list(Sock#sock.waiters)
            ),
            _ = [reply_waiter(W, {error, timeout}) || W <- Timedout],
            put_sock(Sock#sock{waiters = queue:from_list(Waiters)}, S);
        error ->
            S
    end;
handle_timer(_TRef, _Timer, S) ->
    S.

start_timer(infinity, _Msg) ->
    undefined;
start_timer(Timeout, Msg) ->
    erlang:start_timer(Timeout, self(), Msg).

cancel_timer(undefined) ->
    ok;
cancel_timer(TRef) ->
    _ = erlang:cancel_timer(TRef, [{async, true}, {info, false}]),
    ok.

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% delivery to the socket owner

deliver_event(#assoc{sock = undefined}, _Event, S) ->
    S;
deliver_event(#assoc{sock = Pid} = A, Event, S) ->
    case maps:find(Pid, S#state.sockets) of
        {ok, Sock} ->
            case subscribed(Event, opt(sctp_events, Sock)) of
                true ->
                    Item = {A#assoc.peer_ip, A#assoc.peer_port, [], Event},
                    put_sock(push(Sock, A#assoc.id, Item), S);
                false ->
                    S
            end;
        error ->
            S
    end.

deliver_shutdown_event(A, S) ->
    deliver_event(A, #sctp_shutdown_event{assoc_id = A#assoc.id}, S).

subscribed(#sctp_assoc_change{}, #sctp_event_subscribe{association_event = false}) -> false;
subscribed(#sctp_shutdown_event{}, #sctp_event_subscribe{shutdown_event = false}) -> false;
subscribed(#sctp_send_failed{}, #sctp_event_subscribe{send_failure_event = false}) -> false;
subscribed(_Event, _Events) -> true.

assoc_change(State, Error, OS, IS, Id) ->
    #sctp_assoc_change{
        state = State,
        error = Error,
        outbound_streams = OS,
        inbound_streams = IS,
        assoc_id = Id
    }.

push(Sock, AssocId, Item) ->
    case opt(active, Sock) of
        false ->
            case queue:out(Sock#sock.waiters) of
                {{value, Waiter}, Waiters} ->
                    reply_waiter(Waiter, {ok, format(Item, Sock)}),
                    Sock#sock{waiters = Waiters};
                {empty, _} ->
                    Sock#sock{
                        queue = queue:in({AssocId, Item}, Sock#sock.queue),
                        queued = Sock#sock.queued + item_size(Item)
                    }
            end;
        _ ->
            send_active(Item, Sock)
    end.

send_active(Item, Sock) ->
    {IP, Port, Anc, Data} = format(Item, Sock),
    Sock#sock.owner ! {sctp, Sock#sock.handle, IP, Port, {Anc, Data}},
    case opt(active, Sock) of
        true ->
            Sock;
        once ->
            set_opt(active, false, Sock);
        1 ->
            Sock#sock.owner ! {sctp_passive, Sock#sock.handle},
            set_opt(active, false, Sock);
        N ->
            set_opt(active, N - 1, Sock)
    end.

flush_queue(Sock) ->
    case opt(active, Sock) of
        false ->
            Sock;
        _ ->
            case queue:out(Sock#sock.queue) of
                {{value, {_AssocId, Item}}, Queue} ->
                    Queued = Sock#sock.queued - item_size(Item),
                    flush_queue(send_active(Item, Sock#sock{queue = Queue, queued = Queued}));
                {empty, _} ->
                    Sock
            end
    end.

item_size({_IP, _Port, _Anc, Data}) when is_binary(Data) ->
    byte_size(Data);
item_size(_Item) ->
    0.

queued_size(Entries) ->
    lists:sum([item_size(Item) || {_AssocId, Item} <- Entries]).

format({IP, Port, Anc, Data}, Sock) when is_binary(Data) ->
    case opt(mode, Sock) of
        list -> {IP, Port, Anc, binary_to_list(Data)};
        binary -> {IP, Port, Anc, Data}
    end;
format(Item, _Sock) ->
    Item.

recv(Sock, Timeout, {Caller, _} = From, S) ->
    case {opt(active, Sock), queue:out(Sock#sock.queue)} of
        {Active, _} when Active =/= false ->
            {reply, {error, einval}, S};
        {false, {{value, {_AssocId, Item}}, Queue}} ->
            Queued = Sock#sock.queued - item_size(Item),
            {reply, {ok, format(Item, Sock)},
                put_sock(Sock#sock{queue = Queue, queued = Queued}, S)};
        {false, {empty, _}} when Timeout =:= 0 ->
            {reply, {error, timeout}, S};
        {false, {empty, _}} ->
            MRef = erlang:monitor(process, Caller),
            TRef = start_timer(Timeout, {recv, Sock#sock.pid, MRef}),
            Waiters = queue:in({From, MRef, TRef}, Sock#sock.waiters),
            {noreply, put_sock(Sock#sock{waiters = Waiters}, S)}
    end.

reply_waiter({From, MRef, TRef}, Reply) ->
    erlang:demonitor(MRef, [flush]),
    cancel_timer(TRef),
    gen_server:reply(From, Reply).

%% Forgets a waiting recv whose caller terminated, and its timer.
drop_waiter(MRef, S) ->
    Sockets = maps:map(
        fun(_Pid, Sock) ->
            {Dropped, Kept} = lists:partition(
                fun({_, M, _}) -> M =:= MRef end, queue:to_list(Sock#sock.waiters)
            ),
            _ = [cancel_timer(TRef) || {_From, _M, TRef} <- Dropped],
            Sock#sock{waiters = queue:from_list(Kept)}
        end,
        S#state.sockets
    ),
    S#state{sockets = Sockets}.

peeloff(#sock{type = stream}, _AssocId, _Caller, S) ->
    {reply, {error, einval}, S};
peeloff(Sock, AssocId, Caller, S) ->
    case sock_assoc(Sock, AssocId, S) of
        error ->
            {reply, {error, einval}, S};
        {ok, A} ->
            {Moved, Kept} = lists:partition(
                fun({Id, _Item}) -> Id =:= AssocId end,
                queue:to_list(Sock#sock.queue)
            ),
            {AOpts, KeptAOpts} = maps:fold(
                fun
                    ({_Name, Id} = K, V, {In, Out}) when Id =:= AssocId -> {In#{K => V}, Out};
                    (K, V, {In, Out}) -> {In, Out#{K => V}}
                end,
                {#{}, #{}},
                Sock#sock.aopts
            ),
            Parent = Sock#sock{
                queue = queue:from_list(Kept),
                queued = queued_size(Kept),
                aopts = KeptAOpts
            },
            S1 = put_sock(Parent, S),
            {New0, S2} = new_socket(Caller, stream, Sock#sock.opts, S1),
            New = flush_queue(New0#sock{
                queue = queue:from_list(Moved),
                queued = queued_size(Moved),
                aopts = AOpts
            }),
            S3 = put_assoc(unpause(A#assoc{sock = New#sock.pid}), put_sock(New, S2)),
            {reply, {ok, New#sock.handle}, S3}
    end.

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% TCP

tcp_opts() ->
    [
        binary,
        {packet, 4},
        {active, false},
        {nodelay, true},
        {reuseaddr, true},
        {reuseport, true},
        {low_watermark, ?LOW_WATERMARK},
        {high_watermark, ?HIGH_WATERMARK}
    ].

listen(Family, [First | Rest], Port) ->
    case listen_socket(Family, First, Port) of
        {ok, L} ->
            {ok, ActualPort} = inet:port(L),
            listen(Family, Rest, ActualPort, [L]);
        {error, _} = Error ->
            Error
    end.

listen(_Family, [], Port, Acc) ->
    {ok, lists:reverse(Acc), Port};
listen(Family, [Addr | Rest], Port, Acc) ->
    case listen_socket(Family, Addr, Port) of
        {ok, L} ->
            listen(Family, Rest, Port, [L | Acc]);
        {error, _} = Error ->
            _ = [gen_tcp:close(L) || L <- Acc],
            Error
    end.

listen_socket(Family, Addr, Port) ->
    gen_tcp:listen(Port, [Family, {ip, Addr}, {backlog, 128} | tcp_opts()]).

accept_loop(Endpoint, L) ->
    case gen_tcp:accept(L) of
        {ok, Conn} ->
            case gen_tcp:controlling_process(Conn, Endpoint) of
                ok -> Endpoint ! {accepted, Conn};
                {error, _} -> gen_tcp:close(Conn)
            end,
            accept_loop(Endpoint, L);
        {error, closed} ->
            ok;
        {error, _} ->
            timer:sleep(10),
            accept_loop(Endpoint, L)
    end.

activate_conn(Conn) ->
    _ = inet:setopts(Conn, [{active, ?ACTIVE_N}]),
    ok.

init_frame(A) ->
    <<?MAGIC, ?VERSION, ?INIT, (A#assoc.my_os):16, (A#assoc.my_mis):16>>.

init_ack_frame(A) ->
    <<?INIT_ACK, (A#assoc.my_os):16, (A#assoc.my_mis):16>>.

data_frame(Stream, PPID, Unordered, Bin) ->
    Flags =
        case Unordered of
            true -> ?UNORDERED;
            false -> 0
        end,
    [<<?DATA, Flags, Stream:16, PPID:32>>, Bin].

close_conn(Conn) ->
    _ = gen_tcp:close(Conn),
    ok.

reset_conn(Conn) ->
    _ = inet:setopts(Conn, [{linger, {true, 0}}]),
    close_conn(Conn).

%% Resets the connection of an association that is about to be removed.
reset(#assoc{conn = undefined} = A) ->
    A;
reset(#assoc{conn = Conn} = A) ->
    reset_conn(Conn),
    A.

%% The local address to connect from, when bound to several addresses.
local_ip(_IP, #state{addrs = [Addr]}) ->
    Addr;
local_ip(IP, #state{addrs = Addrs}) ->
    Loopback = is_loopback(IP),
    case [Addr || Addr <- Addrs, is_loopback(Addr) =:= Loopback] of
        [Addr | _] -> Addr;
        [] -> hd(Addrs)
    end.

is_loopback({127, _, _, _}) -> true;
is_loopback({0, 0, 0, 0, 0, 0, 0, 1}) -> true;
is_loopback(_) -> false.

is_any({0, 0, 0, 0}) -> true;
is_any({0, 0, 0, 0, 0, 0, 0, 0}) -> true;
is_any(_) -> false.

%% The local addresses, with a wildcard address expanded to the addresses of
%% the interfaces, as Linux does.
local_addrs(#state{addrs = Addrs0, family = Family}) ->
    Addrs = lists:flatmap(
        fun(Addr) ->
            case is_any(Addr) of
                true -> interface_addrs(Family);
                false -> [Addr]
            end
        end,
        Addrs0
    ),
    dedup(Addrs).

interface_addrs(Family) ->
    case inet:getifaddrs() of
        {ok, Ifs} ->
            Size =
                case Family of
                    inet -> 4;
                    inet6 -> 8
                end,
            [Addr || {_, Opts} <- Ifs, {addr, Addr} <- Opts, tuple_size(Addr) =:= Size];
        {error, _} ->
            []
    end.

dedup(List) ->
    lists:reverse(
        lists:foldl(
            fun(X, Acc) ->
                case lists:member(X, Acc) of
                    true -> Acc;
                    false -> [X | Acc]
                end
            end,
            [],
            List
        )
    ).

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% utilities

new_assoc_id() ->
    ?FIRST_ASSOC_ID + erlang:unique_integer([positive, monotonic]).

default(undefined, Default) -> Default;
default(Value, _Default) -> Value.
