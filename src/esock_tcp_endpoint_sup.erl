-module(esock_tcp_endpoint_sup).

-moduledoc false.

%% Supervises the emulated SCTP endpoints. It starts after the registry that
%% knows them, so that a registry restart also stops them rather than leave
%% endpoints that no registry knows bound to their ports.

-behaviour(supervisor).

-export([start_link/0, start_endpoint/3]).
-export([init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-spec start_endpoint(inet | inet6, [inet:ip_address()], inet:port_number()) ->
    {ok, pid()} | {error, term()}.
start_endpoint(Family, Addrs, Port) ->
    supervisor:start_child(?MODULE, [{Family, Addrs, Port}]).

init([]) ->
    Child = #{
        id => esock_tcp_endpoint,
        start => {esock_tcp_endpoint, start_link, []},
        restart => temporary,
        shutdown => 5000,
        type => worker,
        modules => [esock_tcp_endpoint]
    },
    {ok, {#{strategy => simple_one_for_one}, [Child]}}.
