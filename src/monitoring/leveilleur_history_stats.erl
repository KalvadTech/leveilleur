-module(leveilleur_history_stats).

-include("leveilleur.hrl").

-export([summary/2, latency_stats/1]).

-define(DAY_MS, 86400000).
-define(UNIX_EPOCH_DAYS, 719528).

summary(MonitorId, Days) when is_integer(Days), Days >= 1, Days =< 30 ->
    Now = erlang:system_time(millisecond),
    Today = leveilleur_daily_stats:day(Now),
    FirstDay = Today - Days + 1,
    Rows = leveilleur_daily_stats:rows(MonitorId, FirstDay),
    Checks = lists:sum([Row#daily_stats.checks || Row <- Rows]),
    Down = lists:sum([Row#daily_stats.down || Row <- Rows]),
    #{
        days => Days,
        checks => Checks,
        uptime => availability(Checks, Down),
        latency => latency(MonitorId, FirstDay, Days, Rows),
        series => daily_series(Rows, FirstDay, Today),
        downtime => [period(MonitorId, Period) || Period <- leveilleur_daily_stats:downtime(Rows, Now)]
    }.

latency_stats([]) -> #{};
latency_stats(Latencies) ->
    Sorted = lists:sort(Latencies),
    Count = length(Sorted),
    Percentile = fun(Ratio) -> lists:nth(max(1, ceil(Count * Ratio)), Sorted) end,
    #{
        min_ms => hd(Sorted),
        max_ms => lists:last(Sorted),
        avg_ms => round(lists:sum(Sorted) / Count),
        p50_ms => Percentile(0.50),
        p95_ms => Percentile(0.95),
        p99_ms => Percentile(0.99)
    }.

%% The results of today are always stored, so one day gets exact percentiles.
latency(MonitorId, FirstDay, 1, _Rows) ->
    Results = leveilleur_history:range(MonitorId, FirstDay * ?DAY_MS),
    latency_stats([Result#check_result.latency_ms || Result <- Results]);
latency(_MonitorId, _FirstDay, _Days, Rows) ->
    leveilleur_daily_stats:latency(Rows).

availability(0, _Down) -> null;
availability(Checks, Down) -> round((Checks - Down) * 1000 / Checks) / 10.

daily_series(Rows, FirstDay, Today) ->
    ByDay = maps:from_list([{Day, Row} || #daily_stats{key = {_, Day}} = Row <- Rows]),
    [day_stats(Day, maps:get(Day, ByDay, #daily_stats{})) || Day <- lists:seq(FirstDay, Today)].

day_stats(Day, #daily_stats{checks = Checks, down = Down} = Row) ->
    {Year, Month, Date} = calendar:gregorian_days_to_date(Day + ?UNIX_EPOCH_DAYS),
    #{
        date => iolist_to_binary(io_lib:format("~4..0B-~2..0B-~2..0B", [Year, Month, Date])),
        checks => Checks,
        uptime => availability(Checks, Down),
        avg_ms => case Checks of 0 -> null; _ -> round(Row#daily_stats.sum_ms / Checks) end,
        status => day_status(Row)
    }.

day_status(#daily_stats{checks = 0}) -> pending;
day_status(#daily_stats{down = Down}) when Down > 0 -> down;
day_status(#daily_stats{warn = Warn}) when Warn > 0 -> warn;
day_status(_Row) -> up.

period(MonitorId, {Start, End, Reason}) ->
    #{
        monitor_id => MonitorId,
        start => Start,
        end_time => End,
        duration_ms => End - Start,
        reason => Reason
    }.
