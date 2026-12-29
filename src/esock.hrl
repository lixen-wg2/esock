%% `is_list/1` also accepts an improper list, which fails this guard.
-define(IS_PROPER_LIST(Term), (is_list(Term) andalso length(Term) >= 0)).

-record(esock_socket_ref, {
    pid :: pid(),
    lease :: reference()
}).

%% The gen_sctp backend covers kernel SCTP and SCTP emulated over TCP. A
%% gen_tcp connection has no association id and no streams.
-record(esock_assoc_ref, {
    backend = gen_sctp :: gen_sctp | socket | gen_tcp,
    socket :: esock_gen_sctp:socket() | socket:socket() | gen_tcp:socket(),
    assoc_id :: gen_sctp:assoc_id() | undefined,
    local_addrs = [] :: [inet:ip_address()],
    local_port :: inet:port_number(),
    remote_addrs = [] :: [inet:ip_address()],
    remote_port :: inet:port_number(),
    inbound_streams = 0 :: non_neg_integer(),
    outbound_streams = 0 :: non_neg_integer()
}).

%% Refining both fields preserves the backend/socket relationship.
-type esock_assoc() ::
    #esock_assoc_ref{
        backend :: gen_sctp, socket :: esock_gen_sctp:socket(), assoc_id :: gen_sctp:assoc_id()
    }
    | #esock_assoc_ref{backend :: socket, socket :: socket:socket(), assoc_id :: integer()}
    | #esock_assoc_ref{backend :: gen_tcp, socket :: gen_tcp:socket(), assoc_id :: undefined}.
