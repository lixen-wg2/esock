-module(prop_esock_decode).

-moduledoc """
Properties of the translation between kernel SCTP data and the esock API.

The `socket` backend receives maps from the OTP socket NIF and must present
callers with the same `#sctp_sndrcvinfo{}` and notification records that the
`gen_sctp` backend produces. These properties pin that translation, the
address and port resolution in `esock_names`, and the message decoders that
association owners call on their own data path.
""".

-include_lib("proper/include/proper.hrl").
-include_lib("eunit/include/eunit.hrl").
-include_lib("kernel/include/inet_sctp.hrl").
-include_lib("esock/src/esock.hrl").

-define(NUMTESTS, 1000).

-export([
    prop_ppid_byte_order_round_trips/0,
    prop_send_parameters_survive_a_round_trip/0,
    prop_notifications_keep_their_association/0,
    prop_notification_translation_never_crashes/0,
    prop_a_partial_delivery_abort_reads_as_gen_sctp_reports_it/0,
    prop_messages_are_classified_by_shape/0,
    prop_a_split_message_is_joined_back_together/0,
    prop_notifications_are_never_buffered/0,
    prop_an_abandoned_message_is_discarded/0,
    prop_a_split_message_over_the_limit_is_refused/0,
    prop_received_data_keeps_its_payload_and_metadata/0,
    prop_missing_control_data_falls_back_to_the_association/0,
    prop_socket_names_require_one_local_port/0,
    prop_association_names_fall_back_to_defaults/0,
    prop_decode_agrees_with_decode_sctp/0,
    prop_foreign_messages_are_ignored/0
]).

proper_test_() ->
    {timeout, 300, ?_assertEqual([], proper:module(?MODULE, [{numtests, ?NUMTESTS}]))}.

%%%===================================================================
%%% Byte order
%%%===================================================================

