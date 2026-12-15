-module(esock_tcp_opts).

-moduledoc false.

%% Socket options of SCTP sockets emulated over TCP. The defaults are the
%% values a fresh Linux SCTP socket reports through inet:getopts/2.

-include_lib("kernel/include/inet_sctp.hrl").

-export([
    defaults/0,
    is_option/1,
    is_assoc_option/1,
    is_read_only/1,
    valid/2,
    assoc_id/1,
    with_assoc_id/2,
    merge/2
]).

-spec defaults() -> #{atom() => term()}.
defaults() ->
    #{
        active => false,
        mode => binary,
        buffer => 65536,
        recbuf => 212992,
        sndbuf => 212992,
        reuseaddr => false,
        reuseport => false,
        reuseport_lb => false,
        exclusiveaddruse => false,
        linger => {false, 0},
        debug => false,
        dontroute => false,
        priority => 0,
        tos => 0,
        tclass => 0,
        ttl => 64,
        recvtos => false,
        recvtclass => false,
        recvttl => false,
        ipv6_v6only => false,
        high_msgq_watermark => 8192,
        low_msgq_watermark => 4096,
        bind_to_device => <<>>,
        non_block_send => false,
        sctp_nodelay => false,
        sctp_maxseg => 0,
        sctp_autoclose => 0,
        sctp_disable_fragments => false,
        sctp_i_want_mapped_v4_addr => false,
        sctp_initmsg => #sctp_initmsg{
            num_ostreams = 10,
            max_instreams = 65535,
            max_attempts = 8,
            max_init_timeo = 60000
        },
        sctp_rtoinfo => #sctp_rtoinfo{assoc_id = 0, initial = 3000, max = 60000, min = 1000},
        sctp_associnfo => #sctp_assocparams{
            assoc_id = 0,
            asocmaxrxt = 10,
            number_peer_destinations = 0,
            peer_rwnd = 0,
            local_rwnd = 0,
            cookie_life = 60000
        },
        sctp_peer_addr_params => #sctp_paddrparams{
            assoc_id = 0,
            address = {{0, 0, 0, 0}, 0},
            hbinterval = 30000,
            pathmaxrxt = 5,
            pathmtu = 0,
            sackdelay = 200,
            flags = [hb_enable, pmtud_enable, sackdelay_enable]
        },
        sctp_default_send_param => #sctp_sndrcvinfo{
            stream = 0,
            ssn = 0,
            flags = [],
            ppid = 0,
            context = 0,
            timetolive = 0,
            tsn = 0,
            cumtsn = 0,
            assoc_id = 0
        },
        sctp_events => #sctp_event_subscribe{
            data_io_event = true,
            association_event = true,
            address_event = true,
            send_failure_event = true,
            peer_error_event = true,
            shutdown_event = true,
            partial_delivery_event = true,
            adaptation_layer_event = false,
            authentication_event = false
        },
        sctp_delayed_ack_time => #sctp_assoc_value{assoc_id = 0, assoc_value = 200},
        sctp_adaptation_layer => #sctp_setadaptation{adaptation_ind = 0},
        sctp_primary_addr => #sctp_prim{assoc_id = 0, addr = {{0, 0, 0, 0}, 0}},
        sctp_set_peer_primary_addr => #sctp_setpeerprim{assoc_id = 0, addr = {{0, 0, 0, 0}, 0}}
    }.

%% The options gen_sctp accepts, see inet:sctp_options/0.
-spec is_option(atom()) -> boolean().
is_option(Name) ->
    maps:is_key(Name, defaults()) orelse is_read_only(Name).

%% Options whose value names an association.
-spec is_assoc_option(atom()) -> boolean().
is_assoc_option(Name) ->
    lists:member(Name, [
        sctp_rtoinfo,
        sctp_associnfo,
        sctp_peer_addr_params,
        sctp_default_send_param,
        sctp_delayed_ack_time,
        sctp_primary_addr,
        sctp_set_peer_primary_addr,
        sctp_status,
        sctp_get_peer_addr_info
    ]).

-spec is_read_only(atom()) -> boolean().
is_read_only(Name) ->
    Name =:= sctp_status orelse Name =:= sctp_get_peer_addr_info.

