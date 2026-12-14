-module(leveilleur_alert_preview_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

alert_preview_test_() ->
    {setup, fun setup/0, fun cleanup/1,
        {inorder, [
            {"email alert and recovery previews", fun email_preview/0},
            {"ntfy and webhook previews", fun text_previews/0},
            {"ntfy delivery includes click link", fun ntfy_click_link/0},
            {"test preview needs no monitor", fun test_preview/0},
            {"preview validation", fun validation/0},
            {"Arizona preview templates", fun templates/0}
        ]}}.

email_preview() ->
    {ok, Preview} = leveilleur_alerts:preview_alert_channel(<<"email">>, alert, <<"web">>),
    ?assertEqual(<<"[Le Veilleur] DOWN: Billing <API>">>, maps:get(<<"subject">>, Preview)),
    ?assertNotEqual(
        nomatch, binary:match(maps:get(<<"html">>, Preview), <<"Billing &lt;API&gt;">>)
    ),
    ?assertNotEqual(
        nomatch, binary:match(maps:get(<<"text">>, Preview), <<"connection refused <primary>">>)
    ),
    ?assertNotEqual(
        nomatch,
        binary:match(
            maps:get(<<"text">>, Preview),
            <<"View monitor: https://watch.example.com/monitors/web">>
        )
    ),
    ?assertNotEqual(
        nomatch,
        binary:match(
            maps:get(<<"html">>, Preview), <<"href=\"https://watch.example.com/monitors/web\"">>
        )
    ),
    {ok, Recovery} = leveilleur_alerts:preview_alert_channel(
        <<"email">>, <<"recovery">>, <<"web">>
    ),
    ?assertEqual(<<"RECOVERED: Billing <API>">>, maps:get(<<"title">>, Recovery)),
    ?assertNotEqual(nomatch, binary:match(maps:get(<<"text">>, Recovery), <<"Status: UP">>)).

text_previews() ->
    {ok, Ntfy} = leveilleur_alerts:preview_alert_channel(<<"ntfy">>, alert, <<"web">>),
    ?assertNotEqual(
        nomatch, binary:match(maps:get(<<"markdown">>, Ntfy), <<"**DOWN: Billing <API>**">>)
    ),
    ?assertNotEqual(
        nomatch,
        binary:match(
            maps:get(<<"markdown">>, Ntfy),
            <<"[View monitor](https://watch.example.com/monitors/web)">>
        )
    ),
    {ok, Webhook} = leveilleur_alerts:preview_alert_channel(<<"webhook">>, alert, <<"web">>),
    Json = maps:get(<<"json">>, Webhook),
    ?assertNotEqual(nomatch, binary:match(Json, <<"\"kind\":\"alert\"">>)),
    ?assertNotEqual(nomatch, binary:match(Json, <<"\"monitor_id\":\"web\"">>)),
    ?assertNotEqual(
        nomatch, binary:match(Json, <<"\"url\":\"https://watch.example.com/monitors/web\"">>)
    ).

ntfy_click_link() ->
    {ok, Started} = application:ensure_all_started(inets),
    {ok, Listener} = gen_tcp:listen(0, [
        binary, {packet, raw}, {active, false}, {ip, {127, 0, 0, 1}}
    ]),
    {ok, {_, Port}} = inet:sockname(Listener),
    Parent = self(),
    Server = spawn(fun() ->
        {ok, Socket} = gen_tcp:accept(Listener, 5000),
        Request = receive_headers(Socket, <<>>),
        ok = gen_tcp:send(
            Socket, <<"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n">>
        ),
        Parent ! {ntfy_request, self(), Request},
        ok = gen_tcp:close(Socket),
        ok = gen_tcp:close(Listener)
    end),
    try
        Url = <<"http://127.0.0.1:", (integer_to_binary(Port))/binary, "/notify">>,
        ok = leveilleur_alert_channel:send(ntfy, #{url => Url}, #{kind => test, checked_at => 0}),
        Request =
            receive
                {ntfy_request, Server, Value} -> Value
            after 5000 -> erlang:error(ntfy_request_timeout)
            end,
        ?assertNotEqual(
            nomatch,
            binary:match(string:lowercase(Request), <<"click: https://watch.example.com">>)
        )
    after
        _ = gen_tcp:close(Listener),
        lists:foreach(fun application:stop/1, lists:reverse(Started))
    end.

receive_headers(Socket, Acc) ->
    case binary:match(Acc, <<"\r\n\r\n">>) of
        {_, _} ->
            Acc;
        nomatch ->
            {ok, Chunk} = gen_tcp:recv(Socket, 0, 5000),
            receive_headers(Socket, <<Acc/binary, Chunk/binary>>)
    end.

test_preview() ->
    {ok, Preview} = leveilleur_alerts:preview_alert_channel(<<"ntfy">>, test, <<"missing">>),
    ?assertEqual(<<"TEST NOTIFICATION: Le Veilleur">>, maps:get(<<"title">>, Preview)),
    ?assertNotEqual(
        nomatch,
        binary:match(
            maps:get(<<"text">>, Preview), <<"Open Le Veilleur: https://watch.example.com">>
        )
    ).

validation() ->
    ?assertEqual(
        {error, not_found}, leveilleur_alerts:preview_alert_channel(<<"missing">>, alert, <<"web">>)
    ),
    ?assertEqual(
        {error, not_found},
        leveilleur_alerts:preview_alert_channel(<<"email">>, alert, <<"missing">>)
    ),
    ?assertMatch(
        {error, {invalid, <<"kind">>, _}},
        leveilleur_alerts:preview_alert_channel(<<"email">>, unknown, <<"web">>)
    ),
    ?assertEqual(<<>>, leveilleur_validate:public_url(<<" ">>)),
    ?assertEqual(
        <<"https://watch.example.com/status">>,
        leveilleur_validate:public_url(<<" https://watch.example.com/status/ ">>)
    ),
    ?assertThrow(
        {invalid, <<"public_url">>, _},
        leveilleur_validate:public_url(<<"file:///tmp/leveilleur">>)
    ).

templates() ->
    {ok, Preview} = leveilleur_alerts:preview_alert_channel(<<"email">>, alert, <<"web">>),
    Html = render(leveilleur_admin_channels, channels, #{
        channels => mnesia:dirty_match_object(mnesia:table_info(alert_channel, wild_pattern)),
        monitors => leveilleur_ui:stream([#{id => <<"web">>, name => <<"Billing <API>">>}]),
        preview => Preview,
        preview_form => #{channel_id => <<"email">>, monitor_id => <<"web">>, kind => <<"alert">>},
        form => #{medium => <<"ntfy">>},
        editing => undefined
    }),
    assert_contains(Html, [
        <<"id=\"channel-preview-form\"">>,
        <<"alert-preview-frame">>,
        <<"Billing &lt;API&gt;">>,
        <<"Preview only. No notification was sent.">>
    ]),
    ?assertEqual(nomatch, binary:match(Html, <<"Billing <API>">>)).

render(Module, Function, Bindings) ->
    Template = apply(Module, Function, [Bindings]),
    iolist_to_binary(arizona_render:render_to_iolist(Template)).

assert_contains(Html, Needles) ->
    lists:foreach(
        fun(Needle) ->
            case binary:match(Html, Needle) of
                nomatch -> erlang:error({missing, Needle});
                _ -> ok
            end
        end,
        Needles
    ).

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-preview-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    Tables = [
        {alert_channel, set, record_info(fields, alert_channel)},
        {settings, set, record_info(fields, settings)},
        {monitor, set, record_info(fields, monitor)},
        {monitor_status, set, record_info(fields, monitor_status)}
    ],
    lists:foreach(
        fun({Table, Type, Attributes}) ->
            {atomic, ok} = mnesia:create_table(Table, [
                {attributes, Attributes},
                {ram_copies, [node()]},
                {type, Type}
            ])
        end,
        Tables
    ),
    ok = mnesia:wait_for_tables([Table || {Table, _, _} <- Tables], 5000),
    ok = mnesia:dirty_write(#settings{key = public_url, value = <<"https://watch.example.com">>}),
    ok = mnesia:dirty_write(#alert_channel{
        id = <<"email">>,
        name = <<"Email ops">>,
        medium = email,
        config = #{
            relay => <<"127.0.0.1">>,
            port => 1,
            from => <<"watch@example.test">>,
            to => [<<"ops@example.test">>]
        }
    }),
    ok = mnesia:dirty_write(#alert_channel{
        id = <<"ntfy">>,
        name = <<"Ntfy ops">>,
        medium = ntfy,
        config = #{url => <<"http://127.0.0.1:1/never">>}
    }),
    ok = mnesia:dirty_write(#alert_channel{
        id = <<"webhook">>,
        name = <<"Webhook ops">>,
        medium = webhook,
        config = #{url => <<"http://127.0.0.1:1/never">>}
    }),
    ok = mnesia:dirty_write(#monitor{
        id = <<"web">>,
        project_slug = <<"default">>,
        name = <<"Billing <API>">>,
        type = tcp,
        config = #{host => <<"127.0.0.1">>, port => 8080}
    }),
    ok = mnesia:dirty_write(#monitor_status{
        monitor_id = <<"web">>,
        status = down,
        latency_ms = 42,
        reason = <<"connection refused <primary>">>,
        checked_at = 0
    }),
    {PreviousDir, Dir}.

cleanup({PreviousDir, Dir}) ->
    _ = application:stop(mnesia),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    _ = file:del_dir_r(Dir),
    ok.
