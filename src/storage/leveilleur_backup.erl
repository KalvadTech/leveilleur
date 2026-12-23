-module(leveilleur_backup).

-include("leveilleur.hrl").

-export([create/0, create/1, restore/1, restore/2]).

create() ->
    create(filename:join(leveilleur_util:data_dir(), "backups")).

create(Destination) ->
    Dir = filename:absname(binary_to_list(leveilleur_util:binary(Destination))),
    Id = unique_id(),
    Work = filename:join(Dir, ".backup-" ++ Id),
    Archive = filename:join(Dir, "leveilleur-backup-" ++ timestamp_label() ++ "-" ++ Id ++ ".tar.gz"),
    BackupFile = filename:join(Work, "mnesia.backup"),
    ManifestFile = filename:join(Work, "manifest.json"),
    try
        ok = filelib:ensure_dir(ManifestFile),
        ok = mnesia:backup(BackupFile),
        ok = file:write_file(ManifestFile, manifest()),
        ok = leveilleur_history_archive:lock(fun() ->
            write_archive(Archive, ManifestFile, BackupFile, history_entries())
        end),
        ok = sync_archive(Archive),
        ok = cleanup_work(Work),
        {ok, Archive}
    catch
        Class:Reason ->
            _ = file:delete(Archive),
            _ = file:del_dir_r(Work),
            {error, {backup_failed, {Class, Reason}}}
    end.

restore(Archive) ->
    restore(Archive, #{}).

restore(ArchiveInput, Options) ->
    Archive = filename:absname(binary_to_list(leveilleur_util:binary(ArchiveInput))),
    Preserved = preserved_settings(maps:get(preserve_settings, Options, [])),
    DataDir = leveilleur_util:data_dir(),
    Work = filename:join(DataDir, ".restore-" ++ unique_id()),
    Safety = filename:join(DataDir, "pre-restore-" ++ timestamp_label() ++ "-" ++ unique_id()),
    case prepare_archive(Archive, Work) of
        {error, Reason} ->
            _ = file:del_dir_r(Work),
            {error, Reason};
        ok ->
            WasRunning = whereis(leveilleur_sup) =/= undefined,
            stop_application(WasRunning),
            _ = application:stop(mnesia),
            Result = try
                ok = restore_data(DataDir, Work, Safety),
                ok = start_application(WasRunning),
                ok = restore_settings(Preserved, WasRunning),
                ok = verify_restored(WasRunning),
                {ok, Safety}
            catch
                Class:Reason ->
                    _ = application:stop(leveilleur),
                    ok = leveilleur_http:stop(),
                    _ = application:stop(mnesia),
                    ok = rollback_data(DataDir, Safety),
                    RestartResult = start_application(WasRunning),
                    {error, {restore_failed, {Class, Reason}, RestartResult}}
            end,
            _ = file:del_dir_r(Work),
            Result
    end.

write_archive(Archive, ManifestFile, BackupFile, HistoryEntries) ->
    {ok, Tar} = erl_tar:open(Archive, [write, compressed]),
    try
        ok = erl_tar:add(Tar, ManifestFile, "manifest.json", []),
        ok = erl_tar:add(Tar, BackupFile, "mnesia.backup", []),
        lists:foreach(fun({Path, Name}) ->
            ok = erl_tar:add(Tar, Path, Name, [])
        end, HistoryEntries)
    after
        ok = erl_tar:close(Tar)
    end.

sync_archive(Archive) ->
    {ok, File} = file:open(Archive, [read, write]),
    try file:sync(File) after file:close(File) end.

manifest() ->
    Version = case application:get_key(leveilleur, vsn) of
        {ok, Value} -> leveilleur_util:binary(Value);
        undefined -> <<"0.1.0">>
    end,
    leveilleur_util:json_encode(#{
        <<"format_version">> => 1,
        <<"application">> => <<"leveilleur">>,
        <<"application_version">> => Version,
        <<"created_at">> => leveilleur_util:iso8601(erlang:system_time(millisecond))
    }).

history_entries() ->
    Root = filename:join(leveilleur_util:data_dir(), "history"),
    case filelib:is_dir(Root) of
        false -> [];
        true ->
            filelib:fold_files(Root, ".*\\.parquet$", true, fun(Path, Acc) ->
                Relative = lists:nthtail(length(Root) + 1, Path),
                [{Path, filename:join("history", Relative)} | Acc]
            end, [])
    end.

prepare_archive(Archive, Work) ->
    case filelib:is_file(Archive) of
        false -> {error, {invalid_backup, not_found}};
        true ->
            case erl_tar:table(Archive, [compressed]) of
                {ok, Names} ->
                    case valid_entries(Names) of
                        true ->
                            ok = filelib:ensure_path(Work),
                            case erl_tar:extract(Archive, [compressed, {cwd, Work}]) of
                                ok -> validate_manifest(filename:join(Work, "manifest.json"));
                                {error, Reason} -> {error, {invalid_backup, Reason}}
                            end;
                        false -> {error, {invalid_backup, entries}}
                    end;
                {error, Reason} -> {error, {invalid_backup, Reason}}
            end
    end.

