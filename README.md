# esock

`esock` shares an SCTP listening socket between independent protocol users and
routes each new association by the remote address set and remote port.

The shared process only handles socket acquisition and association setup. As
soon as an association is accepted, its peeled SCTP socket is transferred to
the caller-selected owner process. Data does not pass through a central Erlang
process.

This is useful for telco systems where several logical peers must use the same
local address and port, while the remote peers use known source ports.

TCP listening sockets can be shared the same way, see [TCP](#tcp).

## Requirements

- Erlang/OTP 27 or later with `gen_sctp` support
- SCTP support in the operating system, for SCTP sockets

The default backend is `gen_sctp`. Erlang/OTP 29 or later can instead use the
experimental `socket` backend:

```erlang
{ok, Socket} = esock:open(#{
    backend => socket,
    local_addrs => [{127, 0, 0, 1}],
    local_port => 3868
}).
```

The backend is part of a shared socket's identity, so leases using different
backends never share a listener. The public association API and decoded SCTP
records are the same for both backends.

OTP 29.0.x has two SCTP socket-option limitations on Linux: its `socket` NIF
rejects the documented `rtoinfo` map and reports `peer_addr_params` as
unsupported. The `socket` backend accepts the corresponding `gen_sctp`
options for configuration compatibility but leaves those two settings at the
kernel defaults. Do not use it where custom RTO or heartbeat settings are a
deployment requirement.

The `gen_sctp`-specific `buffer` and `non_block_send` options are also
accepted for configuration compatibility but have no direct `socket` API
equivalent. Use `sndbuf` and `recbuf` when kernel buffer sizing is required.

The backend also avoids OTP's `select_read` optimization because OTP 29.0.x
drops SCTP ancillary metadata on that path. Active-N credit is implemented
with asynchronous `recvmsg` operations instead, preserving stream and PPID
metadata. The `socket` backend accepts positive Active-N values; the negative
counter adjustments supported by `gen_sctp` are not part of esock's portable
API.

`socket:recvmsg/5` returns at most one read buffer at a time and marks only
the last piece of a message with `eor`, so a message larger than that buffer
arrives in pieces. The backend joins them before delivering the message, and
a piece costs no Active-N credit, so credit counts whole messages on both
backends. If SCTP then reports that it has abandoned the message, or that the
association was lost or restarted, the held pieces are discarded instead of
being joined to the next message.

A message held in pieces is limited to 16 MiB. Exceeding that limit drops the
held pieces, stops active delivery and reports
`{socket_error, AssocId, {message_too_large, 16777216}}`. Close the association
after this error.

## Basic use

Start the application and acquire a listening socket:

```erlang
{ok, _} = application:ensure_all_started(esock),

{ok, Socket} = esock:open(#{
    local_addrs => [{127, 0, 0, 1}],
    local_port => 3868
}).
```

Calls with the same non-zero local address set and port acquire separate leases
on the same socket. Port `0` always creates a distinct socket.

esock manages active delivery, the payload mode, the local binding, the socket
type, and the SCTP event subscriptions itself, so `socket_options` cannot
contain `active`, `binary`, `list`, `mode`, `ip`, `ifaddr`, `port`, `type`, or
`sctp_events`. The same rule applies to `connect_options` and to the options
passed to `esock:accept/4`. `esock:setopts/2` accepts `active` and rejects the
rest.

By default the socket listens immediately. An endpoint that must reject SCTP
connections while disabled can start paused and control its lease explicitly:

```erlang
{ok, Socket} = esock:open(#{
    local_addrs => [{127, 0, 0, 1}],
    local_port => 3868,
    start_listening => false,
    reject_unmatched => true
}),
{ok, Peer} = esock:register_peer(Socket, PeerOptions),
ok = esock:listen(Socket, true),
ok = esock:listen(Socket, false),
ok = esock:unregister_peer(Socket, Peer).
```

The shared socket listens while at least one lease is enabled. `start_listening`
sets each lease's initial state and is deliberately excluded from the socket
compatibility check, so leases may choose different values.
`reject_unmatched => true` closes incoming associations with no registered
peer, regardless of which lease enabled listening. All leases on a shared
socket must agree on `reject_unmatched` and the other socket-wide options.

Unmatched incoming associations are retained only until `pending_timeout`, which
defaults to 10 seconds. The unmatched pending backlog is also capped by
`max_pending`, which defaults to 1024; associations above the cap are closed.
Set a higher limit only when the listener can tolerate the corresponding
file-descriptor and memory use. `pending_timeout => infinity` disables
time-based eviction of the unmatched backlog but does not disable the cap.
`max_pending => infinity` restores an unbounded pending backlog and should be
used only with an external admission or rate limit.

For example:

```erlang
{ok, Socket} = esock:open(#{
    local_addrs => [{127, 0, 0, 1}],
    local_port => 3868,
    pending_timeout => infinity,
    max_pending => 256
}).
```

Register a fixed peer before it connects:

```erlang
{ok, PeerRef} = esock:register_peer(Socket, #{
    remote_addrs => [{127, 0, 0, 2}],
    remote_port => 13868,
    acceptor => self()
}).
```

`remote_addrs` lists the peer's own addresses, so it cannot contain the
unspecified address (`any`, `{0, 0, 0, 0}`, or `{0, 0, 0, 0, 0, 0, 0, 0}`). Use
`remote_addrs => any` to accept the peer from any address. The same rule applies
to the `remote_addrs` of `esock:connect/2`.

The registration is one-shot. The acceptor receives a setup message for the
next matching association:

```erlang
receive
    {esock, PeerRef, {association, Socket, PendingRef, PeerInfo}} ->
        {ok, Association} = esock:accept(Socket, PendingRef, self()),
        ok = esock:activate(Association, once)
end.
```

The acceptor must call `esock:accept/3` within `pending_timeout` of the setup
message, or within 10 seconds when `pending_timeout` is `infinity`. The wait
starts when the setup message is sent, so a registration that collects an
association from the backlog gets the whole period. An association that is
not accepted in time is closed, and `esock:accept/3` then returns
`{error, not_found}`.

Active SCTP messages are delivered directly to the association owner. Decode
them without exposing the internal association representation:

```erlang
receive
    Message ->
        case esock:decode(Association, Message) of
            {ok, {data, Metadata, Payload}} ->
                io:format("stream=~p ppid=~p data=~p~n", [
                    maps:get(stream, Metadata),
                    maps:get(ppid, Metadata),
                    Payload
                ]),
                ok = esock:activate(Association, once);
            {ok, {event, Event}} ->
                io:format("SCTP event: ~p~n", [Event]);
            ignore ->
                ok
        end
end.
```

Code on a latency-sensitive data path can use `esock:decode_sctp/2` to receive
the native `#sctp_sndrcvinfo{}` record without allocating the metadata map used
by `esock:decode/2`.

Send and close the association:

```erlang
ok = esock:send(Association, #{stream => 1, ppid => 46}, Data),
ok = esock:close(Association).
```

The common stream, PPID, and flags fields also have an allocation-light send
form:

```erlang
ok = esock:send(Association, 1, 46, [], Data).
```

Release the listening socket lease when the user no longer needs to accept or
create associations:

```erlang
ok = esock:release(Socket).
```

The listening socket remains alive while another lease exists. Leases and peer
registrations are also removed automatically when their owner processes die.

When its last lease goes, the socket stays open for `stop_linger`
milliseconds, 1000 by default. An owner that restarts and opens it again
within that time gets the same socket, so its port is not closed in between.
`stop_linger => 0` stops the socket as soon as its last lease goes, so the
port can be opened again at once with other options. All leases on a socket
must agree on `stop_linger`, as on the other socket-wide options.

## Multiple peers on one local port

Distinct fixed remote ports can be registered on the same socket:

```erlang
{ok, PeerA} = esock:register_peer(Socket, #{
    remote_addrs => [{10, 0, 0, 20}],
    remote_port => 2905
}),
{ok, PeerB} = esock:register_peer(Socket, #{
    remote_addrs => [{10, 0, 0, 20}],
    remote_port => 2906
}).
```

Overlapping registrations are rejected. For example, a wildcard registration
cannot coexist with a fixed registration that it could also match.

That check compares *configured* address sets, while association routing
compares a configured set against the addresses a peer actually announces.
The two are not equivalent, so accepting a registration does not by itself
guarantee it can be served. Registrations for `[A]` and `[B]` on the same
remote port do not overlap, but one multihomed peer announcing both `A` and
`B` matches both of them.

When that happens esock closes the association and logs a warning naming
every registration that matched. It does not assign the association based on
registration order: handing a peer to one of two possible owners could route
its traffic to an unrelated endpoint. Register such a peer once, with all of
its addresses, rather than once per address.

## Outgoing associations

Outgoing setup is asynchronous:

```erlang
{ok, ConnectRef} = esock:connect(Socket, #{
    remote_addrs => [{10, 0, 0, 30}],
    remote_port => 3868,
    owner => self()
}),

receive
    {esock, ConnectRef, {connected, Association, PeerInfo}} ->
        ok = esock:activate(Association, once);
    {esock, ConnectRef, {error, Reason}} ->
        error(Reason)
end.
```

The association is made from the shared socket, so it uses the socket's local
addresses and port, and a peer can know them in advance.

The `connect_options` list uses the same reserved option rules as
`socket_options`: active delivery, payload mode, local binding, socket type,
and SCTP event subscriptions are managed by esock and cannot be overridden.

Canceling an outgoing setup permits a new attempt to the same endpoint. The
replacement gets its `ConnectRef` immediately. When the kernel has not assigned
an association ID yet, esock waits for the canceled attempt's terminal
association event before starting a replacement to the same endpoint. This
prevents a late event from completing the replacement attempt or redirecting a
different pending connection.

## TCP

`protocol => tcp` shares TCP listening sockets in the same way:

```erlang
{ok, Socket} = esock:open(#{
    protocol => tcp,
    local_addrs => [{127, 0, 0, 1}],
    local_port => 3868
}).
```

Leases, `esock:listen/2`, peer registration, the pending backlog and its
limits, `esock:accept/3` and `esock:connect/2` work as they do for SCTP. An
accepted or connected TCP connection is handed to its owner as a passive
`gen_tcp` socket, and nothing is read from it before then. An SCTP socket and a
TCP socket on the same address and port are separate sockets. TCP differs from
SCTP in these ways:

- A connection has one remote address, so `remote_addrs` in its peer info
  holds one address. A registration still selects on a set of addresses.
- TCP carries a byte stream, not messages. The owner receives the usual
  `{tcp, Socket, Data}`, `{tcp_closed, Socket}`, `{tcp_error, Socket, Reason}`
  and `{tcp_passive, Socket}` messages and splits the stream into messages
  itself. `esock:decode/2` turns the first three into
  `{data, #{remote_addr, remote_port}, Data}`, `{event, closed}` and
  `{event, {error, Reason}}`.
- There are no streams or PPIDs. Send with `esock:send/2`; `esock:send/3` and
  `esock:send/5` return `{error, enotsup}`. `esock:association_info/1` reports
  the `gen_tcp` backend and no association ID or stream counts.
- A TCP socket opens its listening sockets when a lease first listens. A
  socket whose leases all start with `start_listening => false` has no
  listening sockets and refuses connections, so it serves outgoing connections
  only. Until it listens, a socket opened on port `0` reports port `0`.
- A TCP listener cannot refuse a connection, because the kernel completes the
  handshake before the connection is accepted. Once a socket listens, it keeps
  its listening sockets and its port: while no lease listens, esock resets each
  new connection at once. Connections that `reject_unmatched`, `max_pending` or
  `pending_timeout` turn away are reset too.
- An outgoing connection is made from the socket's port, as an SCTP
  association is, so a peer can know that port in advance. It uses the lowest
  of the socket's local addresses. With port `0`, the kernel picks a port for
  each connection. Cancelling a connect resets its connection, so a new attempt
  to the same peer can use the same port at once. After a connection to a peer
  is closed normally, Linux lets a new one to that peer use the same port when
  TCP timestamps are in use, while macOS refuses it until TIME_WAIT ends.
- So that a socket with a fixed port can connect from the port it listens on,
  esock sets `SO_REUSEPORT` on its listening sockets and its connections. The
  kernel then also lets another socket of the same user that sets
  `SO_REUSEPORT` listen on that address and port, so give each address and port
  to one esock TCP socket. `{reuseport, false}` in `socket_options` turns this
  off, and the socket then cannot connect while it listens.
- Each local address gets its own listening socket, all on one port, so a
  wildcard address cannot be combined with other local addresses.

The backend of a TCP socket is `gen_tcp`, which is also the default. On hosts
without kernel SCTP, the `tcp` backend of `esock_gen_sctp` emulates SCTP over
TCP and binds TCP ports with `SO_REUSEPORT` as well, so emulated SCTP sockets
and TCP sockets need different ports there: the kernel does not refuse the
second socket on a port.

## Concurrency model

- `esock_registry` is used only when acquiring a socket. It is not in the data
  path.
- The supervisor owns process lifecycle and is never searched as a registry.
- One process owns each shared one-to-many listening socket, or each set of
  TCP listening sockets.
- Each accepted association is peeled off and transferred to its own owner,
  and so is each TCP connection.
- Payload handling, decoding, and protocol serialization are therefore local
  to the association owner and cannot serialize traffic for unrelated peers.

## Tests

```shell
rebar3 eunit
```

Format the Erlang sources and configuration:

```shell
rebar3 fmt
```

Check formatting without changing files:

```shell
rebar3 fmt --check
```
