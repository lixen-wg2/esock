-module(esock_gen).

-moduledoc """
Generators shared by the esock property tests.

Every generator here produces data in the shape esock actually sees, so the
properties read as statements about esock and not as data construction code.

Names deliberately avoid the identifiers that `proper.hrl` imports from
`proper_types` (`list/1`, `map/2`, `binary/1`, `tuple/1`, `port/0`, ...).
""".

-include_lib("proper/include/proper.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-export([
    ipv4/0,
    ipv6/0,
    ip_address/0,
    configured_address/0,
    address_set/0,
    local_port/0,
    remote_port/0,
    peer_port/0,
    assoc_id/0,
    stream/0,
    ppid/0,
    sctp_option/0,
    sctp_options/0,
    documented_option/0,
    documented_options/0,
    repeated_option/0,
    reserved_option/0,
    open_options/0,
    peer_options/0,
    connect_options/0,
    peer_selection/0,
    association_info/0,
    backend/0,
    active_mode/0,
    payload/0,
    sndrcv_ctrl/0,
    notification/0,
    partial_delivery_notification/0,
    malformed_notification/0,
    notification_type/0,
    msg_recv/0,
    is_plain_term/1,
    start_esock/0,
    kernel_sctp/0,
    kernel_peers/0
]).

-doc """
Starts esock for a test. Without kernel SCTP, the default backend emulates
SCTP over TCP, so the tests run there too.
""".
start_esock() ->
    _ = application:load(esock),
    case kernel_sctp() of
        true -> ok;
        false -> ok = application:set_env(esock, default_backend, tcp)
    end,
    {ok, _Started} = application:ensure_all_started(esock),
    ok.

-doc "Whether the kernel provides SCTP.".
kernel_sctp() ->
    case gen_sctp:open() of
        {ok, Socket} ->
            ok = gen_sctp:close(Socket),
            true;
        {error, _} ->
            false
    end.

-doc """
Whether the peers that the tests open are kernel SCTP sockets, as the tests
of the kernel backends need: the kernel provides SCTP and the default
backend does not emulate it.
""".
kernel_peers() ->
    kernel_sctp() andalso not esock_gen_sctp:emulated().

-doc """
True when a generated value holds no unevaluated PropEr type.

PropEr recurses into lists and tuples but not into map literals, so a
generator written inside a map reaches the code under test as a `'$type'`
term instead of a value. Generators are checked against this in
`esock_gen_tests`.
""".
-spec is_plain_term(term()) -> boolean().
is_plain_term({'$type', _Properties}) ->
    false;
is_plain_term(Term) when is_map(Term) ->
    lists:all(fun is_plain_term/1, maps:to_list(Term));
is_plain_term(Term) when is_list(Term) ->
    lists:all(fun is_plain_term/1, Term);
is_plain_term(Term) when is_tuple(Term) ->
    lists:all(fun is_plain_term/1, tuple_to_list(Term));
is_plain_term(_Term) ->
    true.

%%%===================================================================
%%% Addresses and ports
%%%===================================================================

-doc "An IPv4 address drawn from a small pool so overlaps actually happen.".
ipv4() ->
    ?LET(Last, integer(1, 4), {127, 0, 0, Last}).

ipv6() ->
    ?LET(Last, integer(1, 4), {0, 0, 0, 0, 0, 0, 0, Last}).

ip_address() ->
    oneof([ipv4(), ipv6()]).

-doc "What a caller may write in `local_addrs`, including the aliases.".
configured_address() ->
    oneof([ipv4(), loopback, any]).

-doc "A non-empty address set of a single family, as esock requires.".
address_set() ->
    oneof([
        non_empty(list(ipv4())),
        non_empty(list(ipv6()))
    ]).

local_port() ->
    oneof([0, integer(1, 65535)]).

remote_port() ->
    integer(1, 65535).

-doc "A remote port selector: a fixed port or the `any` wildcard.".
peer_port() ->
    oneof([any, integer(1, 4)]).

