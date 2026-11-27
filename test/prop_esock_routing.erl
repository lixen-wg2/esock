-module(prop_esock_routing).

-moduledoc """
Properties of peer registration and association routing.

Two predicates decide which caller owns an incoming association:

  * `routes_overlap/2` runs at registration time and compares two
    *configured* address sets.
  * `route_matches/2` runs at association time and compares one configured
    address set against the peer's *actual* address set.

The two are deliberately not equivalent. Registrations for `[A]` and `[B]`
on the same port do not overlap, because the configured sets are disjoint,
but a multihomed peer announcing `[A, B]` matches both. esock refuses to
guess which registration owns such a peer: delivering it to one of them
could hand a peer's traffic to another endpoint, which may belong to a
different tenant, so the association is dropped and both registrations are
named. These properties pin that refusal and its diagnosis.
""".

-include_lib("proper/include/proper.hrl").
-include_lib("eunit/include/eunit.hrl").

-define(NUMTESTS, 1000).

-export([
    prop_route_overlap_is_reflexive_and_symmetric/0,
    prop_wildcards_overlap_everything/0,
    prop_address_overlap_is_set_intersection/0,
    prop_route_matching_grows_with_the_peer_address_set/0,
    prop_a_matching_route_overlaps_itself_as_a_registration/0,
    prop_conflicting_route_returns_an_overlapping_route/0,
    prop_take_matching_route_removes_only_the_match/0,
    prop_ambiguity_is_reported_rather_than_guessed/0,
    prop_ambiguity_names_every_registration_that_matched/0,
    prop_a_peer_spanning_two_registrations_is_refused/0,
    prop_take_first_removes_the_earliest_match/0,
    prop_take_last_removes_the_latest_match/0,
    prop_take_first_and_take_last_agree_on_single_matches/0
]).

proper_test_() ->
    {timeout, 300, ?_assertEqual([], proper:module(?MODULE, [{numtests, ?NUMTESTS}]))}.

%%%===================================================================
%%% Registration-time overlap
%%%===================================================================

-doc "A registration always overlaps itself, and overlap does not depend on order.".
prop_route_overlap_is_reflexive_and_symmetric() ->
    ?FORALL(
        {A, B},
        {route(), route()},
        esock_socket:routes_overlap(A, A) andalso
            esock_socket:routes_overlap(B, B) andalso
            esock_socket:routes_overlap(A, B) =:= esock_socket:routes_overlap(B, A)
    ).

-doc "A wildcard registration overlaps every other registration.".
prop_wildcards_overlap_everything() ->
    ?FORALL(
        Other,
        route(),
        begin
            {_Addrs, Port} = esock_socket:test_route_selection(Other),
            AnyPeer = esock_socket:test_route(any, any),
            AnyAddress = esock_socket:test_route(any, Port),
            esock_socket:routes_overlap(AnyPeer, Other) andalso
                esock_socket:routes_overlap(AnyAddress, Other)
        end
    ).

-doc "Two concrete address sets overlap exactly when they intersect.".
prop_address_overlap_is_set_intersection() ->
    ?FORALL(
        {A, B},
        {non_empty(list(esock_gen:ipv4())), non_empty(list(esock_gen:ipv4()))},
        begin
            Intersects = [X || X <- A, lists:member(X, B)] =/= [],
            esock_socket:addresses_overlap(A, B) =:= Intersects
        end
    ).

-doc "`conflicting_route/2` names a route that really overlaps, or none does.".
prop_conflicting_route_returns_an_overlapping_route() ->
    ?FORALL(
        {New, Existing},
        {route(), list(route())},
        case esock_socket:conflicting_route(New, Existing) of
            false ->
                lists:all(
                    fun(Route) -> not esock_socket:routes_overlap(New, Route) end,
                    Existing
                );
            Conflict ->
                esock_socket:routes_overlap(New, Conflict) andalso
                    lists:member(ref_of(Conflict), [ref_of(R) || R <- Existing])
        end
    ).

%%%===================================================================
%%% Association-time matching
%%%===================================================================

-doc """
Matching is monotone in the peer address set.

A multihomed peer announces more addresses than a singlehomed one, so a
route that matches an association must still match it after the peer
announces an additional address.
""".
prop_route_matching_grows_with_the_peer_address_set() ->
    ?FORALL(
        {Route, Info, Extra},
        {route(), esock_gen:association_info(), esock_gen:ipv4()},
        begin
            Wider = Info#{
                remote_addrs => lists:usort([Extra | maps:get(remote_addrs, Info)])
            },
            not esock_socket:route_matches(Route, Info) orelse
                esock_socket:route_matches(Route, Wider)
        end
    ).

-doc """
A route that matches an association also conflicts with a registration for
exactly that association, so the two predicates agree on the simple case.
""".
prop_a_matching_route_overlaps_itself_as_a_registration() ->
    ?FORALL(
        {Route, Info},
        {route(), esock_gen:association_info()},
        begin
            AsRegistration = esock_socket:test_route(
                maps:get(remote_addrs, Info), maps:get(remote_port, Info)
            ),
            not esock_socket:route_matches(Route, Info) orelse
                esock_socket:routes_overlap(Route, AsRegistration)
        end
    ).