%% Whether an option can be set to Value: a value of the kind that its
%% default has, so that a malformed value never reaches the endpoint.
-spec valid(atom(), term()) -> boolean().
valid(active, Value) ->
    Value =:= true orelse Value =:= false orelse Value =:= once orelse
        (is_integer(Value) andalso Value >= -32768 andalso Value =< 32767);
valid(mode, Value) ->
    Value =:= binary orelse Value =:= list;
valid(linger, {OnOff, Seconds}) ->
    is_boolean(OnOff) andalso is_integer(Seconds) andalso Seconds >= 0;
valid(Name, Value) ->
    case maps:find(Name, defaults()) of
        {ok, Default} when Name =/= linger -> same_kind(Default, Value);
        _ -> false
    end.

same_kind(Default, Value) when is_boolean(Default) ->
    is_boolean(Value);
same_kind(Default, Value) when is_integer(Default) ->
    is_integer(Value) andalso Value >= 0;
same_kind(Default, Value) when is_binary(Default) ->
    is_binary(Value);
same_kind(Default, Value) when is_tuple(Default) ->
    is_tuple(Value) andalso tuple_size(Value) =:= tuple_size(Default) andalso
        element(1, Value) =:= element(1, Default);
same_kind(_Default, _Value) ->
    false.

%% The association a record option refers to, 0 for the whole socket.
-spec assoc_id(tuple()) -> non_neg_integer().
assoc_id(Record) ->
    case element(assoc_id_pos(Record), Record) of
        Id when is_integer(Id) -> Id;
        _ -> 0
    end.

-spec with_assoc_id(tuple(), non_neg_integer()) -> tuple().
with_assoc_id(Record, Id) ->
    setelement(assoc_id_pos(Record), Record, Id).

assoc_id_pos(#sctp_sndrcvinfo{}) -> #sctp_sndrcvinfo.assoc_id;
assoc_id_pos(_Record) -> 2.

%% Applies a new option value onto the current one. As with Linux, zero or
%% unset record fields leave the current value in place.
-spec merge(term(), term()) -> term().
merge(#sctp_paddrparams{flags = OldFlags} = Old, #sctp_paddrparams{flags = NewFlags} = New) ->
    Merged = merge_fields(Old, New),
    Merged#sctp_paddrparams{flags = merge_flags(OldFlags, NewFlags)};
merge(#sctp_sndrcvinfo{}, #sctp_sndrcvinfo{flags = Flags} = New) ->
    %% The default send parameters are replaced as a whole.
    [Tag | Fields] = tuple_to_list(New#sctp_sndrcvinfo{flags = []}),
    Zeroed = list_to_tuple([Tag | [zero_unset(F) || F <- Fields]]),
    Zeroed#sctp_sndrcvinfo{flags = flags(Flags)};
merge(Old, New) when is_tuple(Old), is_tuple(New), element(1, Old) =:= element(1, New) ->
    merge_fields(Old, New);
merge(_Old, New) ->
    New.

merge_fields(Old, New) ->
    [Tag | OldFields] = tuple_to_list(Old),
    [Tag | NewFields] = tuple_to_list(New),
    list_to_tuple([Tag | lists:zipwith(fun merge_field/2, OldFields, NewFields)]).

merge_field(Old, undefined) -> Old;
merge_field(Old, 0) -> Old;
merge_field(_Old, New) -> New.

zero_unset(undefined) -> 0;
zero_unset(Value) -> Value.

flags(Flags) when is_list(Flags) -> Flags;
flags(_) -> [].

merge_flags(Old, New) when is_list(New) ->
    Groups = [
        [hb_enable, hb_disable],
        [pmtud_enable, pmtud_disable],
        [sackdelay_enable, sackdelay_disable]
    ],
    lists:foldl(
        fun(Group, Acc) ->
            case [F || F <- New, lists:member(F, Group)] of
                [] -> Acc ++ [F || F <- Old, lists:member(F, Group)];
                [F | _] -> Acc ++ [F]
            end
        end,
        [],
        Groups
    );
merge_flags(Old, _) ->
    Old.