assoc_id() ->
    integer(0, 16#FFFFFFFF).

stream() ->
    integer(0, 65535).

ppid() ->
    integer(0, 16#FFFFFFFF).

%%%===================================================================
%%% Socket options
%%%===================================================================

-doc "An SCTP option esock accepts from callers.".
sctp_option() ->
    oneof([
        {reuseaddr, boolean()},
        {sctp_nodelay, boolean()},
        {sctp_maxseg, integer(512, 1500)},
        {sndbuf, integer(1024, 65536)},
        {recbuf, integer(1024, 65536)},
        {linger, {boolean(), integer(0, 10)}}
    ]).

sctp_options() ->
    list(sctp_option()).

-doc """
Any socket option the esock README tells a caller they may pass.

This is the surface both backends promise to accept, so it is what a
backend portability property has to range over. It includes the record
valued options and the two options the `socket` backend documents as
accepted but inert.
""".
documented_option() ->
    oneof([
        sctp_option(),
        {buffer, integer(1024, 65536)},
        {non_block_send, boolean()},
        {sctp_autoclose, integer(0, 60)},
        {sctp_disable_fragments, boolean()},
        sctp_initmsg_option(),
        sctp_associnfo_option(),
        sctp_rtoinfo_option(),
        sctp_peer_addr_params_option(),
        sctp_default_send_param_option()
    ]).

documented_options() ->
    list(documented_option()).

-doc """
Two different values written for one option name.

These options carry a struct, and the kernel leaves the fields a struct
does not set alone. Writing both values therefore configures a socket
that neither value describes on its own, which is what stops a repeated
option from being reducible to the last one written.
""".
repeated_option() ->
    ?LET(
        Name,
        oneof([
            sctp_rtoinfo,
            sctp_peer_addr_params,
            sctp_associnfo,
            sctp_initmsg,
            sctp_default_send_param
        ]),
        ?SUCHTHAT(
            {First, Last},
            {option_named(Name), option_named(Name)},
            First =/= Last
        )
    ).

option_named(sctp_rtoinfo) -> sctp_rtoinfo_option();
option_named(sctp_peer_addr_params) -> sctp_peer_addr_params_option();
option_named(sctp_associnfo) -> sctp_associnfo_option();
option_named(sctp_initmsg) -> sctp_initmsg_option();
option_named(sctp_default_send_param) -> sctp_default_send_param_option().

sctp_initmsg_option() ->
    ?LET(
        {Outbound, Inbound, Attempts, Timeout},
        {integer(1, 10), integer(1, 10), integer(1, 8), integer(100, 60000)},
        {sctp_initmsg, #sctp_initmsg{
            num_ostreams = Outbound,
            max_instreams = Inbound,
            max_attempts = Attempts,
            max_init_timeo = Timeout
        }}
    ).

sctp_associnfo_option() ->
    ?LET(
        {MaxRxt, Lifetime},
        {integer(1, 10), integer(0, 60000)},
        {sctp_associnfo, #sctp_assocparams{
            asocmaxrxt = MaxRxt,
            cookie_life = Lifetime
        }}
    ).

sctp_rtoinfo_option() ->
    ?LET(
        {Initial, Max, Min},
        {integer(100, 1000), integer(1000, 60000), integer(10, 100)},
        {sctp_rtoinfo, #sctp_rtoinfo{
            initial = Initial, max = Max, min = Min
        }}
    ).

sctp_peer_addr_params_option() ->
    ?LET(
        {Interval, MaxRxt},
        {integer(1000, 30000), integer(1, 10)},
        {sctp_peer_addr_params, #sctp_paddrparams{
            hbinterval = Interval, pathmaxrxt = MaxRxt
        }}
    ).

sctp_default_send_param_option() ->
    ?LET(
        {Stream, PPID, TimeToLive},
        {stream(), ppid(), integer(0, 60000)},
        {sctp_default_send_param, #sctp_sndrcvinfo{
            stream = Stream, ppid = PPID, timetolive = TimeToLive
        }}
    ).

