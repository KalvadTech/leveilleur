-module(leveilleur_history).

-include("leveilleur.hrl").

-export([
    save_result/5,
    history/3,
    range/2,
    latest_statuses/0
]).

save_result(Monitor, Status, LatencyMs, Reason, Metrics) ->
    Timestamp = unique_timestamp(Monitor#monitor.id, erlang:system_time(millisecond)),
    Result = #check_result{
        key = {Monitor#monitor.id, Timestamp},
        status = Status,
        latency_ms = LatencyMs,
        reason = Reason,
        metrics = Metrics
    },
    Current = #monitor_status{
        monitor_id = Monitor#monitor.id,
        status = Status,
        latency_ms = LatencyMs,
        reason = Reason,
        metrics = Metrics,
        checked_at = Timestamp
    },
    ok = leveilleur_mnesia:transaction(fun() ->
        ok = mnesia:write(Result),
        ok = leveilleur_daily_stats:record(Result),
        ok = mnesia:write(Current)
    end),
    arizona_pubsub:broadcast(leveilleur_checks, {check_result, Monitor, Result}),
    gen_server:cast(leveilleur_alerter, {check_result, Monitor, Result}),
    {ok, Result}.

%% The last results, newest first. Walks back by key, so it reads only the rows
%% it returns.
history(MonitorId, Limit, SinceMs) ->
    previous({MonitorId, infinity}, MonitorId, Limit, SinceMs).

previous(_Key, _MonitorId, 0, _SinceMs) -> [];
previous(Key, MonitorId, Limit, SinceMs) ->
    case mnesia:dirty_prev(check_result, Key) of
        {MonitorId, Timestamp} = Previous when Timestamp >= SinceMs ->
            case mnesia:dirty_read(check_result, Previous) of
                [Result] -> [Result | previous(Previous, MonitorId, Limit - 1, SinceMs)];
                [] -> previous(Previous, MonitorId, Limit, SinceMs)
            end;
        _ -> []
    end.

%% All results since a time, oldest first.
range(MonitorId, SinceMs) ->
    mnesia:dirty_select(check_result, [{
        {check_result, {MonitorId, '$1'}, '_', '_', '_', '_'},
        [{'>=', '$1', SinceMs}],
        ['$_']
    }]).

latest_statuses() ->
    maps:from_list([
        {Id, Status}
        || #monitor_status{monitor_id = Id} = Status <- leveilleur_mnesia:all(monitor_status)
    ]).

unique_timestamp(MonitorId, Timestamp) ->
    case mnesia:dirty_read(check_result, {MonitorId, Timestamp}) of
        [] -> Timestamp;
        [_] -> unique_timestamp(MonitorId, Timestamp + 1)
    end.
