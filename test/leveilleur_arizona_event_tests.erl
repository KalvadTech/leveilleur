-module(leveilleur_arizona_event_tests).

-include_lib("eunit/include/eunit.hrl").
-include_lib("arizona/include/arizona_wire.hrl").

-include("leveilleur.hrl").

wallboard_filters_test_() ->
    [
        {"search", fun wallboard_search/0},
        {"search keeps client input value", fun wallboard_search_value/0},
        {"search input is debounced", fun wallboard_search_debounce/0},
        {"issues", fun wallboard_issues/0},
        {"project", fun wallboard_project/0}
    ].

monitor_form_events_test_() ->
    [
        {"type change preserves fields", fun monitor_type_change/0},
        {"add and remove alert rule", fun monitor_rule_changes/0},
        {"read-only session cannot submit", fun monitor_unauthorized/0}
    ].

admin_events_test_() ->
    [
        {"delete confirmation", fun delete_confirmation/0},
        {"channel medium", fun channel_medium/0}
    ].

shared_templates_test_() ->
    [
        {"dark layout", fun dark_layout/0},
        {"logout form", fun logout_form/0},
        {"feedback templates", fun feedback_templates/0},
        {"health counts", fun health_counts/0},
        {"wallboard uses full width", fun wallboard_full_width/0},
        {"internal links use SPA navigation", fun spa_links/0}
    ].

wallboard_search() ->
    {State, #{}, []} = leveilleur_wallboard_view:handle_event(
        <<"search">>, #{<<"value">> => <<"api">>}, wallboard_state()
    ),
    ?assertEqual([<<"api">>], stream_ids(State)).

wallboard_search_value() ->
    ControlTemplate0 = topbar_template(<<"csrf-one">>),
    {ControlHtml0, ControlSnapshot} = arizona_render:render(ControlTemplate0),
    {_ControlTag, ControlAz} = csrf_input(iolist_to_binary(ControlHtml0)),
    ControlTemplate1 = topbar_template(<<"csrf-two">>),
    {ControlOps, _ControlSnapshot1} = arizona_diff:diff(ControlTemplate1, ControlSnapshot),
    ?assertEqual(true, has_value_attr_op(ControlOps, ControlAz)),
    Template0 = leveilleur_wallboard_view:render(wallboard_render_state(<<>>)),
    {Html, Snapshot} = arizona_render:render(Template0),
    {SearchTag, SearchAz} = monitor_search_input(iolist_to_binary(Html)),
    ?assertNotEqual(nomatch, binary:match(SearchTag, <<"az-local=">>)),
    Template1 = leveilleur_wallboard_view:render(wallboard_render_state(<<"api">>)),
    {Ops, _Snapshot1} = arizona_diff:diff(Template1, Snapshot),
    ?assertEqual(false, has_value_attr_op(Ops, SearchAz)).

wallboard_search_debounce() ->
    {Html, _Snapshot} = arizona_render:render(
        leveilleur_wallboard_view:render(wallboard_render_state(<<>>))
    ),
    {Tag, _Az} = monitor_search_input(iolist_to_binary(Html)),
    ?assertNotEqual(nomatch, binary:match(Tag, <<"az-debounce=\"200\"">>)).

topbar_template(Csrf) ->
    leveilleur_ui_components:topbar(#{
        counts => #{down => 0, warn => 0, up => 0},
        admin => false,
        authenticated => true,
        csrf => Csrf,
        user_name => <<"Admin">>,
        avatar => <<"A">>
    }).

monitor_search_input(Html) ->
    {match, [Tag]} = re:run(
        Html,
        <<"<input[^>]*id=\"monitor-search\"[^>]*>">>,
        [{capture, first, binary}]
    ),
    {Tag, input_az(Tag)}.

csrf_input(Html) ->
    {match, [Tag]} = re:run(
        Html,
        <<"<input[^>]*name=\"csrf\"[^>]*>">>,
        [{capture, first, binary}]
    ),
    {Tag, input_az(Tag)}.

input_az(Tag) ->
    {match, [Az]} = re:run(
        Tag,
        <<"az=\"([^\"]+)\"">>,
        [{capture, all_but_first, binary}]
    ),
    Az.

has_value_attr_op([?OP_SET_ATTR, Target, <<"value">> | _], Target) ->
    true;
has_value_attr_op([Head | Tail], Target) ->
    has_value_attr_op(Head, Target) orelse has_value_attr_op(Tail, Target);
has_value_attr_op(_, _) ->
    false.

