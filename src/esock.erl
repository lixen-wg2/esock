-module(esock).

-moduledoc """
Shared SCTP and TCP sockets with peer routing and direct association ownership.

A socket is shared by callers that use the same protocol, local address set
and port. Incoming associations and TCP connections are matched once against
registered peers. After one is accepted, its own socket, the peeled-off SCTP
socket or the TCP connection, is controlled directly by its owner; payload
does not pass through the shared socket process.
""".

-include("esock.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-export([
    open/1,
    release/1,
    listen/2,
    socknames/1,
    socket_id/1,
    register_peer/2,
    unregister_peer/2,
    connect/2,
    cancel_connect/2,
    accept/3,
    accept/4,
    activate/2,
    setopts/2,
    send/2,
    send/3,
    send/5,
    close/1,
    association_info/1,
    decode/2,
    decode_sctp/2
]).

-export_type([
    address/0,
    remote_address/0,
    port_number/0,
    socket_ref/0,
    association/0,
    socket_option/0,
    active_mode/0,
    socket_options/0,
    peer_options/0,
    connect_options/0,
    send_options/0,
    peer_info/0,
    association_info/0,
    message_metadata/0,
    decoded_message/0,
    decoded_sctp_message/0
]).

-type address() :: inet:ip_address() | loopback | any.
%% A peer's own address, so never the unspecified address.
-type remote_address() :: inet:ip_address() | loopback.
-type port_number() :: inet:port_number().
-opaque socket_ref() :: #esock_socket_ref{}.
-opaque association() :: esock_assoc().

-type active_mode() :: false | true | once | pos_integer().
%% The socket backend implements positive active counts without inet's limit.
-type socket_option() :: gen_sctp:option() | gen_tcp:option() | {active, active_mode()}.

-type socket_options() :: #{
    protocol => sctp | tcp,
    backend => gen_sctp | socket | tcp | gen_tcp,
    local_addrs => [address()],
    local_port => port_number(),
    socket_options => [socket_option()],
    pending_timeout => pos_integer() | infinity,
    max_pending => pos_integer() | infinity,
    start_listening => boolean(),
    reject_unmatched => boolean(),
    stop_linger => non_neg_integer()
}.

-type peer_options() :: #{
    remote_addrs => [remote_address()] | any,
    remote_port => port_number() | any,
    acceptor => pid()
}.

-type connect_options() :: #{
    remote_addrs := [remote_address()],
    remote_port := port_number(),
    owner => pid(),
    connect_options => [socket_option()]
}.

-type send_options() :: #{
    stream => non_neg_integer(),
    ppid => non_neg_integer(),
    context => non_neg_integer(),
    timetolive => non_neg_integer(),
    flags => [atom()]
}.

-type peer_info() :: sctp_peer_info() | tcp_peer_info().

-type sctp_peer_info() :: #{
    local_addrs := [inet:ip_address()],
    local_port := port_number(),
    remote_addrs := [inet:ip_address()],
    remote_port := port_number(),
    inbound_streams := non_neg_integer(),
    outbound_streams := non_neg_integer()
}.

%% A TCP connection has one address at each end and no streams.
-type tcp_peer_info() :: #{
    local_addrs := [inet:ip_address()],
    local_port := port_number(),
    remote_addrs := [inet:ip_address()],
    remote_port := port_number()
}.

-type association_info(Backend, Socket, AssocId) :: #{
    backend := Backend,
    assoc_id := AssocId,
    socket := Socket,
    local_addrs := [inet:ip_address()],
    local_port := port_number(),
    remote_addrs := [inet:ip_address()],
    remote_port := port_number(),
    inbound_streams := non_neg_integer(),
    outbound_streams := non_neg_integer()
}.

-type association_info() ::
    association_info(gen_sctp, esock_gen_sctp:socket(), gen_sctp:assoc_id())
    | association_info(socket, socket:socket(), integer())
    | tcp_association_info().

-type tcp_association_info() :: #{
    backend := gen_tcp,
    socket := gen_tcp:socket(),
    local_addrs := [inet:ip_address()],
    local_port := port_number(),
    remote_addrs := [inet:ip_address()],
    remote_port := port_number()
}.

-type message_metadata() :: sctp_message_metadata() | tcp_message_metadata().

-type sctp_message_metadata() :: #{
    remote_addr := inet:ip_address() | undefined,
    remote_port := port_number(),
    stream := non_neg_integer(),
    ppid := non_neg_integer(),
    context := non_neg_integer(),
    flags := [atom()],
    assoc_id := gen_sctp:assoc_id()
}.

-type tcp_message_metadata() :: #{
    remote_addr := inet:ip_address(),
    remote_port := port_number()
}.

