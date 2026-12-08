-module(leveilleur_history_stats).

-include("leveilleur.hrl").

-export([summary/2]).

summary(MonitorId, Days) when is_integer(Days), Days >= 1, Days =< 30 ->
    Now = erlang:system_time(millisecond),
    Since = range_start(Now, Days),
    Results = leveilleur_history_archive:range(MonitorId, Since, 1000000),
    Ascending = lists:sort(fun(A, B) -> A#check_result.key =< B#check_result.key end, Results),
    Latencies = lists:sort([Result#check_result.latency_ms || Result <- Results]),
    #{
        days => Days,
        checks => length(Results),
        uptime => availability(Results),
        latency => latency_stats(Latencies),
        series => daily_series(Ascending, Now, Days),
        downtime => downtime_periods(Ascending, Now)
    }.

range_start(Now, Days) ->
    {Date, _} = calendar:system_time_to_universal_time(Now, millisecond),
    Today = calendar:datetime_to_gregorian_seconds({Date, {0, 0, 0}}) - 62167219200,
    (Today - (Days - 1) * 86400) * 1000.

availability([]) -> null;
availability(Results) ->
    Available = length([ok || #check_result{status = Status} <- Results, Status =/= down]),
    round(Available * 1000 / length(Results)) / 10.

latency_stats([]) -> #{};
latency_stats(Latencies) ->
    Count = length(Latencies),
    #{
        min_ms => lists:min(Latencies),
        max_ms => lists:max(Latencies),
        avg_ms => round(lists:sum(Latencies) / Count),
        p95_ms => lists:nth(max(1, ceil(Count * 0.95)), Latencies)
    }.

daily_series(Results, Now, Days) ->
    [day_stats(Results, Now - Offset * 86400000) || Offset <- lists:seq(Days - 1, 0, -1)].

day_stats(Results, Timestamp) ->
    {{Year, Month, Day}, _} = calendar:system_time_to_universal_time(Timestamp, millisecond),
    Date = {Year, Month, Day},
    DayResults = [Result || #check_result{key = {_, ResultTime}} = Result <- Results, result_date(ResultTime) =:= Date],
    Latencies = [Result#check_result.latency_ms || Result <- DayResults],
    #{
        date => iolist_to_binary(io_lib:format("~4..0B-~2..0B-~2..0B", [Year, Month, Day])),
        checks => length(DayResults),
        uptime => availability(DayResults),
        avg_ms => case Latencies of [] -> null; _ -> round(lists:sum(Latencies) / length(Latencies)) end,
        status => day_status(DayResults)
    }.

result_date(Timestamp) ->
    {Date, _} = calendar:system_time_to_universal_time(Timestamp, millisecond),
    Date.

day_status([]) -> pending;
day_status(Results) ->
    Statuses = [Result#check_result.status || Result <- Results],
    case lists:member(down, Statuses) of
        true -> down;
        false -> case lists:member(warn, Statuses) of
            true -> warn;
            false -> up
        end
    end.

downtime_periods(Results, Now) ->
    {Periods, Open} = lists:foldl(fun downtime_step/2, {[], undefined}, Results),
    case Open of
        undefined -> Periods;
        _ -> Periods ++ [close_period(Open, Now)]
    end.

downtime_step(#check_result{status = down} = Result, {Acc, undefined}) ->
    {MonitorId, Timestamp} = Result#check_result.key,
    {Acc, {MonitorId, Timestamp, Result#check_result.reason}};
downtime_step(#check_result{status = down}, {Acc, Open}) ->
    {Acc, Open};
downtime_step(_Result, {Acc, undefined}) ->
    {Acc, undefined};
downtime_step(#check_result{key = {_, Timestamp}}, {Acc, {MonitorId, Start, Reason}}) ->
    Period = #{
        monitor_id => MonitorId,
        start => Start,
        end_time => Timestamp,
        duration_ms => Timestamp - Start,
        reason => Reason
    },
    {Acc ++ [Period], undefined};
downtime_step(_Result, Acc) ->
    Acc.

close_period({MonitorId, Start, Reason}, Now) ->
    #{
        monitor_id => MonitorId,
        start => Start,
        end_time => Now,
        duration_ms => Now - Start,
        reason => Reason
    }.