-doc """
An option esock must reject because it owns that setting.

See `valid_socket_options/1` in `esock_socket`.
""".
reserved_option() ->
    oneof([
        {active, oneof([true, false, once, 5])},
        binary,
        list,
        {mode, binary},
        {ip, ipv4()},
        {ifaddr, ipv4()},
        {port, integer(0, 65535)},
        {sctp_events, #sctp_event_subscribe{}},
        {type, seqpacket}
    ]).

%%%===================================================================
%%% Public API option maps
%%%===================================================================

open_options() ->
    ?LET(
        {ProtocolEntries, Entries},
        {
            protocol_entries(),
            [
                {local_port, local_port()},
                {socket_options, sctp_options()},
                {pending_timeout, oneof([infinity, integer(1, 60000)])},
                {max_pending, oneof([infinity, integer(1, 4096)])},
                {start_listening, boolean()},
                {reject_unmatched, boolean()},
                {stop_linger, integer(0, 5000)}
            ]
        },
        maps:from_list(ProtocolEntries ++ Entries)
    ).

%% SCTP with one of its backends, or TCP with an address set it can bind:
%% TCP binds a listening socket per address, so a wildcard comes alone.
protocol_entries() ->
    oneof([
        [
            {local_addrs, non_empty(list(configured_address()))},
            {backend, backend()}
        ],
        [
            {protocol, tcp},
            {local_addrs, oneof([[any], non_empty(list(oneof([ipv4(), loopback])))])},
            {backend, gen_tcp}
        ]
    ]).

peer_options() ->
    ?LET(
        {Addrs, Port},
        {oneof([any, address_set()]), peer_port()},
        #{remote_addrs => Addrs, remote_port => Port}
    ).

connect_options() ->
    ?LET(
        {Addrs, Port},
        {address_set(), remote_port()},
        #{remote_addrs => Addrs, remote_port => Port}
    ).

-doc "The address set and port a registration selects on.".
peer_selection() ->
    {oneof([any, non_empty(list(ipv4()))]), peer_port()}.

-doc "The `peer_info()` map an incoming association presents to route matching.".
association_info() ->
    ?LET(
        {RemoteAddrs, RemotePort, Inbound, Outbound},
        {non_empty(list(ipv4())), integer(1, 4), integer(0, 16), integer(0, 16)},
        #{
            local_addrs => [{127, 0, 0, 1}],
            local_port => 3868,
            remote_addrs => lists:usort(RemoteAddrs),
            remote_port => RemotePort,
            inbound_streams => Inbound,
            outbound_streams => Outbound
        }
    ).

backend() ->
    oneof([gen_sctp, socket]).

active_mode() ->
    oneof([false, true, once, integer(1, 32)]).

%%%===================================================================
%%% Wire data
%%%===================================================================

-doc """
An SCTP payload.

Sizes straddle the kernel receive buffer so that backends which read a
message in pieces are exercised, not only small messages.
""".
payload() ->
    ?LET(
        Size,
        frequency([
            {6, integer(1, 512)},
            {3, integer(513, 8192)},
            {2, integer(8193, 70000)}
        ]),
        binary(Size)
    ).

%%%===================================================================
%%% socket backend messages
%%%===================================================================

-doc "The `sndrcv` control message the socket NIF reports for received data.".
sndrcv_ctrl() ->
    ?LET(
        {Stream, PPID, Context, AssocId},
        {stream(), ppid(), integer(0, 1000), assoc_id()},
        #{
            level => sctp,
            type => sndrcv,
            value => #{
                stream => Stream,
                ssn => 0,
                flags => [],
                ppid => PPID,
                context => Context,
                time_to_live => 0,
                tsn => 0,
                cum_tsn => 0,
                assoc_id => AssocId
            }
        }
    ).

-doc """
An SCTP notification map as produced by the OTP socket NIF.

Each alternative binds its fields with `?LET` before building the map.
PropEr does not recurse into map literals, so a generator left inside one
would reach the code under test as an unevaluated type term.
""".
notification() ->
    oneof([
        assoc_change_notification(),
        peer_addr_change_notification(),
        send_failed_notification(),
        remote_error_notification(),
        shutdown_notification(),
        adaptation_notification(),
        partial_delivery_notification()
    ]).

