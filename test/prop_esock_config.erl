-module(prop_esock_config).

-moduledoc """
Properties of option validation and shared-socket identity.

`esock_socket:normalize_config/1` turns a caller's option map into a sharing
key and an internal config. Two things must hold for shared sockets to work:
the key must identify exactly the callers that may share a socket, and
`compatible/2` must agree with that key.
""".

-include_lib("proper/include/proper.hrl").
-include_lib("eunit/include/eunit.hrl").
-include_lib("kernel/include/inet_sctp.hrl").

-define(NUMTESTS, 500).

-export([
    prop_valid_options_are_accepted/0,
    prop_normalization_is_idempotent/0,
    prop_address_set_ignores_order_and_duplicates/0,
    prop_port_zero_is_never_shared/0,
    prop_protocols_never_share_a_socket/0,
    prop_reserved_options_are_rejected/0,
    prop_out_of_range_address_is_rejected/0,
    prop_mixed_address_families_are_rejected/0,
    prop_normalize_config_never_crashes/0,
    prop_normalize_peer_accepts_exactly_the_documented_domain/0,
    prop_normalize_connect_requires_a_fixed_endpoint/0,
    prop_reserved_connect_options_are_rejected/0,
    prop_compatible_is_an_equivalence/0,
    prop_equivalent_options_share_a_socket/0,
    prop_interacting_options_keep_their_order/0,
    prop_a_repeated_option_is_not_its_last_value/0,
    prop_the_handoff_wait_is_always_bounded/0
]).

proper_test_() ->
    {timeout, 300, ?_assertEqual([], proper:module(?MODULE, [{numtests, ?NUMTESTS}]))}.

%%%===================================================================
%%% Accepting and rejecting option maps
%%%===================================================================

-doc "Every option map built from in-range values is accepted.".
prop_valid_options_are_accepted() ->
    ?FORALL(
        Options,
        esock_gen:open_options(),
        ?IMPLIES(
            backend_available(Options),
            case esock_socket:normalize_config(Options) of
                {ok, _Key, _Config} -> true;
                {error, Reason} -> {error_for_valid_options, Reason}
            end
        )
    ).

-doc "Normalizing an already normalized option map changes nothing.".
prop_normalization_is_idempotent() ->
    ?FORALL(
        Options,
        esock_gen:open_options(),
        ?IMPLIES(
            backend_available(Options),
            begin
                {ok, Key, Config} = esock_socket:normalize_config(Options),
                {ok, KeyAgain, ConfigAgain} = esock_socket:normalize_config(
                    public_options(Config)
                ),
                ephemeral(Key) orelse {Key, Config} =:= {KeyAgain, ConfigAgain}
            end
        )
    ).

-doc "Reserved options are owned by esock and may never be set by a caller.".
prop_reserved_options_are_rejected() ->
    ?FORALL(
        {Options, Reserved},
        {esock_gen:open_options(), esock_gen:reserved_option()},
        begin
            Existing = maps:get(socket_options, Options),
            Poisoned = Options#{socket_options => Existing ++ [Reserved]},
            matches_error(invalid_socket_options, esock_socket:normalize_config(Poisoned))
        end
    ).

