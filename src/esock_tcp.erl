-module(esock_tcp).

-moduledoc """
SCTP sockets emulated over TCP, with the `gen_sctp` API.

For hosts without kernel SCTP, such as macOS. Each association is a TCP
connection that carries SCTP messages with their stream and payload
protocol identifier, and the events and errors are those that `gen_sctp`
reports on Linux. Multi-homing and kernel statistics are not emulated.

A socket is `{'$inet', esock_tcp, Handle}`, so `inet:setopts/2`,
`inet:getopts/2`, `inet:port/1`, `inet:getstat/2` and the other `inet`
functions that dispatch such sockets work on it. `inet:peernames/1,2` and
`inet:socknames/2` do not dispatch, so call `peernames/1,2` and
`socknames/2` of this module, or of `esock_gen_sctp`, instead.
""".

-include_lib("kernel/include/inet_sctp.hrl").

%% gen_sctp
-export([
    open/0,
    open/1,
    open/2,
    close/1,
    listen/2,
    peeloff/2,
    connect/3,
    connect/4,
    connect/5,
    connect_init/3,
    connect_init/4,
    connect_init/5,
    connectx_init/3,
    connectx_init/4,
    connectx_init/5,
    eof/2,
    abort/2,
    send/3,
    send/4,
    recv/1,
    recv/2,
    error_string/1,
    controlling_process/2
]).

%% inet
-export([
    setopts/2,
    getopts/2,
    getstat/2,
    sockname/1,
    socknames/1,
    socknames/2,
    peername/1,
    peernames/1,
    peernames/2
]).

-export_type([socket/0]).

-opaque socket() :: {'$inet', esock_tcp, {pid(), pid()}}.

-define(SOCKET(Endpoint, Port), {'$inet', ?MODULE, {Endpoint, Port}}).

-define(CLOSE_TIMEOUT, 5000).

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% gen_sctp

open() ->
    open([]).

open(Port) when is_integer(Port) ->
    open([{port, Port}]);
open(Opts) when is_list(Opts) ->
    case parse_open(Opts) of
        {ok, Family, Addrs, Port, Type, SockOpts} ->
            case ensure_started() of
                ok -> esock_tcp_registry:open(Family, Addrs, Port, Type, SockOpts, self());
                {error, _} = Error -> Error
            end;
        error ->
            erlang:error(badarg, [Opts])
    end;
open(X) ->
    erlang:error(badarg, [X]).

open(Port, Opts) when is_integer(Port), is_list(Opts) ->
    open([{port, Port} | Opts]);
open(Port, Opts) ->
    erlang:error(badarg, [Port, Opts]).

close(?SOCKET(Endpoint, Port)) ->
    %% Returns when the port process is gone, as gen_sctp:close/1 returns
    %% when the port is closed, and leaves no exit message behind.
    unlink(Port),
    receive
        {'EXIT', Port, _} -> ok
    after 0 -> ok
    end,
    MRef = erlang:monitor(process, Port),
    ok = call(Endpoint, {close, Port}, ok),
    receive
        {'DOWN', MRef, process, Port, _} -> ok
    after ?CLOSE_TIMEOUT ->
        erlang:demonitor(MRef, [flush]),
        ok
    end;
close(S) ->
    erlang:error(badarg, [S]).

listen(?SOCKET(Endpoint, Port), IsServer) when is_boolean(IsServer); is_integer(IsServer) ->
    call(Endpoint, {listen, Port, IsServer}, {error, closed});
listen(S, IsServer) ->
    erlang:error(badarg, [S, IsServer]).

