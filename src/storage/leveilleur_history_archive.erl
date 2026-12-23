-module(leveilleur_history_archive).

-include("leveilleur.hrl").

-export([range/3]).

range(MonitorId, SinceMs, Limit) ->
    Recent = leveilleur_history:history(MonitorId, Limit, SinceMs),
    RetentionMs = leveilleur_store:setting(retention_hours, 24) * 3600000,
    InMnesia = SinceMs >= erlang:system_time(millisecond) - RetentionMs,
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

archived_results(MonitorId, SinceMs) ->
    Files = filelib:wildcard(filename:join([leveilleur_util:data_dir(), "history", "date=*", "*.parquet"])),
    lists:append(lists:filtermap(fun(Path) ->
        case leveilleur_parquet_reader:read_file(Path) of
            {ok, Results} ->
                Filtered = [Result || #check_result{key = {Id, Timestamp}} = Result <- Results, Id =:= MonitorId, Timestamp >= SinceMs],
                {true, Filtered};
            {error, _} -> false
        end
    end, Files)).
