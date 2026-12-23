-module(leveilleur_monitors).

-include("leveilleur.hrl").

-export([
    list_monitors/0,
    get_monitor/1,
    create_monitor/1,
    update_monitor/2,
    delete_monitor/1,
    pause_monitor/1,
    resume_monitor/1,
    check_now/1,
    test_probe/1,
    history/3,
    monitor_details/1
]).

list_monitors() ->
    lists:sort(fun(A, B) -> A#monitor.name =< B#monitor.name end, leveilleur_store:all(monitor)).

get_monitor(Id) -> leveilleur_store:read(monitor, Id).

create_monitor(Input) ->
    attempt(fun() ->
        Monitor = leveilleur_validate:monitor(Input, undefined),
        Rules = rules_for_monitor(Input, Monitor),
        ok = leveilleur_store:transaction(fun() ->
            ok = mnesia:write(Monitor),
            lists:foreach(fun(Rule) -> ok = mnesia:write(Rule) end, Rules)
        end),
        ok = notify_change(),
        {ok, Monitor}
    end).

update_monitor(Id, Input) ->
    attempt(fun() ->
        case get_monitor(Id) of
            {ok, Existing} ->
                Monitor = leveilleur_validate:monitor(Input, Existing),
                ReplaceRules = has_key(alert_rules, Input),
                Rules = case ReplaceRules of
                    true -> rules_for_monitor(Input, Monitor);
                    false -> []
                end,
                ok = leveilleur_store:transaction(fun() ->
                    ok = mnesia:write(Monitor),
                    case ReplaceRules of
                        true -> replace_rules(Monitor#monitor.id, Rules);
                        false -> ok
                    end
                end),
                ok = notify_change(),
                {ok, Monitor};
            {error, not_found} -> {error, not_found}
        end
    end).

delete_monitor(Id) ->
    case get_monitor(Id) of
        {ok, _} ->
            Rules = leveilleur_alerts:list_alert_rules(Id),
            Results = mnesia:dirty_select(check_result, [{
                {check_result, {Id, '$1'}, '_', '_', '_', '_'}, [], ['$_']
            }]),
            ok = leveilleur_store:transaction(fun() ->
                lists:foreach(fun(Rule) ->
                    ok = mnesia:delete(alert_state, Rule#alert_rule.id, write),
                    ok = mnesia:delete(alert_rule, Rule#alert_rule.id, write)
                end, Rules),
                lists:foreach(fun(Result) ->
                    ok = mnesia:delete(check_result, Result#check_result.key, write)
                end, Results),
                ok = mnesia:delete(monitor_status, Id, write),
                ok = mnesia:delete(monitor, Id, write)
            end),
            ok = notify_change(),
            ok;
        {error, not_found} -> {error, not_found}
    end.

pause_monitor(Id) -> set_enabled(Id, false).
resume_monitor(Id) -> set_enabled(Id, true).

check_now(Id) ->
    case leveilleur_scheduler:check_now(Id) of
        {ok, Result} -> {ok, leveilleur_dto:result(Result)};
        {error, not_found} -> {error, not_found}
    end.

test_probe(Input) ->
    attempt(fun() ->
        Monitor = leveilleur_validate:monitor(Input, #monitor{id = <<"probe-test">>}),
        {Status, Latency, Reason, Metrics} = leveilleur_probe:run(
            Monitor#monitor.type,
            Monitor#monitor.config,
            Monitor#monitor.timeout_ms
        ),
        {ok, #{
            <<"status">> => leveilleur_util:binary(Status),
            <<"latency_ms">> => Latency,
            <<"reason">> => Reason,
            <<"metrics">> => Metrics
        }}
    end).

history(Id, Limit, SinceMs) ->
    case get_monitor(Id) of
        {ok, _} ->
            Results = leveilleur_store:history(Id, Limit, SinceMs),
            {ok, [leveilleur_dto:result(Result) || Result <- Results]};
        {error, not_found} -> {error, not_found}
    end.

monitor_details(Id) ->
    case get_monitor(Id) of
        {ok, Monitor} ->
            {ok, History} = history(Id, 30, 0),
            Since = erlang:system_time(millisecond) - 86400000,
            DayHistory = [leveilleur_dto:result(R) || R <- leveilleur_history_archive:range(Id, Since, 1000000)],
            {ok, #{
                monitor => Monitor,
                history => lists:reverse(History),
                rules => leveilleur_alerts:list_alert_rules(Id),
                uptime_24h => availability(DayHistory),
                latency_24h => latency_stats(DayHistory),
                checks_24h => length(DayHistory)
            }};
        {error, not_found} -> {error, not_found}
    end.

set_enabled(Id, Enabled) ->
    case get_monitor(Id) of
        {ok, Monitor} ->
            Updated = Monitor#monitor{enabled = Enabled},
            ok = leveilleur_store:write(Updated),
            ok = notify_change(),
            {ok, Updated};
        {error, not_found} -> {error, not_found}
    end.

availability([]) -> null;
availability(History) ->
    Available = length([ok || Result <- History, maps:get(<<"status">>, Result) =/= <<"down">>]),
    round(Available * 1000 / length(History)) / 10.

latency_stats([]) -> #{};
latency_stats(History) ->
    Latencies = lists:sort([maps:get(<<"latency_ms">>, Result) || Result <- History]),
    Count = length(Latencies),
    #{
        min_ms => lists:min(Latencies),
        max_ms => lists:max(Latencies),
        avg_ms => round(lists:sum(Latencies) / Count),
        p95_ms => lists:nth(max(1, ceil(Count * 0.95)), Latencies)
    }.

rules_for_monitor(Input, Monitor) ->
    Inputs = leveilleur_util:get(alert_rules, Input, []),
    case is_list(Inputs) of
        false -> erlang:throw({invalid, <<"alert_rules">>, <<"must be a list">>});
        true ->
            [leveilleur_validate:rule(RuleInput#{<<"monitor_id">> => Monitor#monitor.id}, undefined, false)
             || RuleInput <- Inputs]
    end.

replace_rules(MonitorId, Rules) ->
    Existing = leveilleur_alerts:list_alert_rules(MonitorId),
    lists:foreach(fun(Rule) ->
        ok = mnesia:delete(alert_state, Rule#alert_rule.id, write),
        ok = mnesia:delete(alert_rule, Rule#alert_rule.id, write)
    end, Existing),
    lists:foreach(fun(Rule) -> ok = mnesia:write(Rule) end, Rules).

has_key(Key, Map) -> maps:is_key(Key, Map) orelse maps:is_key(atom_to_binary(Key), Map).

attempt(Fun) ->
    try
        Fun()
    catch
        throw:{invalid, Field, Message} -> {error, {invalid, Field, Message}}
    end.
notify_change() ->
    leveilleur_scheduler:sync(),
    arizona_pubsub:broadcast(leveilleur_config, config_changed),
    ok.