valid_entries(Names) ->
    length(Names) =:= length(lists:usort(Names)) andalso
        lists:all(fun valid_entry/1, Names) andalso
        lists:member("manifest.json", Names) andalso
        lists:member("mnesia.backup", Names).

valid_entry("manifest.json") -> true;
valid_entry("mnesia.backup") -> true;
valid_entry(Name) ->
    Safe = filename:pathtype(Name) =/= absolute andalso
        not lists:member("..", filename:split(Name)) andalso
        binary:match(leveilleur_util:binary(Name), <<"\\">>) =:= nomatch,
    History = lists:prefix("history/", Name) andalso
        (filename:extension(Name) =:= ".parquet" orelse lists:suffix("/", Name)),
    Safe andalso History.

validate_manifest(Path) ->
    case file:read_file(Path) of
        {ok, Body} ->
            case leveilleur_util:json_decode(Body) of
                {ok, #{<<"format_version">> := 1, <<"application">> := <<"leveilleur">>}} -> ok;
                {ok, _} -> {error, {invalid_backup, manifest}};
                {error, Reason} -> {error, {invalid_backup, Reason}}
            end;
        {error, Reason} -> {error, {invalid_backup, Reason}}
    end.

restore_data(DataDir, Work, Safety) ->
    MnesiaDir = filename:join(DataDir, "mnesia"),
    HistoryDir = filename:join(DataDir, "history"),
    ok = filelib:ensure_path(Safety),
    ok = move_existing(MnesiaDir, filename:join(Safety, "mnesia")),
    ok = move_existing(HistoryDir, filename:join(Safety, "history")),
    ok = filelib:ensure_path(MnesiaDir),
    ok = application:set_env(mnesia, dir, MnesiaDir),
    ok = mnesia:create_schema([node()]),
    ok = mnesia:start(),
    try mnesia:restore(filename:join(Work, "mnesia.backup"), [{default_op, recreate_tables}]) of
        {atomic, ok} -> ok;
        {atomic, Tables} when is_list(Tables) -> mnesia:wait_for_tables(Tables, 20000);
        ok -> ok;
        {aborted, Reason} -> erlang:error({mnesia_restore, Reason});
        {error, Reason} -> erlang:error({mnesia_restore, Reason})
    after
        _ = application:stop(mnesia)
    end,
    restore_history(Work, HistoryDir).

restore_history(Work, HistoryDir) ->
    RestoredHistory = filename:join(Work, "history"),
    case filelib:is_dir(RestoredHistory) of
        true -> file:rename(RestoredHistory, HistoryDir);
        false -> filelib:ensure_path(HistoryDir)
    end.

rollback_data(DataDir, Safety) ->
    MnesiaDir = filename:join(DataDir, "mnesia"),
    HistoryDir = filename:join(DataDir, "history"),
    _ = file:del_dir_r(MnesiaDir),
    _ = file:del_dir_r(HistoryDir),
    ok = move_existing(filename:join(Safety, "mnesia"), MnesiaDir),
    ok = move_existing(filename:join(Safety, "history"), HistoryDir).

move_existing(Source, Destination) ->
    case filelib:is_dir(Source) of
        false -> ok;
        true ->
            ok = filelib:ensure_path(filename:dirname(Destination)),
            file:rename(Source, Destination)
    end.

stop_application(false) -> ok;
stop_application(true) ->
    _ = application:stop(leveilleur),
    ok = leveilleur_http:stop().

start_application(false) -> ok;
start_application(true) ->
    case application:ensure_all_started(leveilleur) of
        {ok, _} -> ok;
        {error, Reason} -> {error, {application_restart, Reason}}
    end.

preserved_settings(Keys) ->
    [{Key, leveilleur_store:setting(Key, missing)} || Key <- Keys].

restore_settings([], _WasRunning) -> ok;
restore_settings(Settings, true) ->
    apply_settings(Settings);
restore_settings(Settings, false) ->
    ok = mnesia:start(),
    ok = mnesia:wait_for_tables([settings], 20000),
    try apply_settings(Settings)
    after
        _ = application:stop(mnesia)
    end.

apply_settings(Settings) ->
    lists:foreach(fun(Setting) -> ok = restore_setting(Setting) end, Settings),
    ok.

restore_setting({Key, missing}) -> leveilleur_store:delete(settings, Key);
restore_setting({Key, Value}) -> leveilleur_store:put_setting(Key, Value).

verify_restored(false) -> ok;
verify_restored(true) ->
    case leveilleur_mnesia:healthy() of
        true -> ok;
        false -> {error, unhealthy_after_restore}
    end.

cleanup_work(Work) ->
    _ = file:delete(filename:join(Work, "manifest.json")),
    _ = file:delete(filename:join(Work, "mnesia.backup")),
    file:del_dir(Work).

timestamp_label() ->
    {{Year, Month, Day}, {Hour, Minute, Second}} = calendar:universal_time(),
    lists:flatten(io_lib:format("~4..0B~2..0B~2..0B-~2..0B~2..0B~2..0B", [Year, Month, Day, Hour, Minute, Second])).

unique_id() ->
    integer_to_list(erlang:unique_integer([positive])).