-type decoded_message() ::
    {data, message_metadata(), binary()}
    | {event, term()}.

-type decoded_sctp_message() ::
    {data, inet:ip_address() | undefined, port_number(), #sctp_sndrcvinfo{}, binary()}
    | {event, term()}.

-doc """
Acquire a shared SCTP or TCP socket.

Calls using the same protocol, non-zero local port and normalized local
address set return leases on the same socket. Port zero always creates a new
socket.
""".
-spec open(socket_options()) -> {ok, socket_ref()} | {error, term()}.
open(Options) ->
    esock_registry:acquire(Options, self()).

-doc """
Release this caller's lease on a shared socket.

A socket whose last lease is released stays open for its `stop_linger`, in
milliseconds, so that a lease taken in that time gets the same socket. With
`stop_linger => 0` it stops at once.
""".
-spec release(socket_ref()) -> ok | {error, term()}.
release(#esock_socket_ref{pid = Pid, lease = Lease}) ->
    esock_socket:release(Pid, Lease).

-doc """
Set whether this lease accepts incoming SCTP associations or TCP connections.

A TCP socket opens its listening sockets the first time one of its leases
listens, and then keeps them and its port until it stops.
""".
-spec listen(socket_ref(), boolean()) -> ok | {error, term()}.
listen(#esock_socket_ref{pid = Pid, lease = Lease}, Enabled) when is_boolean(Enabled) ->
    esock_socket:listen(Pid, Lease, Enabled);
listen(#esock_socket_ref{}, Enabled) ->
    {error, {invalid_listen_state, Enabled}}.

-doc "Return all local addresses and their common port.".
-spec socknames(socket_ref()) -> {ok, {[inet:ip_address()], port_number()}} | {error, term()}.
socknames(#esock_socket_ref{pid = Pid}) ->
    esock_socket:socknames(Pid).

-doc "Return the identity of the shared socket process.".
-spec socket_id(socket_ref()) -> pid().
socket_id(#esock_socket_ref{pid = Pid}) ->
    Pid.

-doc """
Register an acceptor for a remote peer.

The acceptor receives
`{esock, PeerRef, {association, SocketRef, PendingRef, PeerInfo}}`.
Registration is one-shot and is consumed by the next matching association.
""".
-spec register_peer(socket_ref(), peer_options()) ->
    {ok, reference()} | {error, term()}.
register_peer(#esock_socket_ref{pid = Pid, lease = Lease}, Options) ->
    esock_socket:register_peer(Pid, Lease, Options, self()).

-doc "Remove a peer registration that has not yet been matched.".
-spec unregister_peer(socket_ref(), reference()) -> ok | {error, term()}.
unregister_peer(#esock_socket_ref{pid = Pid, lease = Lease}, PeerRef) ->
    esock_socket:unregister_peer(Pid, Lease, PeerRef).

-doc """
Start an asynchronous outgoing association or TCP connection.

It is made from the socket's port, so a peer can know that port in advance. A
TCP connection uses the lowest of the socket's local addresses, and a port the
kernel picks when the socket's port is 0.
""".
-spec connect(socket_ref(), connect_options()) -> {ok, reference()} | {error, term()}.
connect(#esock_socket_ref{pid = Pid, lease = Lease}, Options) ->
    esock_socket:connect(Pid, Lease, Options, self()).

-doc "Cancel an outgoing connection attempt.".
-spec cancel_connect(socket_ref(), reference()) -> ok | {error, term()}.
cancel_connect(#esock_socket_ref{pid = Pid, lease = Lease}, ConnectRef) ->
    esock_socket:cancel_connect(Pid, Lease, ConnectRef).

-doc "Transfer a pending association to an owner process.".
-spec accept(socket_ref(), reference(), pid()) ->
    {ok, association()} | {error, term()}.
accept(Socket, PendingRef, Owner) ->
    accept(Socket, PendingRef, Owner, []).

-doc """
Transfer a pending association and set passive options before handoff.

The new owner must call `activate/2` after handoff to enable active delivery.
An `active` option is rejected because it cannot be applied before the owner
controls the socket. The other options esock reserves are rejected as well,
and a rejected call leaves the association pending.
""".
-spec accept(socket_ref(), reference(), pid(), [socket_option()]) ->
    {ok, association()} | {error, term()}.
accept(#esock_socket_ref{pid = Pid, lease = Lease}, PendingRef, Owner, Options) when
    is_pid(Owner), ?IS_PROPER_LIST(Options)
->
    case esock_socket:valid_socket_options(Options) of
        true ->
            esock_socket:accept(Pid, Lease, PendingRef, Owner, Options);
        false ->
            {error,
                {invalid_accept_options, #{
                    pending_ref => PendingRef,
                    owner => Owner,
                    options => Options
                }}}
    end;
accept(#esock_socket_ref{}, PendingRef, Owner, Options) ->
    {error,
        {invalid_accept_options, #{
            pending_ref => PendingRef,
            owner => Owner,
            options => Options
        }}}.

-doc "Configure active delivery on an association owned by the caller.".
-spec activate(association(), active_mode()) -> ok | {error, term()}.
activate(Assoc, Active) ->
    set_association_options(Assoc, [{active, Active}]).

-doc """
Set options on a peeled association socket.

The options esock reserves are rejected, except `active`.
""".
-spec setopts(association(), [socket_option()]) -> ok | {error, term()}.
setopts(#esock_assoc_ref{} = Assoc, Options) when ?IS_PROPER_LIST(Options) ->
    case esock_socket:valid_socket_options(proplists:delete(active, Options)) of
        true -> set_association_options(Assoc, Options);
        false -> {error, {invalid_socket_options, Options}}
    end;
setopts(#esock_assoc_ref{}, Options) ->
    {error, {invalid_socket_options, Options}}.

set_association_options(#esock_assoc_ref{backend = gen_sctp, socket = Socket}, Options) ->
    inet:setopts(Socket, Options);
set_association_options(
    #esock_assoc_ref{backend = socket, socket = Socket, assoc_id = AssocId}, Options
) ->
    esock_socket_api:association_setopts(Socket, AssocId, Options);
set_association_options(#esock_assoc_ref{backend = gen_tcp, socket = Socket}, Options) ->
    inet:setopts(Socket, Options).

-doc "Send on stream zero using the association's default send parameters.".
-spec send(association(), binary()) -> ok | {error, term()}.
send(Assoc, Data) when is_binary(Data) ->
    #esock_assoc_ref{backend = Backend, socket = Socket, assoc_id = AssocId} = Assoc,
    case Backend of
        gen_sctp -> esock_gen_sctp:send(Socket, AssocId, 0, Data);
        socket -> esock_socket_api:send(Socket, AssocId, Data);
        gen_tcp -> gen_tcp:send(Socket, Data)
    end.

-doc """
Send SCTP data with per-message metadata.

Returns `{error, enotsup}` for a TCP connection, which has no streams or PPIDs.
""".
-spec send(association(), send_options(), binary()) -> ok | {error, term()}.
send(#esock_assoc_ref{backend = gen_tcp}, Options, Data) when is_map(Options), is_binary(Data) ->
    {error, enotsup};
send(#esock_assoc_ref{backend = Backend, socket = Socket, assoc_id = AssocId}, Options, Data) when
    is_map(Options), is_binary(Data)
->
    Stream = maps:get(stream, Options, 0),
    PPID = maps:get(ppid, Options, 0),
    Context = maps:get(context, Options, 0),
    TimeToLive = maps:get(timetolive, Options, 0),
    Flags = maps:get(flags, Options, []),
    case Backend of
        gen_sctp ->
            Info = #sctp_sndrcvinfo{
                assoc_id = AssocId,
                stream = Stream,
                ppid = PPID,
                context = Context,
                timetolive = TimeToLive,
                flags = Flags
            },
            esock_gen_sctp:send(Socket, Info, Data);
        socket ->
            esock_socket_api:send(
                Socket, AssocId, Stream, PPID, Context, TimeToLive, Flags, Data
            )
    end.

-doc """
Send SCTP data with the common stream, PPID, and flags metadata.

Returns `{error, enotsup}` for a TCP connection, which has no streams or PPIDs.
""".
-spec send(
    association(),
    non_neg_integer(),
    non_neg_integer(),
    [atom()],
    binary()
) -> ok | {error, term()}.
send(#esock_assoc_ref{backend = gen_tcp}, _Stream, _PPID, _Flags, Data) when is_binary(Data) ->
    {error, enotsup};
send(
    #esock_assoc_ref{backend = Backend, socket = Socket, assoc_id = AssocId},
    Stream,
    PPID,
    Flags,
    Data
) when
    is_binary(Data)
->
    case Backend of
        gen_sctp ->
            Info = #sctp_sndrcvinfo{
                assoc_id = AssocId,
                stream = Stream,
                ppid = PPID,
                flags = Flags
            },
            esock_gen_sctp:send(Socket, Info, Data);
        socket ->
            esock_socket_api:send(Socket, AssocId, Stream, PPID, 0, 0, Flags, Data)
    end.

-doc "Close a peeled association or a TCP connection.".
-spec close(association()) -> ok | {error, term()}.
close(#esock_assoc_ref{backend = gen_sctp, socket = Socket}) ->
    esock_gen_sctp:close(Socket);
close(#esock_assoc_ref{backend = socket, socket = Socket}) ->
    esock_socket_api:close(Socket);
close(#esock_assoc_ref{backend = gen_tcp, socket = Socket}) ->
    gen_tcp:close(Socket).

-doc """
Return association metadata and the peeled socket.

For a TCP connection the socket is the connection, and there is no
association id or stream count.
""".
-spec association_info(association()) -> association_info().
association_info(#esock_assoc_ref{backend = gen_tcp} = Assoc) ->
    #{
        backend => gen_tcp,
        socket => Assoc#esock_assoc_ref.socket,
        local_addrs => Assoc#esock_assoc_ref.local_addrs,
        local_port => Assoc#esock_assoc_ref.local_port,
        remote_addrs => Assoc#esock_assoc_ref.remote_addrs,
        remote_port => Assoc#esock_assoc_ref.remote_port
    };
association_info(#esock_assoc_ref{} = Assoc) ->
    #{
        backend => Assoc#esock_assoc_ref.backend,
        socket => Assoc#esock_assoc_ref.socket,
        assoc_id => Assoc#esock_assoc_ref.assoc_id,
        local_addrs => Assoc#esock_assoc_ref.local_addrs,
        local_port => Assoc#esock_assoc_ref.local_port,
        remote_addrs => Assoc#esock_assoc_ref.remote_addrs,
        remote_port => Assoc#esock_assoc_ref.remote_port,
        inbound_streams => Assoc#esock_assoc_ref.inbound_streams,
        outbound_streams => Assoc#esock_assoc_ref.outbound_streams
    }.

-doc """
Decode a raw active-mode message for an association or a TCP connection.

For a TCP connection, `{tcp_closed, Socket}` decodes to `{event, closed}`
and `{tcp_error, Socket, Reason}` to `{event, {error, Reason}}`.
""".
-spec decode(association(), term()) -> {ok, decoded_message()} | ignore.
decode(#esock_assoc_ref{backend = gen_tcp, socket = Socket} = Assoc, Message) ->
    decode_tcp(Assoc, Socket, Message);
decode(Assoc, Message) ->
    case decode_sctp(Assoc, Message) of
        {ok, {data, RemoteAddr, RemotePort, Info, Data}} ->
            decode_data(RemoteAddr, RemotePort, Info, Data);
        Other ->
            Other
    end.

decode_tcp(Assoc, Socket, {tcp, Socket, Data}) when is_binary(Data) ->
    Metadata = #{
        remote_addr => hd(Assoc#esock_assoc_ref.remote_addrs),
        remote_port => Assoc#esock_assoc_ref.remote_port
    },
    {ok, {data, Metadata, Data}};
decode_tcp(_Assoc, Socket, {tcp_closed, Socket}) ->
    {ok, {event, closed}};
decode_tcp(_Assoc, Socket, {tcp_error, Socket, Reason}) ->
    {ok, {event, {error, Reason}}};
decode_tcp(_Assoc, _Socket, _Message) ->
    ignore.

decode_data(RemoteAddr, RemotePort, Info, Data) ->
    Metadata = #{
        remote_addr => RemoteAddr,
        remote_port => RemotePort,
        stream => Info#sctp_sndrcvinfo.stream,
        ppid => Info#sctp_sndrcvinfo.ppid,
        context => Info#sctp_sndrcvinfo.context,
        flags => Info#sctp_sndrcvinfo.flags,
        assoc_id => Info#sctp_sndrcvinfo.assoc_id
    },
    {ok, {data, Metadata, Data}}.

-doc "Decode an active-mode SCTP message without allocating a metadata map.".
-spec decode_sctp(association(), term()) -> {ok, decoded_sctp_message()} | ignore.
decode_sctp(
    #esock_assoc_ref{backend = gen_sctp, socket = Socket},
    {sctp, Socket, RemoteAddr, RemotePort, {[#sctp_sndrcvinfo{} = Info], Data}}
) when is_binary(Data) ->
    {ok, {data, RemoteAddr, RemotePort, Info, Data}};
decode_sctp(
    #esock_assoc_ref{backend = gen_sctp, socket = Socket},
    {sctp, Socket, _RemoteAddr, _RemotePort, {_Ancillary, Event}}
) ->
    {ok, {event, Event}};
decode_sctp(
    #esock_assoc_ref{backend = gen_sctp, socket = Socket},
    {sctp, Socket, _RemoteAddr, _RemotePort, Event}
) ->
    {ok, {event, Event}};
decode_sctp(
    #esock_assoc_ref{backend = socket, socket = Socket, assoc_id = AssocId},
    Message
) ->
    esock_socket_api:decode_sctp(Socket, AssocId, Message);
decode_sctp(_Assoc, _Message) ->
    ignore.
