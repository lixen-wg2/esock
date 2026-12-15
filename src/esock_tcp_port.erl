-module(esock_tcp_port).

-moduledoc false.

%% Stands in for the port of an emulated SCTP socket. Like a port, it is
%% linked to the socket owner, and it terminates when the owner does or when
%% the socket is closed. The endpoint is linked to it and closes the socket
%% when it terminates.

-export([start_link/1, set_owner/2, close/1]).
-export([init/2]).

-spec start_link(pid()) -> pid().
start_link(Owner) ->
    proc_lib:spawn_link(?MODULE, init, [self(), Owner]).

%% Moves the link to a new owner. Returns once the link is in place.
-spec set_owner(pid(), pid()) -> ok.
set_owner(Port, Owner) ->
    MRef = erlang:monitor(process, Port),
    Port ! {set_owner, self(), MRef, Owner},
    receive
        {MRef, ok} ->
            erlang:demonitor(MRef, [flush]),
            ok;
        {'DOWN', MRef, process, Port, _} ->
            ok
    end.

-spec close(pid()) -> ok.
close(Port) ->
    Port ! close,
    ok.

-spec init(pid(), pid()) -> no_return().
init(Endpoint, Owner) ->
    process_flag(trap_exit, true),
    link(Owner),
    loop(Endpoint, Owner).

loop(Endpoint, Owner) ->
    receive
        {'EXIT', Owner, _} ->
            exit(normal);
        {'EXIT', Endpoint, Reason} ->
            exit(Reason);
        {'EXIT', _, _} ->
            loop(Endpoint, Owner);
        {set_owner, From, Ref, NewOwner} ->
            unlink(Owner),
            link(NewOwner),
            From ! {Ref, ok},
            loop(Endpoint, NewOwner);
        close ->
            exit(normal)
    end.