wallboard_render_state(Search) ->
    #{
        id => <<"wallboard">>,
        items => [],
        monitors => leveilleur_ui:stream([]),
        counts => #{down => 0, warn => 0, up => 0, paused => 0, pending => 0},
        projects => [],
        filter => all,
        project_filter => <<"all">>,
        search => Search,
        empty => true,
        filtered_empty => false,
        admin => false,
        authenticated => true,
        csrf => <<"csrf">>,
        user_name => <<"Admin">>,
        avatar => <<"A">>
    }.

wallboard_issues() ->
    {State, #{}, []} = leveilleur_wallboard_view:handle_event(
        <<"filter">>, #{<<"value">> => <<"issues">>}, wallboard_state()
    ),
    ?assertEqual([<<"web">>], stream_ids(State)).

wallboard_project() ->
    {State, #{}, []} = leveilleur_wallboard_view:handle_event(
        <<"project_filter">>, #{<<"value">> => <<"public">>}, wallboard_state()
    ),
    ?assertEqual([<<"web">>], stream_ids(State)).

wallboard_state() ->
    Items = [
        #{
            id => <<"api">>,
            name => <<"API">>,
            host => <<"api.example.com">>,
            status => up,
            project => <<"infra">>
        },
        #{
            id => <<"web">>,
            name => <<"Web">>,
            host => <<"web.example.com">>,
            status => down,
            project => <<"public">>
        }
    ],
    #{
        items => Items,
        monitors => leveilleur_ui:stream(Items),
        filter => all,
        project_filter => <<"all">>,
        search => <<>>
    }.

stream_ids(State) ->
    [maps:get(id, Item) || Item <- arizona_stream:to_list(maps:get(monitors, State))].

monitor_type_change() ->
    Payload = (monitor_payload())#{<<"intent">> => <<"type:tls_cert">>},
    {State, #{}, []} = leveilleur_monitor_form_events:handle(
        <<"submit">>, Payload, monitor_state()
    ),
    ?assertEqual(tls_cert, maps:get(monitor_type, State)),
    ?assertEqual(<<"API">>, maps:get(name, maps:get(form, State))),
    ?assertEqual(
        <<"https://api.example.com/health">>,
        maps:get(url, maps:get(http, maps:get(configs, maps:get(form, State))))
    ).

