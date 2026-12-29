-module(esock_gen_tcp).

-moduledoc false.

%% The TCP side of a shared socket: its listening sockets, the processes
%% that accept connections on them and the processes that make its outgoing
%% connections.
%%
%% A TCP socket binds one local address, so a shared socket listens on one
%% socket per local address, all on one port. The listening sockets belong
%% to the esock_socket process, which opens them when a lease first
%% listens, so a socket that only makes outgoing connections does not
%% listen. gen_tcp:accept/1 and gen_tcp:connect/3 block, so each listening
%% socket has an acceptor and each outgoing connection a connector, both
%% linked to the esock_socket process.
%%
%% Outgoing connections are made from the port of the socket, as SCTP
%% associations are, so that a peer can know that port in advance.
%%
%% An acceptor hands each connection to the esock_socket process, which
%% routes it as it routes an SCTP association. Connections are passive, so
%% nothing is read from one before its owner takes it.
%%
%% A connector keeps its connection until the esock_socket process tells it
%% who gets it, and then hands the connection over and tells the owner. A
%% connector that is killed because its connect was cancelled takes its
%% connection with it, so a connection never ends up with a process that
%% does not know about it. Until the handover a close resets the
%% connection, which leaves no TIME_WAIT behind, so a new attempt from the
%% same port to the same peer can start at once.

-export([
    new/0,
    listen/4,
    close/1,
    member/2,
    peer_info/1,
    connect/5,
    hand_over/4,
    drop/1,
    reset/1
]).

-export_type([listener/0]).

-record(listener, {
    sockets = [] :: [gen_tcp:socket()],
    acceptors = [] :: [pid()]
}).

-type listener() :: #listener{}.

-define(BACKLOG, 128).
%% How long an acceptor waits after a failed accept, such as one that ran
%% out of file descriptors, before it accepts again.
-define(ACCEPT_RETRY, 10).

%% A listener with no listening sockets yet.
-spec new() -> listener().
new() ->
    #listener{}.

%% Listens on each local address, all on one port, and starts an acceptor
%% for each listening socket, unless the listener listens already. An
%% acceptor sends the caller `{esock_gen_tcp, accepted, Socket}` for each
%% connection, which the caller then owns.
-spec listen(
    listener(), nonempty_list(inet:ip_address()), inet:port_number(), [esock:socket_option()]
) ->
    {ok, listener(), inet:port_number()} | {error, term()}.
