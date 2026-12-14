-module(leveilleur_backup_ui_tests).

-include_lib("eunit/include/eunit.hrl").

backup_ui_test_() ->
    [
        {"backup page", fun page/0},
        {"restore confirmation", fun restore_confirmation/0},
        {"restore modal events", fun restore_events/0},
        {"credentials are masked", fun credentials_masked/0}
    ].

page() ->
    Config = (leveilleur_backup_config:default())#{
        endpoint => <<"https://s3.example.com">>,
        bucket => <<"backups">>,
        access_key_id => <<"********">>,
        secret_access_key => <<"********">>
    },
    Archive = #{
        key => <<"leveilleur/leveilleur-backup-1.tar.gz">>,
        name => <<"leveilleur-backup-1.tar.gz">>,
        created_at => <<"2026-12-14T02:00:00Z">>,
        application_version => <<"0.1.0">>,
        size => 1048576,
        sha256 => <<"0123456789abcdef0123456789abcdef">>
    },
    Status = #{
        operation => idle,
        archives => [Archive],
        archives_error => undefined,
        last_backup => undefined,
        last_restore => undefined,
        last_test => undefined,
        next_run => undefined,
        next_run_at => <<"2026-12-15T02:00:00Z">>
    },
    Html = render(leveilleur_admin_backups, backups, #{
        settings => #{backup => Config},
        backup => Status,
        backup_form => undefined
    }),
    assert_contains(Html, [
        <<"id=\"backup-endpoint\"">>,
        <<"value=\"https://s3.example.com\"">>,
        <<"id=\"backup-cron\"">>,
        <<"value=\"0 2 * * *\"">>,
        <<"2026-12-15T02:00:00Z">>,
        <<"leveilleur-backup-1.tar.gz">>,
        <<"0123456789ab">>,
        <<"request_restore">>
    ]).

restore_confirmation() ->
    Html = render(leveilleur_admin_backups, confirm_restore, #{
        confirm_restore => <<"leveilleur/backup.tar.gz">>
    }),
    assert_contains(Html, [
        <<"Confirm restore">>, <<"leveilleur/backup.tar.gz">>, <<"confirm_restore">>
    ]).

restore_events() ->
    State = #{admin => true, confirm_restore => undefined},
    {Pending, #{}, [_Show]} = leveilleur_admin_events:handle(
        <<"request_restore">>, #{<<"key">> => <<"leveilleur/backup.tar.gz">>}, State
    ),
    ?assertEqual(<<"leveilleur/backup.tar.gz">>, maps:get(confirm_restore, Pending)),
    {Cancelled, #{}, [_Close]} = leveilleur_admin_events:handle(<<"cancel_restore">>, #{}, Pending),
    ?assertEqual(undefined, maps:get(confirm_restore, Cancelled)).

credentials_masked() ->
    Masked = leveilleur_dto:settings(#{
        backup => #{
            access_key_id => <<"access">>,
            secret_access_key => <<"secret">>,
            session_token => <<"token">>,
            endpoint => <<"https://s3.example.com">>
        }
    }),
    ?assertEqual(
        #{
            backup => #{
                access_key_id => <<"********">>,
                secret_access_key => <<"********">>,
                session_token => <<"********">>,
                endpoint => <<"https://s3.example.com">>
            }
        },
        Masked
    ).

render(Module, Function, Bindings) ->
    Template = apply(Module, Function, [Bindings]),
    iolist_to_binary(arizona_render:render_to_iolist(Template)).

assert_contains(Html, Needles) ->
    lists:foreach(
        fun(Needle) ->
            ?assertNotEqual(nomatch, binary:match(Html, Needle))
        end,
        Needles
    ).
