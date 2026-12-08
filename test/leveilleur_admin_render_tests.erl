-module(leveilleur_admin_render_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

component_templates_test_() ->
    [
        {"input", fun input/0},
        {"select", fun select/0},
        {"textarea", fun textarea/0},
        {"checkbox", fun checkbox/0}
    ].

admin_templates_test_() ->
    [
        {"settings", fun settings/0},
        {"projects", fun projects/0},
        {"alert channels", fun channels/0},
        {"maintenance", fun maintenance/0},
        {"monitor list", fun monitors/0},
        {"monitor form", fun monitor_form/0}
    ].

input() ->
    Html = render(leveilleur_admin_components, field, #{
        id => <<"project-name">>,
        name => <<"name">>,
        label => <<"Name">>,
        placeholder => <<"Billing API">>,
        type => <<"text">>,
        extra_class => <<"wide">>
    }),
    assert_contains(Html, [
        <<"class=\"field wide\"">>,
        <<"for=\"project-name\"">>,
        <<"id=\"project-name\"">>,
        <<"name=\"name\"">>,
        <<"placeholder=\"Billing API\"">>
    ]).

select() ->
    Html = render(leveilleur_admin_components, select_field, #{
        id => <<"project-display">>,
        label => <<"Default display">>,
        values => [<<"grid">>, <<"list">>, <<"uptime_bars">>]
    }),
    assert_contains(Html, [
        <<"id=\"project-display\"">>,
        <<"value=\"grid\"">>,
        <<"value=\"list\"">>,
        <<"value=\"uptime_bars\"">>
    ]).

textarea() ->
    Html = render(leveilleur_admin_components, textarea_field, #{
        id => <<"channel-webhook-headers">>,
        label => <<"Headers">>,
        placeholder => <<"X-Api-Key: ...">>
    }),
    assert_contains(Html, [
        <<"id=\"channel-webhook-headers\"">>,
        <<"placeholder=\"X-Api-Key: ...\"">>,
        <<"rows=\"3\"">>
    ]).

checkbox() ->
    Checked = render(leveilleur_admin_components, checkbox_field, #{
        id => <<"sentry-enabled">>,
        label => <<"Enable Sentry delivery">>,
        checked => true
    }),
    assert_contains(Checked, [
        <<"class=\"checkbox-field\"">>,
        <<"id=\"sentry-enabled\"">>,
        <<"type=\"checkbox\"">>,
        <<"checked">>,
        <<"Enable Sentry delivery">>
    ]),
    Unchecked = render(leveilleur_admin_components, checkbox_field, #{
        id => <<"project-public">>,
        label => <<"Public status page">>,
        checked => false
    }),
    ?assertEqual(nomatch, binary:match(Unchecked, <<" checked">>)).

settings() ->
    Html = render(leveilleur_admin_settings, settings, #{
        settings => #{
            oidc => #{
                issuer => <<"https://id.example.com">>,
                client_id => <<"leveilleur">>,
                client_secret => <<>>,
                redirect_uri => <<"https://watch.example.com/auth/oidc/callback">>,
                scopes => [<<"openid">>, <<"profile">>]
            },
            sentry => #{
                dsn => <<>>,
                environment => <<"test">>,
                release => <<"leveilleur@0.1.0">>,
                enabled => true
            },
            wallboard_public => true,
            retention_hours => 24,
            smtp_defaults => #{
                relay => <<"smtp.example.com">>,
                port => 587,
                from => <<"watch@example.com">>,
                to => [<<"ops@example.com">>],
                username => <<>>,
                password => <<>>
            }
        },
        users => [
            #user{
                sub = <<"local:admin">>,
                email = <<>>,
                name = <<"admin">>,
                role = admin
            }
        ],
        api_keys => [
            #api_key{
                id = <<"key-id">>,
                name = <<"automation">>,
                scopes = [read, write]
            }
        ]
    }),
    assert_contains(Html, [
        <<"id=\"sentry-enabled\"">>,
        <<"Enable Sentry delivery">>,
        <<"id=\"setting-wallboard-public\"">>,
        <<"id=\"smtp-relay\"">>,
        <<"value=\"587\"">>,
        <<"ops@example.com">>,
        <<"automation">>
    ]).

projects() ->
    Html = render(leveilleur_admin_projects, projects, #{
        projects => [
            #project{
                slug = <<"infra">>,
                name = <<"Infrastructure">>,
                public = true,
                display_mode = grid
            }
        ]
    }),
    assert_contains(Html, [
        <<"id=\"project-slug\"">>,
        <<"id=\"project-display\"">>,
        <<"id=\"project-public\"">>,
        <<"uptime_bars">>,
        <<"Infrastructure">>
    ]).

channels() ->
    Html = render(leveilleur_admin_channels, channels, #{
        channels => [
            #alert_channel{
                id = <<"channel-id">>,
                name = <<"Operations">>,
                medium = ntfy
            }
        ]
    }),
    assert_contains(Html, [
        <<"id=\"channel-name\"">>,
        <<"id=\"channel-medium\"">>,
        <<"id=\"channel-email-ssl\"">>,
        <<"id=\"channel-webhook-headers\"">>,
        <<"Operations">>
    ]).

maintenance() ->
    Html = render(leveilleur_admin_maintenance, maintenance, #{
        monitors => leveilleur_ui:stream([#{id => <<"api">>, name => <<"API">>}]),
        projects => [#project{slug = <<"default">>, name = <<"Default">>}],
        form => #{},
        maintenance_windows => [
            #maintenance_window{
                id = <<"window-1">>,
                monitor_id = <<"api">>,
                project_slug = undefined,
                weekdays = [1, 2, 3, 4, 5],
                start_minute = 1320,
                end_minute = 360,
                timezone = <<"Europe/Paris">>
            }
        ]
    }),
    assert_contains(Html, [
        <<"id=\"maintenance-target\"">>,
        <<"id=\"maintenance-start\"">>,
        <<"id=\"maintenance-end\"">>,
        <<"id=\"maintenance-timezone\"">>,
        <<"Europe/Paris">>,
        <<"22:00 - 06:00">>
    ]).

monitors() ->
    Html = render(leveilleur_admin_monitors, monitors, #{monitors => #{}}),
    assert_contains(Html, [<<"Monitors">>, <<"href=\"/admin/monitors/new\"">>]).

monitor_form() ->
    Initial = leveilleur_monitor_form_events:initial(undefined),
    WithRule = Initial#{
        rules => [
            #{
                key => <<"rule-1">>,
                channel_id => <<"channel-id">>,
                trigger_on => <<"down">>,
                failure_threshold => <<"1">>,
                notify_recovery => true,
                repeat_every_ms => <<"0">>
            }
        ]
    },
    Bindings = maps:merge(WithRule, #{
        projects => [#project{slug = <<"default">>, name = <<"Default">>}],
        channels => [#alert_channel{id = <<"channel-id">>, name = <<"Operations">>}]
    }),
    Html = render(leveilleur_monitor_form, render, Bindings),
    assert_contains(Html, [
        <<"id=\"monitor-form\"">>,
        <<"1. Common settings">>,
        <<"2. Monitor type">>,
        <<"id=\"monitor-http-url\"">>,
        <<"id=\"monitor-tls-resolve\"">>,
        <<"id=\"monitor-tcp-host\"">>,
        <<"id=\"monitor-dns-name\"">>,
        <<"Operations">>
    ]).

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