-doc "An octet or group outside its range is never accepted as an address.".
prop_out_of_range_address_is_rejected() ->
    ?FORALL(
        Address,
        oneof([
            ?LET(N, integer(256, 1000), {N, 0, 0, 1}),
            ?LET(N, integer(256, 1000), {127, 0, 0, N}),
            ?LET(N, integer(-1000, -1), {127, 0, 0, N}),
            ?LET(N, integer(65536, 70000), {0, 0, 0, 0, 0, 0, 0, N}),
            {127, 0, 0},
            {127, 0, 0, 1, 1},
            "127.0.0.1",
            <<"127.0.0.1">>
        ]),
        matches_error(
            invalid_address,
            esock_socket:normalize_config(#{local_addrs => [Address]})
        )
    ).

-doc "A local address set must be a single address family.".
prop_mixed_address_families_are_rejected() ->
    ?FORALL(
        {V4, V6},
        {esock_gen:ipv4(), esock_gen:ipv6()},
        matches_error(
            invalid_socket_options,
            esock_socket:normalize_config(#{local_addrs => [V4, V6]})
        )
    ).

-doc "Any term at all produces an answer rather than an exception.".
prop_normalize_config_never_crashes() ->
    ?FORALL(
        Term,
        oneof([any(), near_miss_options()]),
        try esock_socket:normalize_config(Term) of
            {ok, _Key, _Config} -> true;
            {error, _Reason} -> true;
            Other -> {unexpected_return, Other}
        catch
            Class:Reason -> {crashed, Class, Reason}
        end
    ).

%%%===================================================================
%%% Shared-socket identity
%%%===================================================================

-doc "The local address set is a set: order and duplicates cannot change it.".
prop_address_set_ignores_order_and_duplicates() ->
    ?FORALL(
        {Addrs, Port},
        {non_empty(list(esock_gen:ipv4())), integer(1, 65535)},
        begin
            Shuffled = lists:reverse(Addrs) ++ Addrs,
            key_of(#{local_addrs => Addrs, local_port => Port}) =:=
                key_of(#{local_addrs => Shuffled, local_port => Port})
        end
    ).

-doc "Port zero asks for a private socket, so it never produces a shared key.".
prop_port_zero_is_never_shared() ->
    ?FORALL(
        Addrs,
        non_empty(list(esock_gen:ipv4())),
        begin
            Options = #{local_addrs => Addrs, local_port => 0},
            FirstCaller = key_of(Options),
            SecondCaller = key_of(Options),
            FirstCaller =/= SecondCaller
        end
    ).

-doc """
An SCTP and a TCP socket on the same local address set and port are two
sockets, so callers of one are never handed the other.
""".
prop_protocols_never_share_a_socket() ->
    ?FORALL(
        {Addrs, Port},
        {non_empty(list(esock_gen:ipv4())), integer(1, 65535)},
        begin
            Options = #{local_addrs => Addrs, local_port => Port},
            key_of(Options#{protocol => sctp}) =/= key_of(Options#{protocol => tcp})
        end
    ).

-doc "Compatibility partitions configs, so it is an equivalence relation.".
prop_compatible_is_an_equivalence() ->
    ?FORALL(
        {A, B, C},
        {config(), config(), config()},
        begin
            Reflexive = esock_socket:compatible(A, A),
            Symmetric =
                esock_socket:compatible(A, B) =:= esock_socket:compatible(B, A),
            Transitive =
                not (esock_socket:compatible(A, B) andalso esock_socket:compatible(B, C)) orelse
                    esock_socket:compatible(A, C),
            Reflexive andalso Symmetric andalso Transitive
        end
    ).

-doc """
Waiting for an acceptor to call `accept/3` is never unbounded.

`pending_timeout => infinity` is a supported setting for the backlog,
where a peer may legitimately arrive long before the endpoint that owns
it. It must not extend to an association already handed to an acceptor,
because that would let one acceptor hold a peeled socket forever.
""".
prop_the_handoff_wait_is_always_bounded() ->
    ?FORALL(
        Options,
        esock_gen:open_options(),
        ?IMPLIES(
            backend_available(Options),
            begin
                {ok, _Key, Config} = esock_socket:normalize_config(Options),
                Handoff = esock_socket:handoff_timeout(Config),
                case maps:get(pending_timeout, Config) of
                    infinity -> is_integer(Handoff) andalso Handoff > 0;
                    Timeout -> Handoff =:= Timeout
                end
            end
        )
    ).

%%%===================================================================
%%% Peer and connect options
%%%===================================================================

-doc """
A registration selects on an address set and a port, either of which may be
the `any` wildcard, and the acceptor must be a live process identifier.
""".
prop_normalize_peer_accepts_exactly_the_documented_domain() ->
    ?FORALL(
        {Addrs, Port, Acceptor},
        {
            oneof([
                any,
                esock_gen:address_set(),
                [],
                not_a_list,
                [{300, 0, 0, 1}],
                [loopback],
                unspecified_address_set(),
                improper_address_list()
            ]),
            oneof([any, integer(1, 65535), 0, -1, 65536, not_a_port]),
            oneof([self(), not_a_pid])
        },
        begin
            Expected = valid_peer(Addrs, Port, Acceptor),
            case esock_socket:normalize_peer(Addrs, Port, Acceptor) of
                {ok, _Normalized} -> Expected;
                {error, _Reason} -> not Expected
            end
        end
    ).

-doc "An outgoing association needs a concrete address set and port.".
prop_normalize_connect_requires_a_fixed_endpoint() ->
    ?FORALL(
        {Addrs, Port},
        {
            oneof([
                any,
                esock_gen:address_set(),
                [],
                undefined,
                [loopback],
                unspecified_address_set(),
                improper_address_list()
            ]),
            oneof([any, integer(1, 65535), 0, undefined])
        },
        begin
            Expected = valid_remote_addrs(Addrs) andalso is_integer(Port) andalso Port > 0,
            case esock_socket:normalize_connect(Addrs, Port, self(), []) of
                {ok, _Normalized} -> Expected;
                {error, _Reason} -> not Expected
            end
        end
    ).

-doc """
The options esock reserves cannot be set for an outgoing association.

They are applied to the shared socket, where they would change what every
other lease receives.
""".
prop_reserved_connect_options_are_rejected() ->
    ?FORALL(
        {Endpoint, Options, Reserved},
        {esock_gen:connect_options(), esock_gen:sctp_options(), esock_gen:reserved_option()},
        matches_error(
            invalid_connect_options,
            esock_socket:normalize_connect(
                maps:get(remote_addrs, Endpoint),
                maps:get(remote_port, Endpoint),
                self(),
                Options ++ [Reserved]
            )
        )
    ).

-doc """
Callers that asked for the same socket are allowed to share it.

Two option maps that differ only in how the same values are written must
reach the same socket and pass the compatibility check. `local_addrs` is
normalized to a set, and `socket_options` is grouped by the setting each
option writes, so neither a reordering nor a duplicate address can turn
one request into a `socket_option_conflict`.

Only options that write separate settings can be reordered. Two entries
for one name, or two options that write one setting between them, are
applied in the order they are written, so the reordering keeps those in
order.
""".
prop_equivalent_options_share_a_socket() ->
    ?FORALL(
        {Addrs, Port, SocketOptions},
        {
            non_empty(list(esock_gen:ipv4())),
            integer(1, 65535),
            reorderable_options()
        },
        begin
            A = #{
                local_addrs => Addrs,
                local_port => Port,
                socket_options => SocketOptions
            },
            B = #{
                local_addrs => lists:reverse(Addrs) ++ Addrs,
                local_port => Port,
                socket_options => reorder(SocketOptions)
            },
            {ok, KeyA, ConfigA} = esock_socket:normalize_config(A),
            {ok, KeyB, ConfigB} = esock_socket:normalize_config(B),
            KeyA =:= KeyB andalso esock_socket:compatible(ConfigB, ConfigA)
        end
    ).

-doc """
Options that write one setting between them are not reordered.

`recbuf` also raises the gen_sctp driver `buffer`, Linux applies both
reuse port options to SO_REUSEPORT, and the delayed SACK time is also
one of the peer address parameters. In each pair the order the options
are written in can change the socket, so a lease that writes them the
other way round must not be handed the same socket.
""".
prop_interacting_options_keep_their_order() ->
    ?FORALL(
        {Addrs, Port, {First, Second}},
        {non_empty(list(esock_gen:ipv4())), integer(1, 65535), interacting_options()},
        begin
            Written = config_with_options(Addrs, Port, [First, Second]),
            Swapped = config_with_options(Addrs, Port, [Second, First]),
            ?WHENFAIL(
                io:format("~p was treated as ~p~n", [[Second, First], [First, Second]]),
                not esock_socket:compatible(Swapped, Written)
            )
        end
    ).

-doc """
Writing one option twice is not the same as writing its last value.

Grouping options by name is what lets two leases share a socket when they
list the same settings in a different order. The grouping has to keep
every entry for a name: these options carry a struct and the kernel
leaves the fields a struct does not set alone, so a lease that writes one
twice gets a socket the second value does not describe. A lease that
asked only for that second value must not be handed it.
""".
prop_a_repeated_option_is_not_its_last_value() ->
    ?FORALL(
        {Addrs, Port, {First, Last}},
        {non_empty(list(esock_gen:ipv4())), integer(1, 65535), esock_gen:repeated_option()},
        begin
            Configured = config_with_options(Addrs, Port, [First, Last]),
            Asked = config_with_options(Addrs, Port, [Last]),
            ?WHENFAIL(
                io:format("~p was treated as ~p~n", [[First, Last], [Last]]),
                not esock_socket:compatible(Asked, Configured)
            )
        end
    ).

%%%===================================================================
%%% Helpers
%%%===================================================================

config_with_options(Addrs, Port, SocketOptions) ->
    {ok, _Key, Config} = esock_socket:normalize_config(#{
        local_addrs => Addrs,
        local_port => Port,
        socket_options => SocketOptions
    }),
    Config.

%% Documented options that set each option at most once, in the order
%% they were generated.
reorderable_options() ->
    ?LET(Options, non_empty(list(esock_gen:documented_option())), first_of_each_name(Options)).

first_of_each_name(Options) ->
    lists:reverse(
        lists:foldl(
            fun(Option, Kept) ->
                case lists:keymember(element(1, Option), 1, Kept) of
                    true -> Kept;
                    false -> [Option | Kept]
                end
            end,
            [],
            Options
        )
    ).

%% The options reversed, except that options writing one setting stay in
%% the order they were written in.
reorder(Options) ->
    {Interacting, Independent} = lists:partition(fun interacting/1, Options),
    Interacting ++ lists:reverse(Independent).

%% Among the documented options only buffer and recbuf write one setting:
%% recbuf also raises the gen_sctp driver buffer.
interacting({buffer, _Size}) -> true;
interacting({recbuf, _Size}) -> true;
interacting(_Option) -> false.

%% Two options that write one setting, with values for which the order
%% they are written in decides it.
interacting_options() ->
    oneof([
        ?LET(
            {Buffer, Recbuf},
            {integer(1024, 8192), integer(16384, 65536)},
            {{buffer, Buffer}, {recbuf, Recbuf}}
        ),
        ?LET(
            Enabled,
            boolean(),
            {{reuseport, Enabled}, {reuseport_lb, not Enabled}}
        ),
        ?LET(
            {Delay, Other},
            {integer(10, 250), integer(260, 500)},
            {
                {sctp_peer_addr_params, #sctp_paddrparams{
                    sackdelay = Delay, flags = [sackdelay_enable]
                }},
                {sctp_delayed_ack_time, #sctp_assoc_value{assoc_value = Other}}
            }
        )
    ]).

key_of(Options) ->
    {ok, Key, _Config} = esock_socket:normalize_config(Options),
    Key.

ephemeral({unique, _Ref}) -> true;
ephemeral(_Key) -> false.

%% The option map a caller would have to write to obtain this config.
public_options(Config) ->
    maps:with(
        [
            protocol,
            backend,
            local_addrs,
            local_port,
            socket_options,
            pending_timeout,
            max_pending,
            start_listening,
            reject_unmatched,
            stop_linger
        ],
        Config
    ).

backend_available(#{backend := socket}) -> esock_socket_api:supported();
backend_available(_Options) -> true.

matches_error(Tag, {error, {Tag, _Details}}) -> true;
matches_error(_Tag, Result) -> {unexpected, Result}.

valid_peer(Addrs, Port, Acceptor) ->
    is_pid(Acceptor) andalso
        valid_peer_port(Port) andalso
        valid_peer_addrs(Addrs).

valid_peer_port(any) -> true;
valid_peer_port(Port) -> is_integer(Port) andalso Port > 0 andalso Port =< 65535.

valid_peer_addrs(any) -> true;
valid_peer_addrs(Addrs) -> valid_remote_addrs(Addrs).

%% A non-empty proper list of addresses a peer can have.
valid_remote_addrs(Addrs) ->
    Addrs =/= [] andalso proper_list(Addrs) andalso lists:all(fun remote_address/1, Addrs).

remote_address(loopback) ->
    true;
remote_address(Address) ->
    is_tuple(Address) andalso
        lists:all(
            fun(Part) -> is_integer(Part) andalso Part >= 0 andalso Part =< 255 end,
            tuple_to_list(Address)
        ) andalso
        lists:any(fun(Part) -> Part =/= 0 end, tuple_to_list(Address)).

proper_list([]) -> true;
proper_list([_ | Tail]) -> proper_list(Tail);
proper_list(_Tail) -> false.

%% An address set that also holds the unspecified address, in each of the
%% forms a caller could write it.
unspecified_address_set() ->
    ?LET(
        {Addrs, Unspecified},
        {list(esock_gen:ipv4()), oneof([any, {0, 0, 0, 0}, {0, 0, 0, 0, 0, 0, 0, 0}])},
        Addrs ++ [Unspecified]
    ).

improper_address_list() ->
    exactly([{127, 0, 0, 1} | improper]).

config() ->
    ?LET(
        Options,
        esock_gen:open_options(),
        case esock_socket:normalize_config(Options) of
            {ok, _Key, Config} -> Config;
            {error, _Reason} -> #{}
        end
    ).

%% Option maps that look plausible but hold a value of the wrong shape.
near_miss_options() ->
    ?LET(
        {Key, Value},
        {
            oneof([
                local_addrs,
                local_port,
                socket_options,
                pending_timeout,
                max_pending,
                protocol,
                backend,
                start_listening,
                reject_unmatched,
                stop_linger
            ]),
            oneof([
                undefined,
                -1,
                0,
                "text",
                <<"bin">>,
                #{},
                [],
                {a, b},
                1.5,
                improper_address_list(),
                exactly([{sctp_nodelay, true} | improper])
            ])
        },
        #{Key => Value}
    ).
