-module(leveilleur_history).

-include("leveilleur.hrl").

-define(TABLES, [
    {settings, set, record_info(fields, settings)},
    {project, set, record_info(fields, project)},
    {monitor, set, record_info(fields, monitor)},
    {check_result, ordered_set, record_info(fields, check_result)},
    {monitor_status, set, record_info(fields, monitor_status)},
    {alert_channel, set, record_info(fields, alert_channel)},
    {alert_rule, set, record_info(fields, alert_rule)},
    {alert_state, set, record_info(fields, alert_state)},
    {api_key, set, record_info(fields, api_key)},
    {user, set, record_info(fields, user)},
    {local_user, set, record_info(fields, local_user)},
    {login_attempt, set, record_info(fields, login_attempt)},
    {session, set, record_info(fields, session)},
    {oidc_request, set, record_info(fields, oidc_request)}
]).

-export([
    save_result/5,
    history/3,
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
        ok = mnesia:write(Current)
    end),
    arizona_pubsub:broadcast(leveilleur_checks, {check_result, Monitor, Result}),
    gen_server:cast(leveilleur_alerter, {check_result, Monitor, Result}),
    {ok, Result}.

history(MonitorId, Limit, SinceMs) ->
    Start = {MonitorId, SinceMs},
    End = {MonitorId, 16#7fffffffffffffff},
    Rows = mnesia:dirty_select(check_result, [{
        {check_result, '$1', '$2', '$3', '$4', '$5'},
        [{'>=', '$1', {const, Start}}, {'=<', '$1', {const, End}}],
        ['$_']
    }]),
    Sorted = lists:sort(fun(A, B) -> A#check_result.key =< B#check_result.key end, Rows),
    lists:sublist(lists:reverse(Sorted), Limit).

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