-doc "Dispatching consumes exactly the matched registration and keeps the rest in order.".
prop_take_matching_route_removes_only_the_match() ->
    ?FORALL(
        {Routes, Info},
        {list(route()), esock_gen:association_info()},
        begin
            Matching = [R || R <- Routes, esock_socket:route_matches(R, Info)],
            case esock_socket:take_matching_route(Info, Routes) of
                false ->
                    Matching =:= [];
                {error, {ambiguous_peer, _Conflicting}} ->
                    length(Matching) > 1;
                {value, Route, Rest} ->
                    [ref_of(Route)] =:= [ref_of(R) || R <- Matching] andalso
                        refs(Rest) =:= refs(Routes) -- [ref_of(Route)]
            end
        end
    ).

-doc "An association that two registrations could own is never silently given to one.".
prop_ambiguity_is_reported_rather_than_guessed() ->
    ?FORALL(
        {Routes, Info},
        {list(route()), esock_gen:association_info()},
        begin
            Matching = [R || R <- Routes, esock_socket:route_matches(R, Info)],
            case length(Matching) > 1 of
                true ->
                    case esock_socket:take_matching_route(Info, Routes) of
                        {error, {ambiguous_peer, _Conflicting}} -> true;
                        Other -> {unexpected, Other}
                    end;
                false ->
                    true
            end
        end
    ).

-doc """
An ambiguous association names every registration that could own it.

esock refuses to guess, so the peer does not come up at all. The operator
has to be able to see which registrations collided, because the usual
cause is one multihomed peer described by two registrations, and the only
fix is in the configuration.
""".
prop_ambiguity_names_every_registration_that_matched() ->
    ?FORALL(
        {Routes, Info},
        {list(route()), esock_gen:association_info()},
        begin
            Matching = [R || R <- Routes, esock_socket:route_matches(R, Info)],
            case esock_socket:take_matching_route(Info, Routes) of
                {error, {ambiguous_peer, Conflicting}} ->
                    refs(Conflicting) =:= refs(Matching);
                _Other ->
                    length(Matching) =< 1
            end
        end
    ).

-doc """
One multihomed peer described by two registrations is refused, not shared.

Both registrations are legal on their own and `register_peer/2` accepts
both, because their configured address sets are disjoint. A peer that
announces an address from each matches both. The association is refused
and both registrations are reported, so the operator can merge them into
one registration carrying all of the peer's addresses.
""".
prop_a_peer_spanning_two_registrations_is_refused() ->
    ?FORALL(
        {AddressA, AddressB, Port},
        {esock_gen:ipv4(), esock_gen:ipv4(), esock_gen:remote_port()},
        ?IMPLIES(
            AddressA =/= AddressB,
            begin
                RouteA = esock_socket:test_route([AddressA], Port),
                RouteB = esock_socket:test_route([AddressB], Port),
                Info = association_info([AddressA, AddressB], Port),
                Accepted = esock_socket:conflicting_route(RouteB, [RouteA]) =:= false,
                Refused =
                    esock_socket:take_matching_route(Info, [RouteA, RouteB]) =:=
                        {error, {ambiguous_peer, [RouteA, RouteB]}},
                Accepted andalso Refused
            end
        )
    ).

%%%===================================================================
%%% List helpers used for routes, pendings and connects
%%%===================================================================

prop_take_first_removes_the_earliest_match() ->
    ?FORALL(
        {Items, Wanted},
        {list(integer(0, 5)), integer(0, 5)},
        begin
            Predicate = fun(Item) -> Item =:= Wanted end,
            case esock_socket:take_first(Predicate, Items) of
                false ->
                    not lists:member(Wanted, Items);
                {value, Value, Rest} ->
                    Index = index_of(Wanted, Items),
                    Value =:= Wanted andalso
                        Rest =:= delete_at(Index, Items)
            end
        end
    ).

prop_take_last_removes_the_latest_match() ->
    ?FORALL(
        {Items, Wanted},
        {list(integer(0, 5)), integer(0, 5)},
        begin
            Predicate = fun(Item) -> Item =:= Wanted end,
            case esock_socket:take_last(Predicate, Items) of
                false ->
                    not lists:member(Wanted, Items);
                {value, Value, Rest} ->
                    Index = length(Items) - 1 - index_of(Wanted, lists:reverse(Items)),
                    Value =:= Wanted andalso
                        Rest =:= delete_at(Index, Items)
            end
        end
    ).

prop_take_first_and_take_last_agree_on_single_matches() ->
    ?FORALL(
        {Items, Wanted},
        {list(integer(0, 5)), integer(0, 5)},
        ?IMPLIES(
            length([I || I <- Items, I =:= Wanted]) =< 1,
            begin
                Predicate = fun(Item) -> Item =:= Wanted end,
                esock_socket:take_first(Predicate, Items) =:=
                    esock_socket:take_last(Predicate, Items)
            end
        )
    ).

%%%===================================================================
%%% Helpers
%%%===================================================================

route() ->
    ?LET(
        {Addrs, Port},
        esock_gen:peer_selection(),
        esock_socket:test_route(Addrs, Port)
    ).

ref_of(Route) ->
    esock_socket:test_route_ref(Route).

refs(Routes) ->
    [ref_of(Route) || Route <- Routes].

association_info(RemoteAddrs, RemotePort) ->
    #{
        local_addrs => [{127, 0, 0, 1}],
        local_port => 3868,
        remote_addrs => RemoteAddrs,
        remote_port => RemotePort,
        inbound_streams => 1,
        outbound_streams => 1
    }.

index_of(Wanted, Items) ->
    index_of(Wanted, Items, 0).

index_of(Wanted, [Wanted | _Rest], Index) -> Index;
index_of(Wanted, [_Other | Rest], Index) -> index_of(Wanted, Rest, Index + 1).

delete_at(Index, Items) ->
    {Before, [_Removed | After]} = lists:split(Index, Items),
    Before ++ After.