-doc """
A notification of a known type that does not have the shape that implies.

The kernel and the socket NIF are outside esock's control, so translation
has to survive a notification whose fields are missing. Dropping a key
from a well formed notification reaches those cases, which a map of
random atoms never will: the chance of generating `assoc_change` as the
value of a `type` key is effectively zero.
""".
malformed_notification() ->
    oneof([
        ?LET(
            Notification,
            notification(),
            ?LET(
                Key,
                oneof(maps:keys(Notification)),
                maps:remove(Key, Notification)
            )
        ),
        ?LET(Type, notification_type(), #{type => Type}),
        ?LET(
            {Type, AssocId},
            {notification_type(), assoc_id()},
            #{type => Type, assoc_id => AssocId}
        )
    ]).

-doc "A notification type tag that the translation recognises.".
notification_type() ->
    oneof([
        assoc_change,
        peer_addr_change,
        send_failed,
        send_failed_event,
        remote_error,
        shutdown_event,
        adaptation_event,
        partial_delivery,
        partial_delivery_event
    ]).

assoc_change_notification() ->
    ?LET(
        {State, Outbound, Inbound, AssocId},
        {
            oneof([comm_up, comm_lost, restart, shutdown_comp, cant_str_assoc]),
            integer(0, 16),
            integer(0, 16),
            assoc_id()
        },
        #{
            type => assoc_change,
            state => State,
            error => 0,
            outbound_streams => Outbound,
            inbound_streams => Inbound,
            assoc_id => AssocId
        }
    ).

peer_addr_change_notification() ->
    ?LET(
        {Address, State, AssocId},
        {
            ipv4(),
            oneof([addr_available, addr_unreachable, addr_removed, addr_confirmed]),
            assoc_id()
        },
        #{
            type => peer_addr_change,
            addr => #{family => inet, addr => Address, port => 3868},
            state => State,
            error => 0,
            assoc_id => AssocId
        }
    ).

send_failed_notification() ->
    ?LET(
        {Type, Flags, Stream, PPID, AssocId, Data},
        {
            oneof([send_failed, send_failed_event]),
            oneof([[], [data_sent]]),
            stream(),
            ppid(),
            assoc_id(),
            binary()
        },
        #{
            type => Type,
            flags => Flags,
            error => 0,
            info => #{sid => Stream, ppid => PPID, context => 0, assoc_id => AssocId},
            assoc_id => AssocId,
            data => Data
        }
    ).

remote_error_notification() ->
    ?LET(
        {Error, Causes, AssocId},
        {oneof([bad_sid, 1, 2]), list(integer(0, 16)), assoc_id()},
        #{
            type => remote_error,
            error => Error,
            assoc_id => AssocId,
            remote_causes => Causes
        }
    ).

shutdown_notification() ->
    ?LET(AssocId, assoc_id(), #{type => shutdown_event, assoc_id => AssocId}).

adaptation_notification() ->
    ?LET(
        {Indication, AssocId},
        {integer(0, 1000), assoc_id()},
        #{type => adaptation_event, adaption_ind => Indication, assoc_id => AssocId}
    ).

-doc """
A partial delivery abort, as the OTP 29 socket NIF reports it and as
`socket` documents it.

The NIF names the type `partial_delivery`, where `socket` documents
`partial_delivery_event`. Both pass the kernel's indication number
through, which Linux sets to 0 for `SCTP_PARTIAL_DELIVERY_ABORTED`.
""".
partial_delivery_notification() ->
    ?LET(
        {Type, AssocId, Stream, Sequence},
        {
            oneof([partial_delivery, partial_delivery_event]),
            assoc_id(),
            stream(),
            integer(0, 65535)
        },
        #{
            '$esock_name' => sctp_notification,
            type => Type,
            flags => 0,
            indication => 0,
            assoc_id => AssocId,
            stream => Stream,
            seq => Sequence
        }
    ).

-doc "A `socket:msg_recv()` map, either a notification or a data message.".
msg_recv() ->
    oneof([
        ?LET(Notification, notification(), #{notification => Notification}),
        ?LET(
            {Address, Data, Ctrl},
            {ipv4(), binary(), oneof([[], [sndrcv_ctrl()]])},
            #{
                addr => #{family => inet, addr => Address, port => 3868},
                iov => [Data],
                ctrl => Ctrl,
                flags => [eor]
            }
        )
    ]).