-doc """
The PPID conversions are inverses over the whole 32-bit range.

SCTP carries the PPID in network order while the socket NIF hands it over
untouched, so esock swaps it in both directions. A mismatch would corrupt
every protocol identifier, including Diameter's 46.
""".
prop_ppid_byte_order_round_trips() ->
    ?FORALL(
        Value,
        oneof([integer(0, 16#FFFFFFFF), 46, 0, 16#FFFFFFFF]),
        esock_socket_api:network_to_host_32(esock_socket_api:host_to_network_32(Value)) =:=
            Value
    ).

%%%===================================================================
%%% Send parameters
%%%===================================================================

-doc """
Send parameters survive the record to map to record round trip.

`ssn`, `tsn` and `cumtsn` are receive-only and are deliberately not carried,
so they are excluded. An unset field becomes its documented default.
""".
prop_send_parameters_survive_a_round_trip() ->
    ?FORALL(
        Info,
        sndrcvinfo(),
        begin
            Restored = esock_socket_api:sndrcvinfo_record(
                esock_socket_api:sndrcvinfo_map(Info), undefined
            ),
            Restored =:=
                #sctp_sndrcvinfo{
                    stream = zero_default(Info#sctp_sndrcvinfo.stream),
                    ssn = 0,
                    flags = list_default(Info#sctp_sndrcvinfo.flags),
                    ppid = zero_default(Info#sctp_sndrcvinfo.ppid),
                    context = zero_default(Info#sctp_sndrcvinfo.context),
                    timetolive = zero_default(Info#sctp_sndrcvinfo.timetolive),
                    tsn = 0,
                    cumtsn = 0,
                    assoc_id = zero_default(Info#sctp_sndrcvinfo.assoc_id)
                }
        end
    ).

%%%===================================================================
%%% Notifications
%%%===================================================================

-doc "Every notification names the association it belongs to.".
prop_notifications_keep_their_association() ->
    ?FORALL(
        Notification,
        esock_gen:notification(),
        begin
            Record = translate(Notification),
            assoc_id_of(Record) =:= maps:get(assoc_id, Notification)
        end
    ).

-doc """
An unknown or malformed notification is passed through, never crashed on.

A notification of a known type whose fields are missing is the case that
matters: esock claims to recognise it, so it takes the clause that reads
the fields rather than the pass-through clause at the end.
""".
prop_notification_translation_never_crashes() ->
    ?FORALL(
        Notification,
        oneof([
            esock_gen:notification(),
            esock_gen:malformed_notification(),
            ?LET(Map, map(atom(), any()), Map),
            any()
        ]),
        try translate(Notification) of
            _Record ->
                true
        catch
            Class:Reason ->
                ?WHENFAIL(
                    io:format("~p raised ~p:~p~n", [Notification, Class, Reason]),
                    false
                )
        end
    ).

-doc """
A partial delivery abort reads as the record `gen_sctp` reports for it.

The OTP 29 socket NIF reports the event under another type name than
`socket` documents, and with the kernel's number for the indication, so
both have to be translated before a caller sees the event.
""".
prop_a_partial_delivery_abort_reads_as_gen_sctp_reports_it() ->
    ?FORALL(
        Notification,
        esock_gen:partial_delivery_notification(),
        equals(
            #sctp_pdapi_event{
                indication = partial_delivery_aborted,
                assoc_id = maps:get(assoc_id, Notification)
            },
            translate(Notification)
        )
    ).

%%%===================================================================
%%% Received messages
%%%===================================================================

-doc "A received map is data, an event, or ignored, decided only by its shape.".
prop_messages_are_classified_by_shape() ->
    ?FORALL(
        {Message, AssocId},
        {oneof([esock_gen:msg_recv(), any()]), esock_gen:assoc_id()},
        case esock_socket_api:socket_message(Message, AssocId) of
            {ok, {event, _Addr, _Port, _Event}} ->
                is_map(Message) andalso maps:is_key(notification, Message);
            {ok, {data, _Addr, _Port, _Info, _Data}} ->
                is_map(Message) andalso
                    maps:is_key(iov, Message) andalso maps:is_key(ctrl, Message);
            ignore ->
                not is_map(Message) orelse
                    not (maps:is_key(notification, Message) orelse
                        (maps:is_key(iov, Message) andalso maps:is_key(ctrl, Message)))
        end
    ).

-doc """
A message split over several reads is joined back into the original.

`socket:recvmsg/5` returns at most one read buffer at a time and marks
only the last piece with `eor`. Every earlier piece is withheld, and the
message finally delivered carries all of the bytes in order together with
the address and send parameters of the first piece.
""".
prop_a_split_message_is_joined_back_together() ->
    ?FORALL(
        Pieces,
        non_empty(list(binary())),
        begin
            Socket = make_ref(),
            Results = [
                esock_socket_api:reassemble(Socket, Message)
             || Message <- split_message(Pieces)
            ],
            {Withheld, [Last]} = lists:split(length(Results) - 1, Results),
            {ok, Joined} = Last,
            conjunction([
                {earlier_pieces_are_withheld, equals([partial || _ <- Withheld], Withheld)},
                {all_bytes_in_order,
                    equals(
                        iolist_to_binary(Pieces),
                        iolist_to_binary(maps:get(iov, Joined))
                    )},
                {metadata_comes_from_the_first_piece,
                    equals(0, maps:get(stream, control_value(Joined)))}
            ])
        end
    ).

-doc """
A notification is delivered as it stands, never withheld as a fragment.

SCTP notifications share the socket with data but are always complete in
themselves, so one arriving in the middle of a split message must be
handed over unchanged rather than joined to the pieces being held. What
it does to those pieces is a separate question, settled by
`prop_an_abandoned_message_is_discarded/0`.
""".
prop_notifications_are_never_buffered() ->
    ?FORALL(
        {Notification, Pieces},
        {esock_gen:notification(), non_empty(list(binary()))},
        begin
            Socket = make_ref(),
            [First | Rest] = split_message(Pieces ++ [<<"trailing">>]),
            partial = esock_socket_api:reassemble(Socket, First),
            PassedThrough = esock_socket_api:reassemble(
                Socket, #{notification => Notification}
            ),
            %% End the record so no held pieces are left behind, whether
            %% or not the notification already discarded them.
            _Finished = [esock_socket_api:reassemble(Socket, Message) || Message <- Rest],
            equals({ok, #{notification => Notification}}, PassedThrough)
        end
    ).

-doc """
Pieces of a message that will never finish are not sold as the next one.

SCTP aborts a partial delivery when the message it had started handing
up cannot complete, and losing or restarting the association ends it the
same way. Keeping the buffered pieces would prepend a fragment of an
abandoned message to the next complete record, and the caller would read
the result as one corrupt message. A notification that does not end
delivery must leave the pieces alone.
""".
prop_an_abandoned_message_is_discarded() ->
    ?FORALL(
        {{Notification, Abandons}, Started, Next},
        {delivery_notification(), non_empty(list(binary())), binary()},
        begin
            Socket = make_ref(),
            Buffered = lists:droplast(split_message(Started ++ [<<"never arrives">>])),
            [partial = esock_socket_api:reassemble(Socket, Piece) || Piece <- Buffered],
            {ok, _Passed} = esock_socket_api:reassemble(
                Socket, #{notification => Notification}
            ),
            [Complete] = split_message([Next]),
            {ok, Joined} = esock_socket_api:reassemble(Socket, Complete),
            Expected =
                case Abandons of
                    true -> Next;
                    false -> iolist_to_binary(Started ++ [Next])
                end,
            ?WHENFAIL(
                io:format("after ~p the next message was wrong~n", [Notification]),
                equals(Expected, iolist_to_binary(maps:get(iov, Joined)))
            )
        end
    ).

-doc """
A message held in pieces is joined up to 16 MiB and refused beyond it.

Every held piece stays in memory until the record ends, so a peer that
never ends one would otherwise grow the buffer without bound. Crossing
the limit drops what was held, and the next message starts clean.
""".
prop_a_split_message_over_the_limit_is_refused() ->
    Limit = 16 * 1024 * 1024,
    AtLimit = binary:copy(<<0>>, Limit),
    ?FORALL(
        {Cut, Extra, Next},
        {range(0, Limit), non_empty(binary()), binary()},
        begin
            Socket = make_ref(),
            <<Head:Cut/binary, Tail/binary>> = AtLimit,
            [First, Second] = split_message([Head, Tail]),
            partial = esock_socket_api:reassemble(Socket, First),
            {ok, Joined} = esock_socket_api:reassemble(Socket, Second),
            [Start, Over] = split_message([AtLimit, Extra]),
            partial = esock_socket_api:reassemble(Socket, Start),
            Refused = esock_socket_api:reassemble(Socket, Over),
            [Complete] = split_message([Next]),
            {ok, After} = esock_socket_api:reassemble(Socket, Complete),
            conjunction([
                {joined_at_the_limit, equals(Limit, iolist_size(maps:get(iov, Joined)))},
                {refused_over_the_limit, equals({error, {message_too_large, Limit}}, Refused)},
                {next_message_starts_clean, equals(Next, iolist_to_binary(maps:get(iov, After)))}
            ])
        end
    ).

-doc "Payload bytes and send parameters reach the caller unchanged.".
prop_received_data_keeps_its_payload_and_metadata() ->
    ?FORALL(
        {Data, Ctrl, AssocId},
        {binary(), esock_gen:sndrcv_ctrl(), esock_gen:assoc_id()},
        begin
            Message = #{
                addr => #{family => inet, addr => {127, 0, 0, 2}, port => 2905},
                iov => [Data],
                ctrl => [Ctrl],
                flags => [eor]
            },
            Sent = maps:get(value, Ctrl),
            {ok, {data, Address, Port, Info, Received}} =
                esock_socket_api:socket_message(Message, AssocId),
            Address =:= {127, 0, 0, 2} andalso
                Port =:= 2905 andalso
                Received =:= Data andalso
                Info#sctp_sndrcvinfo.stream =:= maps:get(stream, Sent) andalso
                Info#sctp_sndrcvinfo.context =:= maps:get(context, Sent) andalso
                Info#sctp_sndrcvinfo.assoc_id =:= maps:get(assoc_id, Sent)
        end
    ).

-doc "Data that arrives without control information still names its association.".
prop_missing_control_data_falls_back_to_the_association() ->
    ?FORALL(
        AssocId,
        oneof([undefined, esock_gen:assoc_id()]),
        begin
            Info = esock_socket_api:receive_info([], AssocId),
            Expected =
                case AssocId of
                    undefined -> 0;
                    _ -> AssocId
                end,
            Info#sctp_sndrcvinfo.assoc_id =:= Expected
        end
    ).

%%%===================================================================
%%% Name resolution
%%%===================================================================

-doc "A shared socket reports one port, or reports why it cannot.".
prop_socket_names_require_one_local_port() ->
    ?FORALL(
        {Names, DefaultAddrs, DefaultPort},
        {list({esock_gen:ipv4(), integer(0, 65535)}), [{127, 0, 0, 1}], integer(0, 65535)},
        begin
            Ports = lists:usort([Port || {_Address, Port} <- Names]),
            case esock_names:socket({ok, Names}, DefaultAddrs, DefaultPort) of
                {ok, Addrs, Port} when Names =:= [] ->
                    {Addrs, Port} =:= {DefaultAddrs, DefaultPort};
                {ok, Addrs, Port} ->
                    Ports =:= [Port] andalso
                        Addrs =:= lists:usort([A || {A, _} <- Names]);
                {error, {inconsistent_local_ports, Names}} ->
                    length(Ports) > 1
            end
        end
    ).

-doc "An association always reports some address set and port, never an error.".
prop_association_names_fall_back_to_defaults() ->
    ?FORALL(
        {Result, DefaultAddrs, DefaultPort},
        {
            oneof([
                {ok, list({esock_gen:ipv4(), integer(0, 65535)})},
                {error, enotconn},
                {error, closed}
            ]),
            non_empty(list(esock_gen:ipv4())),
            integer(0, 65535)
        },
        begin
            {Addrs, Port} = esock_names:association(Result, DefaultAddrs, DefaultPort),
            case Result of
                {ok, [{_FirstAddr, FirstPort} | _] = Names} ->
                    Port =:= FirstPort andalso
                        Addrs =:= [A || {A, P} <- Names, P =:= FirstPort];
                _ ->
                    {Addrs, Port} =:= {DefaultAddrs, DefaultPort}
            end
        end
    ).

%%%===================================================================
%%% Association owner decoders
%%%===================================================================

-doc "`decode/2` is `decode_sctp/2` with the metadata spread into a map.".
prop_decode_agrees_with_decode_sctp() ->
    ?FORALL(
        {Address, Port, Info, Data},
        {esock_gen:ipv4(), integer(1, 65535), sndrcvinfo(), binary()},
        begin
            {Assoc, Socket} = gen_sctp_association(),
            Message = {sctp, Socket, Address, Port, {[Info], Data}},
            {ok, {data, Metadata, Payload}} = esock:decode(Assoc, Message),
            {ok, {data, RawAddress, RawPort, RawInfo, RawData}} =
                esock:decode_sctp(Assoc, Message),
            Payload =:= RawData andalso
                Payload =:= Data andalso
                maps:get(remote_addr, Metadata) =:= RawAddress andalso
                maps:get(remote_port, Metadata) =:= RawPort andalso
                maps:get(stream, Metadata) =:= RawInfo#sctp_sndrcvinfo.stream andalso
                maps:get(ppid, Metadata) =:= RawInfo#sctp_sndrcvinfo.ppid andalso
                maps:get(assoc_id, Metadata) =:= RawInfo#sctp_sndrcvinfo.assoc_id
        end
    ).

-doc "A message that does not belong to this association is ignored.".
prop_foreign_messages_are_ignored() ->
    ?FORALL(
        Message,
        oneof([
            any(),
            ?LET(
                {Address, Port, Data},
                {esock_gen:ipv4(), integer(1, 65535), binary()},
                {sctp, other_socket, Address, Port, {[], Data}}
            ),
            {tcp, other_socket, <<"data">>},
            {'$socket', other_socket, select, make_ref()}
        ]),
        begin
            {Assoc, _Socket} = gen_sctp_association(),
            esock:decode(Assoc, Message) =:= ignore andalso
                esock:decode_sctp(Assoc, Message) =:= ignore
        end
    ).

%%%===================================================================
%%% Helpers
%%%===================================================================

%% The event a received notification is reported as, through the same
%% translation the socket backend applies to what the NIF hands it.
translate(Notification) ->
    Message = #{notification => Notification, ctrl => [], flags => [notification]},
    {ok, {event, _Address, _Port, Event}} = esock_socket_api:socket_message(Message, undefined),
    Event.

%% A gen_sctp association reference. Decoding only pattern matches on the
%% socket term, so no socket has to be opened.
gen_sctp_association() ->
    Socket = this_socket,
    Assoc = #esock_assoc_ref{
        backend = gen_sctp,
        socket = Socket,
        assoc_id = 1,
        local_addrs = [{127, 0, 0, 1}],
        local_port = 3868,
        remote_addrs = [{127, 0, 0, 2}],
        remote_port = 3868
    },
    {Assoc, Socket}.

%% One message delivered as a sequence of reads. Only the last read ends
%% the record, and each piece carries its own position as the stream, so
%% the joined message can be checked to keep the first piece's metadata.
split_message(Pieces) ->
    Last = length(Pieces) - 1,
    [
        #{
            addr => #{family => inet, addr => {127, 0, 0, 2}, port => 2905},
            iov => [Piece],
            ctrl => [
                #{
                    level => sctp,
                    type => sndrcv,
                    value => #{stream => Index, ppid => 0, context => 0, assoc_id => 1}
                }
            ],
            flags =>
                case Index of
                    Last -> [eor];
                    _ -> []
                end
        }
     || {Index, Piece} <- lists:enumerate(0, Pieces)
    ].

control_value(#{ctrl := [#{value := Value} | _Rest]}) ->
    Value.

%% Notifications paired with whether SCTP abandons the message being
%% delivered when one arrives. The pairing states the protocol meaning
%% rather than asking the code under test what it thinks. A partial
%% delivery abort appears both as the OTP 29 socket NIF reports it on
%% Linux and as `socket` documents it.
delivery_notification() ->
    oneof([
        {
            #{
                '$esock_name' => sctp_notification,
                type => partial_delivery,
                flags => 0,
                indication => 0,
                assoc_id => 1,
                stream => 0,
                seq => 0
            },
            true
        },
        {#{type => partial_delivery_event, flags => 0, indication => 0, assoc_id => 1}, true},
        {#{type => assoc_change, state => comm_lost, assoc_id => 1}, true},
        {#{type => assoc_change, state => restart, assoc_id => 1}, true},
        {#{type => assoc_change, state => shutdown_comp, assoc_id => 1}, true},
        {#{type => assoc_change, state => comm_up, assoc_id => 1}, false},
        {#{type => shutdown_event, assoc_id => 1}, false},
        {#{type => adaptation_event, adaption_ind => 0, assoc_id => 1}, false},
        {#{type => peer_addr_change, state => addr_unreachable, assoc_id => 1}, false}
    ]).

sndrcvinfo() ->
    ?LET(
        {Stream, PPID, Context, TimeToLive, AssocId, Flags},
        {
            oneof([undefined, esock_gen:stream()]),
            oneof([undefined, esock_gen:ppid()]),
            oneof([undefined, integer(0, 1000)]),
            oneof([undefined, integer(0, 60000)]),
            oneof([undefined, esock_gen:assoc_id()]),
            oneof([undefined, [], [unordered], [unordered, eof]])
        },
        #sctp_sndrcvinfo{
            stream = Stream,
            ppid = PPID,
            context = Context,
            timetolive = TimeToLive,
            assoc_id = AssocId,
            flags = Flags
        }
    ).

zero_default(undefined) -> 0;
zero_default(Value) -> Value.

list_default(undefined) -> [];
list_default(Value) -> Value.

assoc_id_of(#sctp_assoc_change{assoc_id = Id}) -> Id;
assoc_id_of(#sctp_paddr_change{assoc_id = Id}) -> Id;
assoc_id_of(#sctp_send_failed{assoc_id = Id}) -> Id;
assoc_id_of(#sctp_remote_error{assoc_id = Id}) -> Id;
assoc_id_of(#sctp_shutdown_event{assoc_id = Id}) -> Id;
assoc_id_of(#sctp_adaptation_event{assoc_id = Id}) -> Id;
assoc_id_of(#sctp_pdapi_event{assoc_id = Id}) -> Id.
