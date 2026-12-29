-module(leveilleur_history_archive).

-include("leveilleur.hrl").

-export([range/3, partitions/0, files/1, lock/1]).

-define(DAY_MS, 86400000).

range(MonitorId, SinceMs, Limit) ->
    Recent = leveilleur_history:history(MonitorId, Limit, SinceMs),
    RetentionMs = leveilleur_store:setting(retention_hours, 24) * 3600000,
    InMnesia = SinceMs >= erlang:system_time(millisecond) - RetentionMs - 60000,
    case InMnesia orelse length(Recent) >= Limit of
        true -> Recent;
        false ->
            Archived = archived_results(MonitorId, SinceMs),
            Merged = maps:from_list([
                {Result#check_result.key, Result}
                || Result <- Archived ++ Recent
            ]),
            Sorted = lists:sort(fun(A, B) -> A#check_result.key >= B#check_result.key end, maps:values(Merged)),
            lists:sublist(Sorted, Limit)
    end.

%% Compaction deletes files, and a backup lists files before it reads them.
lock(Fun) ->
    global:trans({?MODULE, self()}, Fun, [node()]).

partitions() ->
    Root = filename:join(leveilleur_util:data_dir(), "history"),
    lists:filtermap(fun(Dir) ->
        case partition_start(filename:basename(Dir)) of
            {ok, Start} -> {true, {Start, Dir}};
            error -> false
        end
    end, filelib:wildcard(filename:join(Root, "date=*"))).

files(Dir) ->
    filelib:wildcard(filename:join(Dir, "*.parquet")).

archived_results(MonitorId, SinceMs) ->
    FirstDay = SinceMs - (SinceMs rem ?DAY_MS),
    Files = lists:append([files(Dir) || {Start, Dir} <- partitions(), Start >= FirstDay]),
    lists:append(lists:filtermap(fun(Path) ->
        case leveilleur_parquet_reader:read_file(Path) of
            {ok, Results} ->
                Filtered = [Result || #check_result{key = {Id, Timestamp}} = Result <- Results, Id =:= MonitorId, Timestamp >= SinceMs],
                {true, Filtered};
            {error, _} -> false
        end
    end, Files)).

partition_start("date=" ++ Date) ->
    try
        [Year, Month, Day] = [list_to_integer(Part) || Part <- string:split(Date, "-", all)],
        Seconds = calendar:datetime_to_gregorian_seconds({{Year, Month, Day}, {0, 0, 0}}) - 62167219200,
        {ok, Seconds * 1000}
    catch
        _:_ -> error
    end;
partition_start(_) -> error.
