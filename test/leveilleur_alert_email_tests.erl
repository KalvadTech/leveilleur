-module(leveilleur_alert_email_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

smtp_options_test_() ->
    [
        {"passes TLS options for STARTTLS", fun smtp_tls_options/0},
        {"passes TLS options for implicit TLS", fun smtp_ssl_options/0}
    ].

smtp_tls_options() ->
    Options = leveilleur_alert_email:smtp_options(#{relay => <<"smtp.example.test">>}),
    ?assertEqual([], proplists:get_value(sockopts, Options)),
    assert_ssl_options(proplists:get_value(tls_options, Options), "smtp.example.test").

smtp_ssl_options() ->
    Options = leveilleur_alert_email:smtp_options(#{
        relay => <<"smtp.example.test">>, ssl => true, tls => never
    }),
    ?assertEqual(true, proplists:get_value(ssl, Options)),
    SslOptions = proplists:get_value(tls_options, Options),
    ?assertEqual(SslOptions, proplists:get_value(sockopts, Options)),
    assert_ssl_options(SslOptions, "smtp.example.test").

assert_ssl_options(SslOptions, Relay) ->
    ?assertEqual(3, proplists:get_value(depth, SslOptions)),
    ?assertEqual(Relay, proplists:get_value(server_name_indication, SslOptions)),
    ?assertNotEqual([], proplists:get_value(cacerts, SslOptions)),
    [{match_fun, MatchFun}] = proplists:get_value(customize_hostname_check, SslOptions),
    ?assert(is_function(MatchFun, 2)).

alert_email_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        fun(State) -> {"sends a multipart message", fun() -> delivered(State) end} end,
        fun(State) -> {"reports a refused recipient", fun() -> refused(State) end} end
    ]}.

delivered(#{port := Port, server := Server}) ->
    Server ! {mode, accept, self()},
    ?assertEqual(ok, leveilleur_alert_email:send(config(Port), event())),
    receive
        {smtp_data, Data} ->
            ?assertNotEqual(nomatch, binary:match(Data, <<"boundary=\"leveilleur-alert\"">>)),
            ?assertNotEqual(nomatch, binary:match(Data, <<"Content-Type: text/plain">>)),
            ?assertNotEqual(nomatch, binary:match(Data, <<"Content-Type: text/html">>)),
            ?assertNotEqual(nomatch, binary:match(Data, <<"--leveilleur-alert--">>)),
            Lines = binary:split(Data, <<"\r\n">>, [global]),
            ?assertEqual([], [L || L <- Lines, byte_size(L) > 998]),
            ?assertEqual([], [L || L <- Lines, binary:match(L, <<"\n">>) =/= nomatch]),
            [_, Text, Html, _] = binary:split(Data, <<"--leveilleur-alert">>, [global]),
            ?assertNotEqual(nomatch, binary:match(decode(Text), <<"test notification">>)),
            ?assertNotEqual(nomatch, binary:match(decode(Html), <<"<html">>))
    after 5000 -> error(no_message)
    end.

decode(Part) ->
    [_Headers, Body] = binary:split(Part, <<"\r\n\r\n">>),
    base64:decode(binary:replace(Body, <<"\r\n">>, <<>>, [global])).

refused(#{port := Port, server := Server}) ->
    Server ! {mode, refuse, self()},
    ?assertMatch({error, _}, leveilleur_alert_email:send(config(Port), event())).

config(Port) ->
    #{
        from => <<"watch@example.test">>,
        to => [<<"ops@example.test">>],
        relay => <<"127.0.0.1">>,
        port => Port,
        tls => never
    }.

event() ->
    #{
        kind => test,
        monitor_name => <<"Le Veilleur test">>,
        status => up,
        reason => <<"test notification">>,
        checked_at => erlang:system_time(millisecond)
    }.

server(Listen) ->
    {Mode, Owner} =
        receive
            {mode, M, O} -> {M, O}
        after 30000 -> exit(no_test)
        end,
    {ok, Socket} = gen_tcp:accept(Listen, 5000),
    ok = gen_tcp:send(Socket, <<"220 fake ESMTP\r\n">>),
    session(Socket, Owner, Mode),
    _ = gen_tcp:close(Socket),
    server(Listen).

session(Socket, Owner, Mode) ->
    case gen_tcp:recv(Socket, 0, 5000) of
        {ok, <<"EHLO", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 fake\r\n">>);
        {ok, <<"HELO", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 fake\r\n">>);
        {ok, <<"MAIL", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 ok\r\n">>);
        {ok, <<"RCPT", _/binary>>} when Mode =:= refuse ->
            reply(Socket, Owner, Mode, <<"550 no such user\r\n">>);
        {ok, <<"RCPT", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 ok\r\n">>);
        {ok, <<"DATA", _/binary>>} ->
            ok = gen_tcp:send(Socket, <<"354 go\r\n">>),
            Owner ! {smtp_data, data(Socket, <<>>)},
            reply(Socket, Owner, Mode, <<"250 queued as 1\r\n">>);
        {ok, <<"RSET", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 ok\r\n">>);
        {ok, <<"QUIT", _/binary>>} ->
            gen_tcp:send(Socket, <<"221 bye\r\n">>);
        {ok, _Other} ->
            reply(Socket, Owner, Mode, <<"502 not implemented\r\n">>);
        {error, _} ->
            ok
    end.

reply(Socket, Owner, Mode, Line) ->
    ok = gen_tcp:send(Socket, Line),
    session(Socket, Owner, Mode).

data(Socket, Acc) ->
    {ok, Line} = gen_tcp:recv(Socket, 0, 5000),
    case Line of
        <<".\r\n">> -> Acc;
        _ -> data(Socket, <<Acc/binary, Line/binary>>)
    end.

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-email-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    {ok, _} = application:ensure_all_started(gen_smtp),
    {atomic, ok} = mnesia:create_table(settings, [
        {attributes, record_info(fields, settings)}, {ram_copies, [node()]}
    ]),
    ok = mnesia:wait_for_tables([settings], 5000),
    {ok, Listen} = gen_tcp:listen(0, [binary, {ip, {127, 0, 0, 1}}, {active, false}, {packet, line}]),
    {ok, Port} = inet:port(Listen),
    Server = spawn(fun() -> server(Listen) end),
    ok = gen_tcp:controlling_process(Listen, Server),
    #{port => Port, server => Server, listen => Listen, dir => Dir, previous_dir => PreviousDir}.

cleanup(#{server := Server, listen := Listen, dir := Dir, previous_dir := PreviousDir}) ->
    exit(Server, kill),
    _ = gen_tcp:close(Listen),
    _ = application:stop(mnesia),
    _ = mnesia:delete_schema([node()]),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    _ = file:del_dir_r(Dir),
    ok.
