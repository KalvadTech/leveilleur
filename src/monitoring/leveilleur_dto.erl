-module(leveilleur_dto).
-compile({no_auto_import, [monitor/2]}).

-include("leveilleur.hrl").

-export([
    project/1,
    monitor/1,
    monitor/2,
    result/1,
    channel/1,
    channel/2,
    rule/1,
    maintenance_window/1,
    announcement/1,
    api_key/1,
    user/1,
    status/1,
    settings/1,
    uptime/1,
    error/1
]).

project(#project{} = Project) ->
    #{
        <<"slug">> => Project#project.slug,
        <<"name">> => Project#project.name,
        <<"public">> => Project#project.public,
        <<"display_mode">> => leveilleur_util:binary(Project#project.display_mode)
    }.

monitor(Monitor) ->
    Status = case leveilleur_store:read(monitor_status, Monitor#monitor.id) of
        {ok, Value} -> Value;
        {error, not_found} -> #monitor_status{monitor_id = Monitor#monitor.id}
    end,
    monitor(Monitor, Status).

monitor(Monitor, Status) ->
    ActualStatus = case Monitor#monitor.enabled of
        true -> Status#monitor_status.status;
        false -> paused
    end,
    Base = #{
        <<"id">> => Monitor#monitor.id,
        <<"project_slug">> => Monitor#monitor.project_slug,
        <<"name">> => Monitor#monitor.name,
        <<"type">> => leveilleur_util:binary(Monitor#monitor.type),
        <<"config">> => mask_config(Monitor#monitor.config),
        <<"interval_ms">> => Monitor#monitor.interval_ms,
        <<"timeout_ms">> => Monitor#monitor.timeout_ms,
        <<"show_on_status_page">> => Monitor#monitor.show_on_status_page,
        <<"enabled">> => Monitor#monitor.enabled,
        <<"status">> => leveilleur_util:binary(ActualStatus),
        <<"latency_ms">> => Status#monitor_status.latency_ms,
        <<"reason">> => Status#monitor_status.reason,
        <<"metrics">> => Status#monitor_status.metrics,
        <<"checked_at">> => Status#monitor_status.checked_at
    },
    Base#{<<"uptime_24h">> => uptime(Monitor#monitor.id)}.

result(#check_result{key = {MonitorId, Timestamp}} = Result) ->
    #{
        <<"monitor_id">> => MonitorId,
        <<"timestamp_ms">> => Timestamp,
        <<"timestamp">> => leveilleur_util:iso8601(Timestamp),
        <<"status">> => leveilleur_util:binary(Result#check_result.status),
        <<"latency_ms">> => Result#check_result.latency_ms,
        <<"reason">> => Result#check_result.reason,
        <<"metrics">> => Result#check_result.metrics
    }.

channel(Channel) -> channel(Channel, true).

channel(#alert_channel{} = Channel, MaskSecrets) ->
    Config = case MaskSecrets of
        true -> mask_config(Channel#alert_channel.config);
        false -> Channel#alert_channel.config
    end,
    #{
        <<"id">> => Channel#alert_channel.id,
        <<"name">> => Channel#alert_channel.name,
        <<"medium">> => leveilleur_util:binary(Channel#alert_channel.medium),
        <<"config">> => Config
    }.

rule(#alert_rule{} = Rule) ->
    #{
        <<"id">> => Rule#alert_rule.id,
        <<"monitor_id">> => Rule#alert_rule.monitor_id,
        <<"channel_id">> => Rule#alert_rule.channel_id,
        <<"trigger_on">> => [leveilleur_util:binary(Status) || Status <- Rule#alert_rule.trigger_on],
        <<"failure_threshold">> => Rule#alert_rule.failure_threshold,
        <<"notify_recovery">> => Rule#alert_rule.notify_recovery,
        <<"repeat_every_ms">> => Rule#alert_rule.repeat_every_ms
    }.

maintenance_window(#maintenance_window{} = Window) ->
    #{
        <<"id">> => Window#maintenance_window.id,
        <<"target">> => maintenance_target(Window),
        <<"weekdays">> => Window#maintenance_window.weekdays,
        <<"start_minute">> => Window#maintenance_window.start_minute,
        <<"end_minute">> => Window#maintenance_window.end_minute,
        <<"timezone">> => Window#maintenance_window.timezone
    }.

maintenance_target(#maintenance_window{monitor_id = Id}) when is_binary(Id) -> <<"monitor:", Id/binary>>;
maintenance_target(#maintenance_window{project_slug = Slug}) -> <<"project:", Slug/binary>>.

announcement(#announcement{} = Announcement) ->
    #{
        <<"id">> => Announcement#announcement.id,
        <<"project_slug">> => case Announcement#announcement.project_slug of
            undefined -> null;
            Slug -> Slug
        end,
        <<"title">> => Announcement#announcement.title,
        <<"body">> => Announcement#announcement.body,
        <<"severity">> => leveilleur_util:binary(Announcement#announcement.severity),
        <<"starts_at">> => Announcement#announcement.starts_at,
        <<"ends_at">> => case Announcement#announcement.ends_at of
            undefined -> null;
            EndsAt -> EndsAt
        end,
        <<"created_at">> => Announcement#announcement.created_at
    }.

api_key(#api_key{} = Key) ->
    #{
        <<"id">> => Key#api_key.id,
        <<"name">> => Key#api_key.name,
        <<"scopes">> => [leveilleur_util:binary(Scope) || Scope <- Key#api_key.scopes],
        <<"created_at">> => Key#api_key.created_at
    }.

user(#user{} = User) ->
    #{
        <<"sub">> => User#user.sub,
        <<"email">> => User#user.email,
        <<"name">> => User#user.name,
        <<"picture">> => User#user.picture,
        <<"role">> => leveilleur_util:binary(User#user.role),
        <<"created_at">> => User#user.created_at,
        <<"last_login">> => User#user.last_login
    }.

status(#monitor_status{} = Status) ->
    #{
        <<"monitor_id">> => Status#monitor_status.monitor_id,
        <<"status">> => leveilleur_util:binary(Status#monitor_status.status),
        <<"latency_ms">> => Status#monitor_status.latency_ms,
        <<"reason">> => Status#monitor_status.reason,
        <<"metrics">> => Status#monitor_status.metrics,
        <<"checked_at">> => Status#monitor_status.checked_at
    }.

settings(Settings) ->
    maps:map(fun
        (oidc, Value) when is_map(Value) -> mask_config(Value);
        (smtp_defaults, Value) when is_map(Value) -> mask_config(Value);
        (sentry, Value) when is_map(Value) -> mask_config(Value);
        (_, Value) -> Value
    end, Settings).

uptime(MonitorId) ->
    Since = erlang:system_time(millisecond) - 86400000,
    Results = leveilleur_store:history(MonitorId, 1000000, Since),
    case Results of
        [] -> null;
        _ ->
            Available = length([ok || R <- Results, R#check_result.status =/= down]),
            round(Available * 1000 / length(Results)) / 10
    end.

error(not_found) -> <<"not found">>;
error(unauthorized) -> <<"authentication required">>;
error(forbidden) -> <<"insufficient scope">>;
error(invalid_json) -> <<"invalid JSON">>;
error({invalid, Field, Message}) ->
    leveilleur_util:json_encode(#{<<"field">> => Field, <<"message">> => Message});
error({in_use, Message}) -> Message;
error(Reason) -> leveilleur_util:format_reason(Reason).

mask_config(Config) ->
    maps:map(fun(Key, Value) ->
        case sensitive_key(Key) of
            true -> <<"********">>;
            false when Key =:= headers, is_map(Value) -> maps:map(fun mask_header/2, Value);
            false -> Value
        end
    end, Config).

mask_header(Key, Value) ->
    Lower = string:lowercase(leveilleur_util:binary(Key)),
    case lists:member(Lower, [<<"authorization">>, <<"proxy-authorization">>, <<"x-api-key">>]) of
        true -> <<"********">>;
        false -> Value
    end.

sensitive_key(password) -> true;
sensitive_key(token) -> true;
sensitive_key(secret) -> true;
sensitive_key(client_secret) -> true;
sensitive_key(api_key) -> true;
sensitive_key(api_secret) -> true;
sensitive_key(dsn) -> true;
sensitive_key(<<"dsn">>) -> true;
sensitive_key(<<"password">>) -> true;
sensitive_key(<<"token">>) -> true;
sensitive_key(<<"secret">>) -> true;
sensitive_key(<<"client_secret">>) -> true;
sensitive_key(<<"api_key">>) -> true;
sensitive_key(<<"api_secret">>) -> true;
sensitive_key(_) -> false.
