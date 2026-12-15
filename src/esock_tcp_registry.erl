-module(esock_tcp_registry).

-moduledoc false.

%% Keeps track of the emulated SCTP endpoints by local address set and
%% port, so that sockets that bind the same addresses share one endpoint, as
%% SCTP sockets with reuseaddr share a port. An endpoint without sockets and
%% associations is stopped.

-behaviour(gen_server).

-export([start_link/0, open/6]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-record(endpoint, {
    family :: inet | inet6,
    addrs :: [inet:ip_address()],
    port :: inet:port_number(),
    monitor :: reference()
}).

-spec start_link() -> {ok, pid()} | {error, term()}.
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

%% Opens a socket owned by Owner. While the registry is down, as when its
%% supervisor restarts it, the open fails as esock_registry:acquire/2 does.
-spec open(
    inet | inet6,
    [inet:ip_address()],
    inet:port_number(),
    seqpacket | stream,
    map(),
    pid()
) -> {ok, esock_tcp:socket()} | {error, term()}.
open(Family, Addrs, Port, Type, Opts, Owner) ->
    try gen_server:call(?MODULE, {open, Family, Addrs, Port, Type, Opts, Owner}, infinity) of
        Reply -> Reply
    catch
        exit:{noproc, _} -> {error, socket_stopping};
        exit:{normal, _} -> {error, socket_stopping};
        exit:{shutdown, _} -> {error, socket_stopping}
    end.

init([]) ->
    {ok, #{}}.

handle_call({open, Family, Addrs, Port, Type, Opts, Owner}, _From, Endpoints) ->
    case find(Family, Addrs, Port, Endpoints) of
        {same, Pid} ->
            try esock_tcp_endpoint:add_socket(Pid, Owner, Type, Opts) of
                Reply -> {reply, Reply, Endpoints}
            catch
                exit:_ -> start(Family, Addrs, Port, Type, Opts, Owner, forget(Pid, Endpoints))
            end;
        {overlap, Pids} ->
            %% Addresses that overlap those of other endpoints can be bound
            %% once none of those endpoints has sockets left. Their
            %% associations that are still shutting down are aborted.
            case lists:any(fun esock_tcp_endpoint:in_use/1, Pids) of
                true ->
                    {reply, {error, eaddrinuse}, Endpoints};
                false ->
                    _ = [ok = esock_tcp_endpoint:kill(Pid) || Pid <- Pids],
                    Rest = lists:foldl(fun forget/2, Endpoints, Pids),
                    start(Family, Addrs, Port, Type, Opts, Owner, Rest)
            end;
        none ->
            start(Family, Addrs, Port, Type, Opts, Owner, Endpoints)
    end.

handle_cast({idle, Pid}, Endpoints) ->
    case esock_tcp_endpoint:stop_if_idle(Pid) of
        stopped -> {noreply, forget(Pid, Endpoints)};
        busy -> {noreply, Endpoints}
    end;
handle_cast(_Msg, Endpoints) ->
    {noreply, Endpoints}.

handle_info({'DOWN', _MRef, process, Pid, _Reason}, Endpoints) ->
    {noreply, maps:remove(Pid, Endpoints)};
handle_info(_Info, Endpoints) ->
    {noreply, Endpoints}.

start(Family, Addrs, Port, Type, Opts, Owner, Endpoints) ->
    case esock_tcp_endpoint:start(Family, Addrs, Port) of
        {ok, Pid, ActualPort} ->
            Endpoint = #endpoint{
                family = Family,
                addrs = Addrs,
                port = ActualPort,
                monitor = erlang:monitor(process, Pid)
            },
            Reply = esock_tcp_endpoint:add_socket(Pid, Owner, Type, Opts),
            {reply, Reply, maps:put(Pid, Endpoint, Endpoints)};
        {error, _} = Error ->
            {reply, Error, Endpoints}
    end.

forget(Pid, Endpoints) ->
    case maps:take(Pid, Endpoints) of
        {#endpoint{monitor = MRef}, Rest} ->
            erlang:demonitor(MRef, [flush]),
            Rest;
        error ->
            Endpoints
    end.

%% Port 0 binds an ephemeral port, which never clashes.
find(_Family, _Addrs, 0, _Endpoints) ->
    none;
find(Family, Addrs, Port, Endpoints) ->
    Matches = [
        {Pid, E}
     || {Pid, #endpoint{family = F, port = P} = E} <- maps:to_list(Endpoints),
        F =:= Family,
        P =:= Port
    ],
    case [Pid || {Pid, E} <- Matches, lists:sort(E#endpoint.addrs) =:= lists:sort(Addrs)] of
        [Pid | _] ->
            {same, Pid};
        [] ->
            case [Pid || {Pid, E} <- Matches, overlaps(E#endpoint.addrs, Addrs)] of
                [] -> none;
                Pids -> {overlap, Pids}
            end
    end.

overlaps(As, Bs) ->
    lists:any(fun is_any/1, As ++ Bs) orelse [A || A <- As, lists:member(A, Bs)] =/= [].

is_any({0, 0, 0, 0}) -> true;
is_any({0, 0, 0, 0, 0, 0, 0, 0}) -> true;
is_any(_) -> false.
