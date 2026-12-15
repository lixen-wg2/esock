-module(esock_gen_sctp).

-moduledoc """
`gen_sctp` for kernel SCTP sockets and for SCTP emulated over TCP.

`open/0,1,2` open a socket of the default backend of the `esock`
application environment: a kernel SCTP socket with `gen_sctp`, or with
`tcp` an `esock_tcp` socket that emulates SCTP over TCP, for hosts without
kernel SCTP. The other functions take a socket of either kind.

`getopts/2`, `peernames/1,2` and `socknames/1,2` cover the `inet` functions
that do not dispatch emulated sockets.

```erlang
%% In sys.config, or as -esock default_backend tcp on the command line.
{esock, [{default_backend, tcp}]}
```
""".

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
    controlling_process/2,
    error_string/1,
    getopts/2,
    peernames/1,
    peernames/2,
    socknames/1,
    socknames/2,
    default_backend/0,
    emulated/0
]).

-export_type([socket/0]).

-type socket() :: gen_sctp:sctp_socket() | esock_tcp:socket().

-doc "Open a socket of the default backend.".
open() ->
    (open_module()):open().

-doc "Open a socket of the default backend.".
open(PortOrOpts) ->
    (open_module()):open(PortOrOpts).

-doc "Open a socket of the default backend.".
open(Port, Opts) ->
    (open_module()):open(Port, Opts).

close(S) ->
    (module(S)):close(S).

listen(S, IsServer) ->
    (module(S)):listen(S, IsServer).

peeloff(S, Assoc) ->
    (module(S)):peeloff(S, Assoc).

connect(S, SockAddr, Opts) ->
    (module(S)):connect(S, SockAddr, Opts).

connect(S, Addr, Port, Opts) ->
    (module(S)):connect(S, Addr, Port, Opts).

connect(S, Addr, Port, Opts, Timeout) ->
    (module(S)):connect(S, Addr, Port, Opts, Timeout).

connect_init(S, SockAddr, Opts) ->
    (module(S)):connect_init(S, SockAddr, Opts).

connect_init(S, Addr, Port, Opts) ->
    (module(S)):connect_init(S, Addr, Port, Opts).

connect_init(S, Addr, Port, Opts, Timeout) ->
    (module(S)):connect_init(S, Addr, Port, Opts, Timeout).

connectx_init(S, SockAddrs, Opts) ->
    (module(S)):connectx_init(S, SockAddrs, Opts).

connectx_init(S, Addrs, Port, Opts) ->
    (module(S)):connectx_init(S, Addrs, Port, Opts).

connectx_init(S, Addrs, Port, Opts, Timeout) ->
    (module(S)):connectx_init(S, Addrs, Port, Opts, Timeout).

eof(S, Assoc) ->
    (module(S)):eof(S, Assoc).

abort(S, Assoc) ->
    (module(S)):abort(S, Assoc).

send(S, SndRcvInfo, Data) ->
    (module(S)):send(S, SndRcvInfo, Data).

send(S, Assoc, Stream, Data) ->
    (module(S)):send(S, Assoc, Stream, Data).

recv(S) ->
    recv(S, infinity).

%% A kernel socket is read directly, as gen_sctp:recv/2 does after looking
%% up the socket's module, which this module already knows.
recv(S, Timeout) when is_port(S) ->
    prim_inet:recvfrom(S, 0, Timeout);
recv(S, Timeout) ->
    (module(S)):recv(S, Timeout).

controlling_process(S, Pid) ->
    (module(S)):controlling_process(S, Pid).

error_string(Error) ->
    gen_sctp:error_string(Error).

-doc "As `inet:getopts/2`, but for the SCTP options too.".
getopts(S, Opts) when is_port(S) ->
    prim_inet:getopts(S, Opts);
getopts(S, Opts) ->
    (module(S)):getopts(S, Opts).

peernames(S) when is_port(S) ->
    inet:peernames(S);
peernames(S) ->
    (module(S)):peernames(S).

peernames(S, Assoc) when is_port(S) ->
    inet:peernames(S, Assoc);
peernames(S, Assoc) ->
    (module(S)):peernames(S, Assoc).

socknames(S) when is_port(S) ->
    inet:socknames(S);
socknames(S) ->
    (module(S)):socknames(S).

socknames(S, Assoc) when is_port(S) ->
    inet:socknames(S, Assoc);
socknames(S, Assoc) ->
    (module(S)):socknames(S, Assoc).

-doc "The backend that sockets use unless they ask for another.".
-spec default_backend() -> gen_sctp | socket | tcp.
default_backend() ->
    case application:get_env(esock, default_backend) of
        {ok, Backend} -> Backend;
        undefined -> command_line_backend()
    end.

%% The application environment is only there once esock is loaded. Loading
%% it here would call the application controller, which deadlocks when the
%% caller is a config_change/3 callback that the controller runs.
command_line_backend() ->
    case init:get_argument(esock) of
        {ok, Args} ->
            case [Value || ["default_backend", Value] <- Args] of
                [] -> gen_sctp;
                Values -> backend(lists:last(Values))
            end;
        error ->
            gen_sctp
    end.

backend("tcp") -> tcp;
backend("socket") -> socket;
backend(_) -> gen_sctp.

-doc "Whether SCTP is emulated over TCP rather than provided by the kernel.".
-spec emulated() -> boolean().
emulated() ->
    default_backend() =:= tcp.

open_module() ->
    case default_backend() of
        tcp -> esock_tcp;
        _ -> gen_sctp
    end.

module(S) when is_port(S) ->
    gen_sctp;
module({'$inet', Module, _}) when is_atom(Module) ->
    Module.