listen(#listener{sockets = []}, [First | _] = LocalAddrs, LocalPort, Options) ->
    SocketOptions = reuse_port(LocalPort) ++ Options,
    case listen_sockets(family(First), LocalAddrs, LocalPort, SocketOptions, []) of
        {ok, Sockets, Port} ->
            Parent = self(),
            Acceptors = [
                proc_lib:spawn_link(fun() -> accept_loop(Parent, Socket) end)
             || Socket <- Sockets
            ],
            {ok, #listener{sockets = Sockets, acceptors = Acceptors}, Port};
        {error, _} = Error ->
            Error
    end;
listen(Listener, _LocalAddrs, LocalPort, _Options) ->
    {ok, Listener, LocalPort}.

%% Closes the listening sockets, which stops their acceptors, or resets a
%% connection that no owner has taken.
-spec close(listener() | gen_tcp:socket()) -> ok.
close(#listener{sockets = Sockets}) ->
    lists:foreach(fun gen_tcp:close/1, Sockets);
close(Socket) ->
    reset(Socket).

%% Whether a process or port that exited belongs to the listener.
-spec member(pid() | port(), listener()) -> boolean().
member(Id, #listener{sockets = Sockets, acceptors = Acceptors}) ->
    lists:member(Id, Acceptors) orelse lists:member(Id, Sockets).

%% A TCP connection has one address at each end and no streams.
-spec peer_info(gen_tcp:socket()) -> {ok, esock:peer_info()} | {error, term()}.
peer_info(Socket) ->
    case {inet:sockname(Socket), inet:peername(Socket)} of
        {{ok, {LocalAddr, LocalPort}}, {ok, {RemoteAddr, RemotePort}}} ->
            {ok, #{
                local_addrs => [LocalAddr],
                local_port => LocalPort,
                remote_addrs => [RemoteAddr],
                remote_port => RemotePort
            }};
        {{error, _} = Error, _} ->
            Error;
        {_, {error, _} = Error} ->
            Error
    end.

%% Starts a connector, which connects from the local address and port, or
%% from a port the kernel picks when the port is 0. It sends the caller
%% `{esock_gen_tcp, connected, Connector, Socket}` and then waits for
%% hand_over/4 or drop/1, or it sends
%% `{esock_gen_tcp, connect_failed, Connector, Reason}`.
-spec connect(
    inet:ip_address(),
    inet:port_number(),
    inet:ip_address(),
    inet:port_number(),
    [esock:socket_option()]
) -> pid().
connect(LocalAddr, LocalPort, RemoteAddr, RemotePort, Options) ->
    Parent = self(),
    SocketOptions = [Option || Option <- Options, not is_listen_option(Option)],
    ConnectOptions =
        [
            family(LocalAddr),
            binary,
            {active, false},
            {ip, LocalAddr},
            {port, LocalPort},
            {reuseaddr, true}
            | reuse_port(LocalPort) ++ SocketOptions
        ] ++ [{linger, {true, 0}}],
    Linger = linger(SocketOptions),
    proc_lib:spawn_link(fun() ->
        connector(Parent, RemoteAddr, RemotePort, ConnectOptions, Linger)
    end).

%% Has a connector hand its connection to Owner and then send Owner
%% `{esock, Ref, Connected}`, or `{esock, Ref, {error, {handoff, Reason}}}`
%% when it cannot.
-spec hand_over(pid(), pid(), reference(), term()) -> ok.
hand_over(Connector, Owner, Ref, Connected) ->
    Connector ! {?MODULE, hand_over, Owner, Ref, Connected},
    ok.

%% Has a connector reset its connection.
-spec drop(pid()) -> ok.
drop(Connector) ->
    Connector ! {?MODULE, drop},
    ok.

%% Closes a connection whose peer was never served with a reset, so that
%% the peer learns at once and no TIME_WAIT is left behind.
-spec reset(gen_tcp:socket()) -> ok.
reset(Socket) ->
    _ = inet:setopts(Socket, [{linger, {true, 0}}]),
    ok = gen_tcp:close(Socket).

listen_sockets(_Family, [], Port, _Options, Sockets) ->
    {ok, lists:reverse(Sockets), Port};
listen_sockets(Family, [Addr | Rest], Port, Options, Sockets) ->
    ListenOptions = [
        Family,
        binary,
        {active, false},
        {ip, Addr},
        {backlog, ?BACKLOG},
        {reuseaddr, true}
        | Options
    ],
    case listen_socket(Port, ListenOptions) of
        {ok, Socket} ->
            {ok, ActualPort} = inet:port(Socket),
            listen_sockets(Family, Rest, ActualPort, Options, [Socket | Sockets]);
        {error, _} = Error ->
            lists:foreach(fun gen_tcp:close/1, Sockets),
            Error
    end.

%% gen_tcp exits on an option it does not know, where gen_sctp returns an
%% error, so that both report an invalid option the same way.
listen_socket(Port, Options) ->
    try
        gen_tcp:listen(Port, Options)
    catch
        exit:Reason -> {error, Reason}
    end.

accept_loop(Parent, Listening) ->
    case gen_tcp:accept(Listening) of
        {ok, Socket} ->
            case gen_tcp:controlling_process(Socket, Parent) of
                ok -> Parent ! {?MODULE, accepted, Socket};
                {error, _} -> reset(Socket)
            end,
            accept_loop(Parent, Listening);
        {error, closed} ->
            ok;
        {error, _} ->
            timer:sleep(?ACCEPT_RETRY),
            accept_loop(Parent, Listening)
    end.

connector(Parent, RemoteAddr, RemotePort, Options, Linger) ->
    Monitor = erlang:monitor(process, Parent),
    case connect_socket(RemoteAddr, RemotePort, Options) of
        {ok, Socket} ->
            Parent ! {?MODULE, connected, self(), Socket},
            receive
                {?MODULE, hand_over, Owner, Ref, Connected} ->
                    case hand_over_socket(Socket, Linger, Owner) of
                        ok ->
                            Owner ! {esock, Ref, Connected};
                        {error, Reason} ->
                            ok = reset(Socket),
                            Owner ! {esock, Ref, {error, {handoff, Reason}}}
                    end;
                {?MODULE, drop} ->
                    reset(Socket);
                {'DOWN', Monitor, process, Parent, _Reason} ->
                    reset(Socket)
            end;
        {error, Reason} ->
            Parent ! {?MODULE, connect_failed, self(), Reason}
    end.

connect_socket(RemoteAddr, RemotePort, Options) ->
    try
        gen_tcp:connect(RemoteAddr, RemotePort, Options)
    catch
        exit:Reason -> {error, Reason}
    end.

hand_over_socket(Socket, Linger, Owner) ->
    case inet:setopts(Socket, [{linger, Linger}]) of
        ok -> gen_tcp:controlling_process(Socket, Owner);
        {error, _} = Error -> Error
    end.

%% The options of the listening sockets also apply to outgoing connections,
%% except the one that only a listening socket has.
is_listen_option({backlog, _}) -> true;
is_listen_option(_Option) -> false.

%% With SO_REUSEPORT on its listening sockets and its connections, a socket
%% with a fixed port can connect from the port it listens on, as an SCTP
%% socket does. SO_REUSEADDR, which both always have, lets connections to
%% different peers share the port.
reuse_port(0) -> [];
reuse_port(_Port) -> [{reuseport, true}].

%% The linger option that a connection gets when its owner takes it.
linger(Options) ->
    case [Linger || {linger, Linger} <- Options] of
        [] -> {false, 0};
        Lingers -> lists:last(Lingers)
    end.

family(Address) when tuple_size(Address) =:= 4 -> inet;
family(_Address) -> inet6.
