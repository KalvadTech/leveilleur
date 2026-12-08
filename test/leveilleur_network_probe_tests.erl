-module(leveilleur_network_probe_tests).

-include_lib("eunit/include/eunit.hrl").
-include_lib("kernel/src/inet_dns.hrl").

tcp_probe_test_() ->
    [
        {"connect and match banner", fun tcp_banner/0},
        {"reject unexpected banner", fun tcp_bad_banner/0},
        {"friendly refused connection", fun tcp_refused/0}
    ].

dns_probe_test_() ->
    [
        {"match A answer", fun dns_a/0},
        {"report missing answer", fun dns_missing/0},
        {"report NXDOMAIN", fun dns_nxdomain/0},
        {"join TXT answer", fun dns_txt/0}
    ].

tcp_banner() ->
    {Port, _Server} = tcp_server(<<"SSH-2.0-LeVeilleur\r\n">>),
    Result = leveilleur_probe_tcp:check(tcp_config(Port, <<"SSH-2.0">>), 500),
    ?assertMatch({ok, #{connected := true, banner_bytes := 20}}, Result).

tcp_bad_banner() ->
    {Port, _Server} = tcp_server(<<"welcome">>),
    Result = leveilleur_probe_tcp:check(tcp_config(Port, <<"ready">>), 500),
    ?assertMatch(
        {down, <<"TCP banner does not contain expected text">>, #{connected := true}}, Result
    ).

tcp_refused() ->
    {ok, Listener} = gen_tcp:listen(0, [{ip, {127, 0, 0, 1}}]),
    {ok, {_, Port}} = inet:sockname(Listener),
    ok = gen_tcp:close(Listener),
    ?assertMatch(
        {down, econnrefused, #{connected := false}},
        leveilleur_probe_tcp:check(tcp_config(Port, <<>>), 500)
    ),
    {down, _Latency, Reason, _Metrics} = leveilleur_probe:run(tcp, tcp_config(Port, <<>>), 500),
    ?assertEqual(
        <<"connection refused (127.0.0.1:", (integer_to_binary(Port))/binary, ")">>, Reason
    ).

tcp_config(Port, Banner) ->
    #{host => <<"127.0.0.1">>, port => Port, banner_contains => Banner}.

tcp_server(Banner) ->
    {ok, Listener} = gen_tcp:listen(0, [
        binary, {packet, raw}, {active, false}, {ip, {127, 0, 0, 1}}
    ]),
    {ok, {_, Port}} = inet:sockname(Listener),
    Server = spawn(fun() ->
        {ok, Socket} = gen_tcp:accept(Listener, 1000),
        ok = gen_tcp:send(Socket, Banner),
        timer:sleep(50),
        gen_tcp:close(Socket),
        gen_tcp:close(Listener)
    end),
    {Port, Server}.

dns_a() ->
    {Port, Server} = dns_server(0, a, {192, 0, 2, 10}),
    Result = leveilleur_probe_dns:check(dns_config(a, [<<"192.0.2.10">>], Port), 500),
    ?assertEqual({ok, #{answers => [<<"192.0.2.10">>], answer_count => 1}}, Result),
    wait_dns(Server).

dns_missing() ->
    {Port, Server} = dns_server(0, a, {192, 0, 2, 10}),
    {down, Reason, Metrics} = leveilleur_probe_dns:check(
        dns_config(a, [<<"192.0.2.11">>], Port), 500
    ),
    ?assertEqual(1, maps:get(answer_count, Metrics)),
    ?assertNotEqual(nomatch, binary:match(Reason, <<"192.0.2.11">>)),
    wait_dns(Server).

dns_nxdomain() ->
    {Port, Server} = dns_server(3, a, undefined),
    ?assertMatch(
        {down, nxdomain, #{answer_count := 0}},
        leveilleur_probe_dns:check(dns_config(a, [], Port), 500)
    ),
    wait_dns(Server).

dns_txt() ->
    {Port, Server} = dns_server(0, txt, ["v=spf1", " -all"]),
    Result = leveilleur_probe_dns:check(dns_config(txt, [<<"v=spf1 -all">>], Port), 500),
    ?assertEqual({ok, #{answers => [<<"v=spf1 -all">>], answer_count => 1}}, Result),
    wait_dns(Server).

dns_config(Type, Expected, Port) ->
    #{
        name => <<"example.test">>,
        query_type => Type,
        expected => Expected,
        server => <<"127.0.0.1">>,
        port => Port
    }.

dns_server(Rcode, Type, Data) ->
    Parent = self(),
    Server = spawn_link(fun() ->
        {ok, Socket} = gen_udp:open(0, [binary, {active, true}, {ip, {127, 0, 0, 1}}]),
        {ok, {_, Port}} = inet:sockname(Socket),
        Parent ! {dns_port, self(), Port},
        receive
            {udp, Socket, Peer, PeerPort, Packet} ->
                {ok, Query} = inet_dns:decode(Packet),
                Header = Query#dns_rec.header,
                Answers =
                    case Rcode of
                        0 ->
                            [
                                #dns_rr{
                                    domain = "example.test",
                                    type = Type,
                                    class = in,
                                    ttl = 60,
                                    data = Data
                                }
                            ];
                        _ ->
                            []
                    end,
                Response = Query#dns_rec{
                    header = Header#dns_header{qr = true, aa = true, rcode = Rcode},
                    anlist = Answers
                },
                ok = gen_udp:send(Socket, Peer, PeerPort, inet_dns:encode(Response)),
                Parent ! {dns_done, self()}
        after 2000 ->
            Parent ! {dns_timeout, self()}
        end,
        gen_udp:close(Socket)
    end),
    Port =
        receive
            {dns_port, Server, Value} -> Value
        after 1000 -> error(dns_server_start_timeout)
        end,
    {Port, Server}.

wait_dns(Server) ->
    receive
        {dns_done, Server} -> ok
    after 1000 -> error(dns_server_reply_timeout)
    end.