peeloff(S, #sctp_assoc_change{assoc_id = AssocId}) ->
    peeloff(S, AssocId);
peeloff(?SOCKET(Endpoint, Port), AssocId) when is_integer(AssocId) ->
    call(Endpoint, {peeloff, Port, AssocId}, {error, closed});
peeloff(S, AssocId) ->
    erlang:error(badarg, [S, AssocId]).

connect(S, SockAddr, Opts) when is_map(SockAddr) ->
    connect(S, SockAddr, Opts, infinity).

connect(S, SockAddr, Opts, Timeout) when is_map(SockAddr) ->
    connect_sockaddr(S, SockAddr, Opts, Timeout, wait, [S, SockAddr, Opts, Timeout]);
connect(S, Addr, Port, Opts) ->
    connect(S, Addr, Port, Opts, infinity).

connect(S, Addr, Port, Opts, Timeout) ->
    do_connect(S, Addr, Port, Opts, Timeout, wait, [S, Addr, Port, Opts, Timeout]).

connect_init(S, SockAddr, Opts) when is_map(SockAddr) ->
    connect_init(S, SockAddr, Opts, infinity).

connect_init(S, SockAddr, Opts, Timeout) when is_map(SockAddr) ->
    connect_sockaddr(S, SockAddr, Opts, Timeout, init, [S, SockAddr, Opts, Timeout]);
connect_init(S, Addr, Port, Opts) ->
    connect_init(S, Addr, Port, Opts, infinity).

connect_init(S, Addr, Port, Opts, Timeout) ->
    do_connect(S, Addr, Port, Opts, Timeout, init, [S, Addr, Port, Opts, Timeout]).

%% Multi-homing is not emulated, so only the first address is used.
connectx_init(S, [SockAddr | _] = SockAddrs, Opts) ->
    {Addr, Port} =
        case SockAddr of
            #{addr := A, port := P} -> {A, P};
            {inet, {A, P}} -> {A, P};
            {inet6, {A, P}} -> {A, P};
            {A, P} -> {A, P};
            _ -> erlang:error(badarg, [S, SockAddrs, Opts])
        end,
    do_connect(S, Addr, Port, Opts, infinity, initx, [S, SockAddrs, Opts]);
connectx_init(S, SockAddrs, Opts) ->
    erlang:error(badarg, [S, SockAddrs, Opts]).

connectx_init(S, Addrs, Port, Opts) ->
    connectx_init(S, Addrs, Port, Opts, infinity).

connectx_init(S, [Addr | _] = Addrs, Port, Opts, Timeout) ->
    do_connect(S, Addr, Port, Opts, Timeout, initx, [S, Addrs, Port, Opts, Timeout]);
connectx_init(S, Addrs, Port, Opts, Timeout) ->
    erlang:error(badarg, [S, Addrs, Port, Opts, Timeout]).

eof(?SOCKET(_, _) = S, #sctp_assoc_change{assoc_id = AssocId}) ->
    send(S, #sctp_sndrcvinfo{assoc_id = AssocId, flags = [eof]}, <<>>);
eof(S, Assoc) ->
    erlang:error(badarg, [S, Assoc]).

abort(?SOCKET(_, _) = S, #sctp_assoc_change{assoc_id = AssocId}) ->
    send(S, #sctp_sndrcvinfo{assoc_id = AssocId, flags = [abort]}, <<>>);
abort(S, Assoc) ->
    erlang:error(badarg, [S, Assoc]).

send(?SOCKET(Endpoint, Port), #sctp_sndrcvinfo{} = SndRcvInfo, Data) ->
    call(Endpoint, {send, Port, SndRcvInfo, iolist_to_binary(Data)}, {error, closed});
send(S, SndRcvInfo, Data) ->
    erlang:error(badarg, [S, SndRcvInfo, Data]).

send(S, #sctp_assoc_change{assoc_id = AssocId}, Stream, Data) ->
    send(S, AssocId, Stream, Data);
send(?SOCKET(Endpoint, Port), AssocId, Stream, Data) when
    is_integer(AssocId), is_integer(Stream)
->
    call(Endpoint, {send, Port, AssocId, Stream, iolist_to_binary(Data)}, {error, closed});
send(S, AssocId, Stream, Data) ->
    erlang:error(badarg, [S, AssocId, Stream, Data]).

recv(S) ->
    recv(S, infinity).

recv(?SOCKET(Endpoint, Port), Timeout) when
    Timeout =:= infinity; is_integer(Timeout), Timeout >= 0
->
    call(Endpoint, {recv, Port, Timeout}, {error, closed});
recv(S, Timeout) ->
    erlang:error(badarg, [S, Timeout]).

error_string(0) -> ok;
error_string(1) -> "Invalid Stream Identifier";
error_string(2) -> "Missing Mandatory Parameter";
error_string(3) -> "Stale Cookie Error";
error_string(4) -> "Out of Resource";
error_string(5) -> "Unresolvable Address";
error_string(6) -> "Unrecognized Chunk Type";
error_string(7) -> "Invalid Mandatory Parameter";
error_string(8) -> "Unrecognized Parameters";
error_string(9) -> "No User Data";
error_string(10) -> "Cookie Received While Shutting Down";
error_string(11) -> "Restart of an Association with New Addresses";
error_string(12) -> "User Initiated Abort";
error_string(13) -> "Protocol Violation";
error_string(N) when is_integer(N) -> unknown_error;
error_string(X) -> erlang:error(badarg, [X]).

%% As for kernel sockets, messages from the socket that the old owner has
%% not received yet are passed on to the new owner, and an owner that is no
%% longer alive is refused.
controlling_process(?SOCKET(_, _) = S, NewOwner) when is_pid(NewOwner) ->
    case node(NewOwner) =:= node() andalso not is_process_alive(NewOwner) of
        true -> {error, badarg};
        false -> transfer(S, NewOwner)
    end;
controlling_process(S, NewOwner) ->
    erlang:error(badarg, [S, NewOwner]).

transfer(?SOCKET(Endpoint, Port) = S, NewOwner) ->
    case call(Endpoint, {cp_prepare, Port, NewOwner}, {error, closed}) of
        noop ->
            ok;
        {ok, Active} ->
            forward_messages(S, NewOwner),
            call(Endpoint, {cp_commit, Port, NewOwner, Active}, {error, closed});
        {error, _} = Error ->
            Error
    end.

forward_messages(S, Owner) ->
    receive
        {sctp, S, _, _, _} = Msg ->
            Owner ! Msg,
            forward_messages(S, Owner)
    after 0 ->
        ok
    end.

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% inet

setopts(?SOCKET(Endpoint, Port), Opts) ->
    call(Endpoint, {setopts, Port, Opts}, {error, einval}).

getopts(?SOCKET(Endpoint, Port), Opts) ->
    call(Endpoint, {getopts, Port, Opts}, {error, einval}).

getstat(?SOCKET(Endpoint, Port), What) ->
    call(Endpoint, {getstat, Port, What}, {error, einval}).

sockname(?SOCKET(Endpoint, Port)) ->
    call(Endpoint, {sockname, Port}, {error, einval}).

socknames(S) ->
    socknames(S, 0).

socknames(S, #sctp_assoc_change{assoc_id = AssocId}) ->
    socknames(S, AssocId);
socknames(?SOCKET(Endpoint, Port), AssocId) ->
    call(Endpoint, {socknames, Port, assoc_id(AssocId)}, {error, einval}).

peername(?SOCKET(Endpoint, Port)) ->
    call(Endpoint, {peername, Port}, {error, einval}).

peernames(S) ->
    peernames(S, 0).

peernames(S, #sctp_assoc_change{assoc_id = AssocId}) ->
    peernames(S, AssocId);
peernames(?SOCKET(Endpoint, Port), AssocId) ->
    call(Endpoint, {peernames, Port, assoc_id(AssocId)}, {error, einval}).

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%% internal

%% Starting esock calls the application controller, which deadlocks when the
%% caller is a config_change/3 callback that the controller runs, so it is
%% only done when esock is not running at all. While its supervisor restarts
%% the registry, an open fails instead.
ensure_started() ->
    case whereis(esock_sup) of
        undefined ->
            case application:ensure_all_started(esock) of
                {ok, _} -> ok;
                {error, _} = Error -> Error
            end;
        _ ->
            ok
    end.

call(Endpoint, Request, Closed) ->
    try
        esock_tcp_endpoint:call(Endpoint, Request)
    catch
        exit:_ -> Closed
    end.

assoc_id(AssocId) when is_integer(AssocId) -> AssocId;
assoc_id(_) -> 0.

connect_sockaddr(S, #{addr := Addr, port := Port}, Opts, Timeout, Mode, Args) ->
    do_connect(S, Addr, Port, Opts, Timeout, Mode, Args);
connect_sockaddr(_S, _SockAddr, _Opts, _Timeout, _Mode, Args) ->
    erlang:error(badarg, Args).

do_connect(?SOCKET(Endpoint, Port), Addr, Service, Opts, Timeout, Mode, _Args) when
    is_list(Opts), Timeout =:= infinity orelse (is_integer(Timeout) andalso Timeout >= 0)
->
    case call(Endpoint, {family, Port}, {error, closed}) of
        {ok, Family} ->
            case {resolve(Addr, Family), service(Service)} of
                {{ok, IP}, {ok, PortNo}} ->
                    Request = {connect, Port, IP, PortNo, Opts, Mode, Timeout},
                    call(Endpoint, Request, {error, closed});
                {{error, _} = Error, _} ->
                    Error;
                {_, {error, _} = Error} ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
do_connect(_S, _Addr, _Port, _Opts, _Timeout, _Mode, Args) ->
    erlang:error(badarg, Args).

%% Names resolve in the family of the socket, as for inet_sctp and
%% inet6_sctp.
resolve(any, Family) ->
    {ok, any_addr(Family)};
resolve(loopback, inet) ->
    {ok, {127, 0, 0, 1}};
resolve(loopback, inet6) ->
    {ok, {0, 0, 0, 0, 0, 0, 0, 1}};
resolve(Addr, _Family) when is_tuple(Addr) ->
    {ok, Addr};
resolve(Addr, Family) ->
    inet:getaddr(Addr, Family).

service(Port) when is_integer(Port), Port > 0, Port =< 65535 ->
    {ok, Port};
service(Name) when is_atom(Name) ->
    inet:getservbyname(Name, sctp);
service(_) ->
    {error, einval}.

parse_open(Opts) ->
    Family = family(Opts),
    Init = #{addrs => [], port => 0, type => seqpacket, opts => #{}},
    try lists:foldl(fun(Opt, Acc) -> parse_opt(Opt, Family, Acc) end, Init, Opts) of
        #{addrs := Addrs, port := Port, type := Type, opts := SockOpts} ->
            Bound =
                case Addrs of
                    [] -> [any_addr(Family)];
                    _ -> dedup(lists:reverse(Addrs))
                end,
            {ok, Family, Bound, Port, Type, SockOpts}
    catch
        throw:badarg -> error
    end.

%% As inet:sctp_module/1, an IPv6 local address implies inet6.
family(Opts) ->
    lists:foldl(
        fun
            (inet, _) -> inet;
            (inet6, _) -> inet6;
            ({sctp_module, inet_sctp}, _) -> inet;
            ({sctp_module, inet6_sctp}, _) -> inet6;
            ({K, Addr}, _) when (K =:= ip orelse K =:= ifaddr), tuple_size(Addr) =:= 8 -> inet6;
            ({ifaddr, #{family := inet6}}, _) -> inet6;
            (_, Family) -> Family
        end,
        inet,
        Opts
    ).

parse_opt({ifaddr, #{addr := Addr} = SockAddr}, Family, Acc) ->
    Acc1 =
        case maps:find(port, SockAddr) of
            {ok, Port} when is_integer(Port) -> Acc#{port := Port};
            _ -> Acc
        end,
    add_addr(Addr, Family, Acc1);
parse_opt({K, Addr}, Family, Acc) when K =:= ip; K =:= ifaddr ->
    add_addr(Addr, Family, Acc);
parse_opt({port, Port}, _Family, Acc) when is_integer(Port), Port >= 0, Port =< 65535 ->
    Acc#{port := Port};
parse_opt({type, Type}, _Family, Acc) when Type =:= seqpacket; Type =:= stream ->
    Acc#{type := Type};
parse_opt(binary, _Family, Acc) ->
    put_opt(mode, binary, Acc);
parse_opt(list, _Family, Acc) ->
    put_opt(mode, list, Acc);
parse_opt(Family, _Family, Acc) when Family =:= inet; Family =:= inet6 ->
    Acc;
parse_opt({Ignored, _}, _Family, Acc) when Ignored =:= sctp_module; Ignored =:= netns ->
    Acc;
parse_opt({active, Active}, _Family, Acc) when
    Active =:= true;
    Active =:= false;
    Active =:= once;
    is_integer(Active), Active >= -32768, Active =< 32767
->
    put_opt(active, Active, Acc);
parse_opt({mode, Mode}, _Family, Acc) when Mode =:= binary; Mode =:= list ->
    put_opt(mode, Mode, Acc);
parse_opt({Name, Value}, _Family, Acc) when is_atom(Name) ->
    case esock_tcp_opts:valid(Name, Value) of
        true -> put_opt(Name, Value, Acc);
        false -> throw(badarg)
    end;
parse_opt(_Opt, _Family, _Acc) ->
    throw(badarg).

put_opt(Name, Value, #{opts := Opts} = Acc) ->
    Merged =
        case maps:find(Name, Opts) of
            {ok, Old} -> esock_tcp_opts:merge(Old, Value);
            error -> Value
        end,
    Acc#{opts := maps:put(Name, Merged, Opts)}.

add_addr(any, Family, Acc) ->
    add_addr(any_addr(Family), Family, Acc);
add_addr(loopback, inet, Acc) ->
    add_addr({127, 0, 0, 1}, inet, Acc);
add_addr(loopback, inet6, Acc) ->
    add_addr({0, 0, 0, 0, 0, 0, 0, 1}, inet6, Acc);
add_addr(Addr, _Family, #{addrs := Addrs} = Acc) when is_tuple(Addr) ->
    Acc#{addrs := [Addr | Addrs]};
add_addr(_Addr, _Family, _Acc) ->
    throw(badarg).

any_addr(inet) -> {0, 0, 0, 0};
any_addr(inet6) -> {0, 0, 0, 0, 0, 0, 0, 0}.

dedup([]) -> [];
dedup([X | Xs]) -> [X | dedup([Y || Y <- Xs, Y =/= X])].
