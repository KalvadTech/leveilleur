-module(leveilleur_mcp).
-behaviour(arizona_mcp).

-export([authorize/1]).
-export([init/1, tools/1, handle_tool/4, resources/1, read_resource/2]).

authorize(Req0) ->
    {Headers, _Req} = arizona_req:headers(Req0),
    case leveilleur_auth:authenticate_headers(Headers, write) of
        {ok, _Auth} -> ok;
        {error, forbidden} -> {reject, 403};
        {error, unauthorized} -> {reject, 401}
    end.

init(_InitParams) ->
    {ok, #{name => <<"leveilleur">>, version => <<"0.1.0">>}, #{tools => #{}, resources => #{}}, #{}}.

tools(_State) ->
    Definitions = [
        {get_status_summary, <<"Overall health, issues, and 24h uptime stats">>, []},
        {get_monitor_history, <<"Recent checks, latency, and failure reasons">>, [monitor_id]},
        {trigger_probe, <<"Run an immediate monitor check">>, [monitor_id]},
        {test_alert_channel, <<"Send a test through an existing alert channel">>, [channel_id]},
        {list_projects, <<"List projects">>, []},
        {create_project, <<"Create a project">>, [slug, name]},
        {update_project, <<"Update a project">>, [slug]},
        {delete_project, <<"Delete an empty project">>, [slug]},
        {list_monitors, <<"List monitors and current status">>, []},
        {create_monitor, <<"Create a monitor and optional alert rules">>, [name, project_slug, type, config]},
        {update_monitor, <<"Update a monitor">>, [monitor_id]},
        {delete_monitor, <<"Delete a monitor and its history">>, [monitor_id]},
        {pause_monitor, <<"Pause a monitor">>, [monitor_id]},
        {resume_monitor, <<"Resume a monitor">>, [monitor_id]},
        {list_alert_channels, <<"List alert channels with secrets masked">>, []},
        {create_alert_channel, <<"Create an alert channel">>, [name, medium, config]},
        {update_alert_channel, <<"Update an alert channel">>, [channel_id]},
        {delete_alert_channel, <<"Delete an unused alert channel">>, [channel_id]},
        {list_alert_rules, <<"List alert rules">>, []},
        {create_alert_rule, <<"Create an alert rule">>, [monitor_id, channel_id]},
        {update_alert_rule, <<"Update an alert rule">>, [rule_id]},
        {delete_alert_rule, <<"Delete an alert rule">>, [rule_id]},
        {list_maintenance_windows, <<"List maintenance windows">>, []},
        {create_maintenance_window, <<"Create a maintenance window">>, [target, weekdays, start_minute, end_minute, timezone]},
        {update_maintenance_window, <<"Update a maintenance window">>, [id]},
        {delete_maintenance_window, <<"Delete a maintenance window">>, [id]},
        {list_announcements, <<"List announcements">>, []},
        {create_announcement, <<"Create an announcement">>, [title]},
        {update_announcement, <<"Update an announcement">>, [id]},
        {delete_announcement, <<"Delete an announcement">>, [id]}
    ],
    [#{
        name => atom_to_binary(Name),
        description => Description,
        input_schema => #{
            type => <<"object">>,
            properties => maps:from_list([{Key, #{type => property_type(Key)}} || Key <- Required]),
            required => [atom_to_binary(Key) || Key <- Required]
        }
    } || {Name, Description, Required} <- Definitions].

handle_tool(Name, Args, _Ctx, State) ->
    try do_call(binary_to_existing_atom(Name), Args) of
        {ok, Data} -> reply(Data, State);
        {error, Reason} -> {error, leveilleur_dto:error(Reason), State}
    catch
        _:_ -> {error, <<"tool call failed">>, State}
    end.

resources(_State) ->
    [#{
        uri => <<"monitor://incidents/active">>,
        name => <<"Active incidents">>,
        description => <<"Monitors currently down or warning">>,
        mime_type => <<"application/json">>
    }].

read_resource(<<"monitor://incidents/active">>, State) ->
    Data = #{<<"incidents">> => leveilleur_service:active_incidents()},
    {reply, leveilleur_util:json_encode(Data), State};
read_resource(_Uri, State) ->
    {error, <<"unknown resource">>, State}.

do_call(get_status_summary, _Args) -> {ok, leveilleur_service:status_summary()};
do_call(get_monitor_history, Args) ->
    monitor_history(Args);
do_call(trigger_probe, Args) -> leveilleur_service:check_now(required(monitor_id, Args));
do_call(test_alert_channel, Args) ->
    case leveilleur_service:test_alert_channel(required(channel_id, Args)) of
        ok -> {ok, #{<<"sent">> => true}};
        {error, Reason} -> {error, Reason}
    end;
do_call(list_projects, _Args) -> {ok, [leveilleur_dto:project(P) || P <- leveilleur_service:list_projects()]};
do_call(create_project, Args) -> project_result(leveilleur_service:create_project(Args));
do_call(update_project, Args) -> project_result(leveilleur_service:update_project(required(slug, Args), Args));
do_call(delete_project, Args) -> deleted(leveilleur_service:delete_project(required(slug, Args)));
do_call(list_monitors, _Args) -> {ok, [leveilleur_dto:monitor(M) || M <- leveilleur_service:list_monitors()]};
do_call(create_monitor, Args) -> monitor_result(leveilleur_service:create_monitor(Args));
do_call(update_monitor, Args) -> monitor_result(leveilleur_service:update_monitor(required(monitor_id, Args), Args));
do_call(delete_monitor, Args) -> deleted(leveilleur_service:delete_monitor(required(monitor_id, Args)));
do_call(pause_monitor, Args) -> monitor_result(leveilleur_service:pause_monitor(required(monitor_id, Args)));
do_call(resume_monitor, Args) -> monitor_result(leveilleur_service:resume_monitor(required(monitor_id, Args)));
do_call(list_alert_channels, _Args) -> {ok, [leveilleur_dto:channel(C) || C <- leveilleur_service:list_alert_channels()]};
do_call(create_alert_channel, Args) -> channel_result(leveilleur_service:create_alert_channel(Args));
do_call(update_alert_channel, Args) -> channel_result(leveilleur_service:update_alert_channel(required(channel_id, Args), Args));
do_call(delete_alert_channel, Args) -> deleted(leveilleur_service:delete_alert_channel(required(channel_id, Args)));
do_call(list_alert_rules, _Args) -> {ok, [leveilleur_dto:rule(R) || R <- leveilleur_service:list_alert_rules()]};
do_call(create_alert_rule, Args) -> rule_result(leveilleur_service:create_alert_rule(Args));
do_call(update_alert_rule, Args) -> rule_result(leveilleur_service:update_alert_rule(required(rule_id, Args), Args));
do_call(delete_alert_rule, Args) -> deleted(leveilleur_service:delete_alert_rule(required(rule_id, Args)));
do_call(list_maintenance_windows, _Args) ->
    {ok, [leveilleur_dto:maintenance_window(W) || W <- leveilleur_service:list_maintenance_windows()]};
do_call(create_maintenance_window, Args) ->
    maintenance_result(leveilleur_service:create_maintenance_window(Args));
do_call(update_maintenance_window, Args) ->
    maintenance_result(leveilleur_service:update_maintenance_window(required(id, Args), Args));
do_call(delete_maintenance_window, Args) ->
    deleted(leveilleur_service:delete_maintenance_window(required(id, Args)));
do_call(list_announcements, _Args) ->
    {ok, [leveilleur_dto:announcement(A) || A <- leveilleur_service:list_announcements()]};
do_call(create_announcement, Args) ->
    announcement_result(leveilleur_service:create_announcement(Args));
do_call(update_announcement, Args) ->
    announcement_result(leveilleur_service:update_announcement(required(id, Args), Args));
do_call(delete_announcement, Args) ->
    deleted(leveilleur_service:delete_announcement(required(id, Args))).

project_result({ok, Value}) -> {ok, leveilleur_dto:project(Value)};
project_result(Error) -> Error.
monitor_result({ok, Value}) -> {ok, leveilleur_dto:monitor(Value)};
monitor_result(Error) -> Error.
channel_result({ok, Value}) -> {ok, leveilleur_dto:channel(Value)};
channel_result(Error) -> Error.
rule_result({ok, Value}) -> {ok, leveilleur_dto:rule(Value)};
rule_result(Error) -> Error.
maintenance_result({ok, Value}) -> {ok, leveilleur_dto:maintenance_window(Value)};
maintenance_result(Error) -> Error.
announcement_result({ok, Value}) -> {ok, leveilleur_dto:announcement(Value)};
announcement_result(Error) -> Error.

deleted(ok) -> {ok, #{<<"deleted">> => true}};
deleted({error, Reason}) -> {error, Reason}.

required(Key, Args) -> maps:get(atom_to_binary(Key), Args).

monitor_history(Args) ->
    monitor_history_days(maps:get(<<"days">>, Args, undefined), required(monitor_id, Args), Args).

monitor_history_days(undefined, Id, Args) ->
    Limit = min(1000, max(1, leveilleur_util:integer(maps:get(<<"limit">>, Args, 100), 100))),
    Since = max(0, leveilleur_util:integer(maps:get(<<"since_ms">>, Args, 0), 0)),
    history_with_trends(leveilleur_service:history(Id, Limit, Since));
monitor_history_days(DaysInput, Id, _Args) ->
    Days = min(30, max(1, leveilleur_util:integer(DaysInput, 1))),
    {ok, leveilleur_service:history_summary(Id, Days)}.

history_with_trends({ok, Results}) ->
    Latencies = [maps:get(<<"latency_ms">>, Result) || Result <- Results],
    Stats = case Latencies of
        [] -> #{<<"samples">> => 0};
        _ -> #{
            <<"samples">> => length(Latencies),
            <<"min_ms">> => lists:min(Latencies),
            <<"max_ms">> => lists:max(Latencies),
            <<"avg_ms">> => round(lists:sum(Latencies) / length(Latencies))
        }
    end,
    {ok, #{<<"history">> => Results, <<"latency">> => Stats}};
history_with_trends(Error) -> Error.

property_type(config) -> <<"object">>;
property_type(alert_rules) -> <<"array">>;
property_type(weekdays) -> <<"array">>;
property_type(start_minute) -> <<"integer">>;
property_type(end_minute) -> <<"integer">>;
property_type(days) -> <<"integer">>;
property_type(starts_at) -> <<"integer">>;
property_type(ends_at) -> <<"integer">>;
property_type(_) -> <<"string">>.

reply(Data, State) ->
    Content = [#{type => <<"text">>, text => leveilleur_util:json_encode(Data)}],
    {reply, #{content => Content, structured_content => Data}, State}.