monitor_rule_changes() ->
    Payload = (monitor_payload())#{<<"intent">> => <<"add_rule">>},
    {Added, #{}, []} = leveilleur_monitor_form_events:handle(
        <<"submit">>, Payload, monitor_state()
    ),
    ?assertEqual(1, length(maps:get(rules, Added))),
    RulePayload = Payload#{
        <<"intent">> => <<"remove_rule:0">>,
        <<"rule_0_channel">> => <<"channel-id">>,
        <<"rule_0_trigger">> => <<"down,warn">>,
        <<"rule_0_threshold">> => <<"2">>,
        <<"rule_0_recovery">> => <<"true">>,
        <<"rule_0_repeat">> => <<"1000">>
    },
    {Removed, #{}, []} = leveilleur_monitor_form_events:handle(<<"submit">>, RulePayload, Added),
    ?assertEqual([], maps:get(rules, Removed)).

monitor_unauthorized() ->
    State = (monitor_state())#{admin => false},
    ?assertEqual(
        {State, #{}, []},
        leveilleur_monitor_form_events:handle(<<"submit">>, monitor_payload(), State)
    ).

monitor_state() ->
    (leveilleur_monitor_form_events:initial(undefined))#{
        admin => true,
        monitor_id => undefined,
        channels => [#alert_channel{id = <<"channel-id">>, name = <<"Operations">>}]
    }.

monitor_payload() ->
    #{
        <<"type">> => <<"http">>,
        <<"name">> => <<"API">>,
        <<"project_slug">> => <<"default">>,
        <<"interval_ms">> => <<"30000">>,
        <<"timeout_ms">> => <<"5000">>,
        <<"enabled">> => <<"true">>,
        <<"show_on_status_page">> => <<"true">>,
        <<"http_url">> => <<"https://api.example.com/health">>,
        <<"http_expected_status">> => <<"200">>,
        <<"http_method">> => <<"GET">>,
        <<"http_headers">> => <<"X-Test: one">>,
        <<"intent">> => <<"save">>
    }.

delete_confirmation() ->
    State = #{admin => true, confirm_delete => undefined},
    Payload = #{
        <<"type">> => <<"project">>, <<"id">> => <<"infra">>, <<"label">> => <<"Infrastructure">>
    },
    {Pending, #{}, [_Show]} = leveilleur_admin_events:handle(<<"request_delete">>, Payload, State),
    ?assertEqual(
        {<<"project">>, <<"infra">>, <<"Infrastructure">>}, maps:get(confirm_delete, Pending)
    ),
    {Cancelled, #{}, [_Close]} = leveilleur_admin_events:handle(<<"cancel_delete">>, #{}, Pending),
    ?assertEqual(undefined, maps:get(confirm_delete, Cancelled)).

channel_medium() ->
    State = #{admin => true, channel_form => #{name => <<"Ops">>, medium => <<"ntfy">>}},
    {Updated, #{}, []} = leveilleur_admin_events:handle(
        <<"channel_medium">>, #{<<"value">> => <<"email">>}, State
    ),
    ?assertEqual(#{name => <<"Ops">>, medium => <<"email">>}, maps:get(channel_form, Updated)).

dark_layout() ->
    Html = render(leveilleur_layout, render, #{inner_content => <<"Content">>}),
    assert_contains(Html, [
        <<"class=\"dark\"">>, <<"content=\"dark\"">>, leveilleur_util:static_path(<<"live.js">>)
    ]),
    assert_not_contains(Html, [<<"/app.js">>, <<"/theme.js">>, <<"dark light">>]).

logout_form() ->
    Html = render(leveilleur_ui_components, topbar, #{
        counts => #{down => 1, warn => 0, up => 1},
        authenticated => true,
        admin => true,
        csrf => <<"csrf-token">>,
        user_name => <<"Admin">>,
        avatar => <<"A">>
    }),
    assert_contains(Html, [<<"action=\"/logout\"">>, <<"name=\"csrf\"">>, <<"1 Down">>]),
    assert_not_contains(Html, [<<"Light / dark">>, <<"data-action=\"theme\"">>]).

health_counts() ->
    Counts = leveilleur_ui:counts([
        #{status => up},
        #{status => down},
        #{status => warn},
        #{status => paused},
        #{status => pending}
    ]),
    ?assertEqual(#{down => 1, warn => 1, up => 1, paused => 1, pending => 1}, Counts).

wallboard_full_width() ->
    {ok, Css} = file:read_file(filename:join(["priv", "static", "app.css"])),
    ?assertNotEqual(
        nomatch,
        binary:match(
            Css,
            <<"[data-page=\"wallboard\"] .topbar-inner, [data-page=\"wallboard\"] .main-container { width: 100%; max-width: none; }">>
        )
    ),
    ?assertNotEqual(nomatch, binary:match(Css, <<".main-container { max-width: 1440px;">>)).

spa_links() ->
    Topbar = render(leveilleur_ui_components, topbar, #{
        counts => #{down => 0, warn => 0, up => 1},
        authenticated => true,
        admin => true,
        csrf => <<"csrf-token">>,
        user_name => <<"Admin">>,
        avatar => <<"A">>
    }),
    assert_contains(Topbar, [<<"az-navigate">>, <<"href=\"/admin/monitors\"">>]),
    Item = #{
        id => <<"monitor-1">>,
        name => <<"API">>,
        type => http,
        project => <<"default">>,
        host => <<"api.example.com">>,
        status => up,
        enabled => true,
        metric => <<"10ms">>
    },
    Card = render(leveilleur_ui_components, monitor_card, Item),
    assert_contains(Card, [<<"az-navigate">>, <<"href=\"/monitors/monitor-1\"">>]),
    Admin = render(leveilleur_admin_monitors, monitors, #{monitors => leveilleur_ui:stream([Item])}),
    assert_contains(Admin, [<<"az-navigate">>, <<"Status">>, <<"Edit">>, <<"New monitor">>]).

feedback_templates() ->
    Confirm = render(leveilleur_admin_components, confirm_delete, #{
        confirm_delete => {<<"project">>, <<"infra">>, <<"Infrastructure">>}
    }),
    assert_contains(Confirm, [
        <<"Confirm delete">>, <<"Delete Infrastructure?">>, <<"confirm_delete">>
    ]),
    Toast = render(leveilleur_ui_components, toast, #{toast => {error, <<"Save failed">>}}),
    assert_contains(Toast, [<<"Save failed">>, <<"dismiss_toast">>]).

render(Module, Function, Bindings) ->
    Template = apply(Module, Function, [Bindings]),
    Html = iolist_to_binary(arizona_render:render_to_iolist(Template)),
    iolist_to_binary(re:replace(Html, <<"<!--(?:az:[^>]*|/az)-->">>, <<>>, [global])).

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

assert_not_contains(Html, Needles) ->
    lists:foreach(fun(Needle) -> ?assertEqual(nomatch, binary:match(Html, Needle)) end, Needles).
