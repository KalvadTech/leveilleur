-module(leveilleur_backup_config_tests).

-include_lib("eunit/include/eunit.hrl").
-include("leveilleur.hrl").

config_test_() ->
    {setup, fun setup/0, fun cleanup/1, [
        {"save and preserve credentials", fun save_and_preserve/0},
        {"enabled schedule requires connection", fun enabled_requires_connection/0},
        {"invalid endpoint", fun invalid_endpoint/0},
        {"invalid cron", fun invalid_cron/0},
        {"invalid retention", fun invalid_retention/0}
    ]}.

save_and_preserve() ->
    reset(),
    Input = #{
        <<"endpoint">> => <<"https://s3.example.com/">>,
        <<"region">> => <<"eu-west-3">>,
        <<"bucket">> => <<"backups">>,
        <<"prefix">> => <<"/leveilleur/prod/">>,
        <<"access_key_id">> => <<"access">>,
        <<"secret_access_key">> => <<"secret">>,
        <<"session_token">> => <<"session">>,
        <<"path_style">> => true,
        <<"schedule_enabled">> => true,
        <<"cron">> => <<"*/15 * * * *">>,
        <<"retention_days">> => <<"60">>
    },
    ?assertMatch({ok, _}, leveilleur_backup_config:update(Input)),
    Config = leveilleur_backup_config:current(),
    ?assertEqual(<<"https://s3.example.com">>, maps:get(endpoint, Config)),
    ?assertEqual(<<"leveilleur/prod">>, maps:get(prefix, Config)),
    ?assertEqual(60, maps:get(retention_days, Config)),
    ?assertEqual(true, maps:get(schedule_enabled, Config)),
    Masked = Input#{
        <<"access_key_id">> => <<"********">>,
        <<"secret_access_key">> => <<>>,
        <<"session_token">> => <<"********">>
    },
    ?assertMatch({ok, _}, leveilleur_backup_config:update(Masked)),
    Updated = leveilleur_backup_config:current(),
    ?assertEqual(<<"access">>, maps:get(access_key_id, Updated)),
    ?assertEqual(<<"secret">>, maps:get(secret_access_key, Updated)),
    ?assertEqual(<<"session">>, maps:get(session_token, Updated)).

enabled_requires_connection() ->
    reset(),
    ?assertEqual(
        {error, {invalid, <<"endpoint">>, <<"is required">>}},
        leveilleur_backup_config:update(#{<<"schedule_enabled">> => true})
    ).

invalid_endpoint() ->
    reset(),
    ?assertEqual(
        {error, {invalid, <<"endpoint">>, <<"must not include a path">>}},
        leveilleur_backup_config:update(#{<<"endpoint">> => <<"https://s3.example.com/storage">>})
    ).

invalid_cron() ->
    reset(),
    ?assertEqual(
        {error, {invalid, <<"cron">>, <<"must have five fields">>}},
        leveilleur_backup_config:update(#{<<"cron">> => <<"daily">>})
    ).

invalid_retention() ->
    reset(),
    ?assertEqual(
        {error, {invalid, <<"retention_days">>, <<"must be between 1 and 3650">>}},
        leveilleur_backup_config:update(#{<<"retention_days">> => 0})
    ).

reset() ->
    {atomic, ok} = mnesia:clear_table(settings),
    ok.

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-backup-config-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    MnesiaDir = filename:join(Dir, "mnesia"),
    ok = filelib:ensure_path(MnesiaDir),
    ok = application:set_env(mnesia, dir, MnesiaDir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    {atomic, ok} = mnesia:create_table(settings, [
        {attributes, record_info(fields, settings)},
        {disc_copies, [node()]},
        {type, set}
    ]),
    ok = mnesia:wait_for_tables([settings], 5000),
    {PreviousDir, Dir}.

cleanup({PreviousDir, Dir}) ->
    _ = application:stop(mnesia),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    _ = file:del_dir_r(Dir),
    ok.
