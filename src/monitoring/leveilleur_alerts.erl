-module(leveilleur_alerts).

-include("leveilleur.hrl").

-export([
    list_alert_channels/0,
    get_alert_channel/1,
    create_alert_channel/1,
    update_alert_channel/2,
    delete_alert_channel/1,
    test_alert_channel/1,
    preview_alert_channel/3,
    list_alert_rules/0,
    list_alert_rules/1,
    get_alert_rule/1,
    create_alert_rule/1,
    update_alert_rule/2,
    delete_alert_rule/1
]).

list_alert_channels() ->
    lists:sort(fun(A, B) -> A#alert_channel.name =< B#alert_channel.name end, leveilleur_store:all(alert_channel)).

get_alert_channel(Id) -> leveilleur_store:read(alert_channel, Id).

create_alert_channel(Input) ->
    attempt(fun() ->
        Channel = leveilleur_validate:channel(Input, undefined),
        ok = leveilleur_store:write(Channel),
        ok = notify_change(),
        {ok, Channel}
    end).

update_alert_channel(Id, Input) ->
    attempt(fun() ->
        case get_alert_channel(Id) of
            {ok, Existing} ->
                Channel = leveilleur_validate:channel(Input, Existing),
                ok = leveilleur_store:write(Channel),
                ok = notify_change(),
                {ok, Channel};
            {error, not_found} -> {error, not_found}
        end
    end).

delete_alert_channel(Id) ->
    case get_alert_channel(Id) of
        {ok, _} ->
            case mnesia:dirty_index_read(alert_rule, Id, #alert_rule.channel_id) of
                [] ->
                    ok = leveilleur_store:delete(alert_channel, Id),
                    ok = notify_change(),
                    ok;
                _ -> {error, {in_use, <<"delete the rules using this channel first">>}}
            end;
        {error, not_found} -> {error, not_found}
    end.

test_alert_channel(Id) -> leveilleur_alerter:test_channel(Id).

preview_alert_channel(Id, KindInput, MonitorId) ->
    case get_alert_channel(Id) of
        {ok, Channel} ->
            case preview_event(KindInput, MonitorId) of
                {ok, PreviewEvent} ->
                    Event = leveilleur_alert_channel:with_public_url(PreviewEvent),
                    {ok, #{
                        <<"channel_name">> => Channel#alert_channel.name,
                        <<"medium">> => leveilleur_util:binary(Channel#alert_channel.medium),
                        <<"subject">> => leveilleur_alert_template:subject(Event),
                        <<"title">> => leveilleur_alert_template:title(Event),
                        <<"text">> => leveilleur_alert_template:text(Event),
                        <<"markdown">> => leveilleur_alert_template:markdown(Event),
                        <<"html">> => leveilleur_alert_template:html(Event),
                        <<"json">> => leveilleur_util:json_encode(Event)
                    }};
                {error, Reason} -> {error, Reason}
            end;
        {error, not_found} -> {error, not_found}
    end.

preview_event(Kind, MonitorId) when Kind =:= alert; Kind =:= <<"alert">> ->
    monitor_preview_event(alert, MonitorId);
preview_event(Kind, MonitorId) when Kind =:= recovery; Kind =:= <<"recovery">> ->
    monitor_preview_event(recovery, MonitorId);
preview_event(Kind, _MonitorId) when Kind =:= test; Kind =:= <<"test">> ->
    {ok, #{
        kind => test,
        monitor_name => <<"Le Veilleur test">>,
        status => up,
        reason => <<"test notification">>,
        checked_at => erlang:system_time(millisecond)
    }};
preview_event(_Kind, _MonitorId) ->
    {error, {invalid, <<"kind">>, <<"use alert, recovery, or test">>}}.

monitor_preview_event(Kind, MonitorId) ->
    case leveilleur_monitors:get_monitor(MonitorId) of
        {ok, Monitor} ->
            Status = case leveilleur_store:read(monitor_status, MonitorId) of
                {ok, Current} -> Current;
                {error, not_found} -> #monitor_status{monitor_id = MonitorId}
            end,
            {PreviewStatus, Reason} = case Kind of
                alert ->
                    {down, case Status#monitor_status.status of
                        down -> Status#monitor_status.reason;
                        warn -> Status#monitor_status.reason;
                        _ -> <<"simulated outage for preview">>
                    end};
                recovery -> {up, <<"monitor recovered">>}
            end,
            CheckedAt = case Status#monitor_status.checked_at of
                undefined -> erlang:system_time(millisecond);
                Value -> Value
            end,
            {ok, #{
                kind => Kind,
                monitor_id => Monitor#monitor.id,
                monitor_name => Monitor#monitor.name,
                project_slug => Monitor#monitor.project_slug,
                status => PreviewStatus,
                reason => Reason,
                latency_ms => Status#monitor_status.latency_ms,
                checked_at => CheckedAt
            }};
        {error, not_found} -> {error, not_found}
    end.

list_alert_rules() -> leveilleur_store:all(alert_rule).

list_alert_rules(MonitorId) ->
    mnesia:dirty_index_read(alert_rule, MonitorId, #alert_rule.monitor_id).

get_alert_rule(Id) -> leveilleur_store:read(alert_rule, Id).

create_alert_rule(Input) ->
    attempt(fun() ->
        Rule = leveilleur_validate:rule(Input, undefined),
        ok = leveilleur_store:write(Rule),
        ok = notify_change(),
        {ok, Rule}
    end).

update_alert_rule(Id, Input) ->
    attempt(fun() ->
        case get_alert_rule(Id) of
            {ok, Existing} ->
                Rule = leveilleur_validate:rule(Input, Existing),
                ok = leveilleur_store:write(Rule),
                ok = leveilleur_store:delete(alert_state, Id),
                ok = notify_change(),
                {ok, Rule};
            {error, not_found} -> {error, not_found}
        end
    end).

delete_alert_rule(Id) ->
    case get_alert_rule(Id) of
        {ok, _} ->
            ok = leveilleur_store:transaction(fun() ->
                ok = mnesia:delete(alert_rule, Id, write),
                ok = mnesia:delete(alert_state, Id, write)
            end),
            ok = notify_change(),
            ok;
        {error, not_found} -> {error, not_found}
    end.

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
