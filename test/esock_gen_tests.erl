-module(esock_gen_tests).

-moduledoc """
Guards on the shared generators.

A generator written inside a map literal is never evaluated by PropEr and
reaches the code under test as a `'$type'` term, which silently weakens
every property that uses it. These tests sample each generator and reject
that mistake.
""".

-include_lib("eunit/include/eunit.hrl").

-define(SAMPLES, 200).

generators_produce_plain_terms_test_() ->
    [
        {atom_to_list(Name), ?_assert(all_plain(Name))}
     || Name <- generators()
    ].

generators() ->
    [
        ipv4,
        ipv6,
        ip_address,
        configured_address,
        address_set,
        local_port,
        remote_port,
        peer_port,
        assoc_id,
        stream,
        ppid,
        sctp_option,
        sctp_options,
        reserved_option,
        open_options,
        peer_options,
        connect_options,
        peer_selection,
        association_info,
        backend,
        active_mode,
        sndrcv_ctrl,
        notification,
        partial_delivery_notification,
        msg_recv
    ].

all_plain(Name) ->
    lists:all(
        fun(_) ->
            {ok, Value} = proper_gen:pick(esock_gen:Name()),
            esock_gen:is_plain_term(Value) orelse erlang:error({not_plain, Name, Value})
        end,
        lists:seq(1, ?SAMPLES)
    ).
