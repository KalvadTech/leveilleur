-module(leveilleur_backup_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

backup_test_() ->
    {setup, fun setup/0, fun cleanup/1,
        {"Mnesia round trip, with an older archive", fun round_trip/0}}.

round_trip() ->
    DataDir = os:getenv("DATA_DIR"),
    HistoryFile = filename:join([DataDir, "history", "date=2026-12-01", "checks.parquet"]),
    ok = filelib:ensure_dir(HistoryFile),
    ok = file:write_file(HistoryFile, <<"old parquet">>),
    ok = leveilleur_store:put_setting(backup, #{endpoint => <<"from-archive">>}),
    {ok, Archive} = leveilleur_backup:create(),
    ?assert(filelib:is_file(Archive)),
    {ok, Names} = erl_tar:table(Archive, [compressed]),
    ?assertEqual(["manifest.json", "mnesia.backup"], lists:sort(Names)),
    Older = older_archive(Archive, DataDir),
    ok = mnesia:dirty_write(#project{slug = <<"after">>, name = <<"After backup">>}),
    ok = file:write_file(HistoryFile, <<"new parquet">>),
    ok = leveilleur_store:put_setting(backup, #{endpoint => <<"current-instance">>}),
    {ok, Safety} = leveilleur_backup:restore(Older, #{preserve_settings => [backup]}),
    ?assert(filelib:is_dir(filename:join(Safety, "mnesia"))),
    ok = mnesia:start(),
    ok = mnesia:wait_for_tables([project, settings], 5000),
    ?assertEqual([], mnesia:dirty_read(project, <<"after">>)),
    ?assertMatch(
        [#project{slug = <<"default">>, name = <<"Default">>}],
        mnesia:dirty_read(project, <<"default">>)
    ),
    ?assertEqual(<<"new parquet">>, read_file(HistoryFile)),
    ?assertEqual(#{endpoint => <<"current-instance">>}, leveilleur_store:setting(backup, #{})),
    Invalid = filename:join(DataDir, "invalid.tar.gz"),
    ok = file:write_file(Invalid, <<"not a backup">>),
    ?assertMatch({error, {invalid_backup, _}}, leveilleur_backup:restore(Invalid)),
    ?assertMatch([#project{slug = <<"default">>}], mnesia:dirty_read(project, <<"default">>)).

%% Archives used to hold Parquet history beside the Mnesia backup.
older_archive(Archive, DataDir) ->
    {ok, Files} = erl_tar:extract(Archive, [compressed, memory]),
    Older = filename:join(DataDir, "older.tar.gz"),
    History = {"history/date=2026-12-01/checks.parquet", <<"old parquet">>},
    ok = erl_tar:create(Older, [History | Files], [compressed]),
    Older.

read_file(Path) ->
    {ok, Body} = file:read_file(Path),
    Body.

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-backup-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    PreviousDataDir = os:getenv("DATA_DIR"),
    MnesiaDir = filename:join(Dir, "mnesia"),
    ok = filelib:ensure_path(MnesiaDir),
    ok = application:set_env(mnesia, dir, MnesiaDir),
    true = os:putenv("DATA_DIR", Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    {atomic, ok} = mnesia:create_table(project, [
        {attributes, record_info(fields, project)},
        {disc_copies, [node()]},
        {type, set}
    ]),
    {atomic, ok} = mnesia:create_table(settings, [
        {attributes, record_info(fields, settings)},
        {disc_copies, [node()]},
        {type, set}
    ]),
    ok = mnesia:wait_for_tables([project, settings], 5000),
    ok = mnesia:dirty_write(#project{slug = <<"default">>, name = <<"Default">>}),
    {PreviousDir, PreviousDataDir, Dir}.

cleanup({PreviousDir, PreviousDataDir, Dir}) ->
    _ = application:stop(mnesia),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    case PreviousDataDir of
        false -> os:unsetenv("DATA_DIR");
        _ -> os:putenv("DATA_DIR", PreviousDataDir)
    end,
    _ = file:del_dir_r(Dir),
    ok.
