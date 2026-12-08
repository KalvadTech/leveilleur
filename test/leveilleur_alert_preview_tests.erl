-module(leveilleur_alert_preview_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

alert_preview_test_() ->
    {setup, fun setup/0, fun cleanup/1,
        {inorder, [
            {"email alert and recovery previews", fun email_preview/0},
            {"ntfy and webhook previews", fun text_previews/0},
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
    {ok, Webhook} = leveilleur_alerts:preview_alert_channel(<<"webhook">>, alert, <<"web">>),
    Json = maps:get(<<"json">>, Webhook),
    ?assertNotEqual(nomatch, binary:match(Json, <<"\"kind\":\"alert\"">>)),
    ?assertNotEqual(nomatch, binary:match(Json, <<"\"monitor_id\":\"web\"">>)).

test_preview() ->
    {ok, Preview} = leveilleur_alerts:preview_alert_channel(<<"ntfy">>, test, <<"missing">>),
    ?assertEqual(<<"TEST NOTIFICATION: Le Veilleur">>, maps:get(<<"title">>, Preview)).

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
