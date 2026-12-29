-module(leveilleur_monitor_details_view).
-include_lib("arizona/include/arizona_stateful.hrl").

-include("leveilleur.hrl").

-export([mount/1, render/1, handle_event/3, handle_info/2, unmount/1, details_content/1, trend_panel/1]).

mount(Bindings) ->
    _ = case ?connected of
        true ->
            _ = ?subscribe(leveilleur_checks),
            _ = ?subscribe(leveilleur_auth),
            ?subscribe(leveilleur_config);
        false -> ok
    end,
    Id = maps:get(<<"id">>, Bindings),
    Session = leveilleur_ui:session(maps:get(cookies, Bindings, [])),
    State = maps:merge(Session, #{
        id => maps:get(id, Bindings),
        monitor_id => Id,
        details => leveilleur_ui:details(Id),
        counts => leveilleur_ui:counts(),
        days => 1,
        trend => leveilleur_history_stats:summary(Id, 1)
    }),
    {State, #{}}.

render(Bindings) ->
    ?html({'div', [
        {id, ?get(id)},
        {class, <<"app-shell">>},
        {'data-page', <<"monitor-details">>},
        {'data-csrf', ?get(csrf)},
        {'data-monitor-id', ?get(monitor_id)},
        {'data-authenticated', leveilleur_util:binary(?get(authenticated))}
    ], [
        ?stateless(leveilleur_ui, topbar, #{
            counts => ?get(counts),
            show_health => false,
            admin => ?get(admin),
            authenticated => ?get(authenticated),
            csrf => ?get(csrf),
            user_name => ?get(user_name),
            avatar => ?get(avatar)
        }),
        case ?get(details) of
            {error, not_found} ->
                {main, [{class, <<"main-container">>}], [
                    {'div', [{class, <<"empty-state">>}], [
                        {h1, [], [<<"Monitor not found">>]},
                        {a, [{class, <<"button secondary">>}, {href, <<"/">>}, {az_navigate, true}], [<<"Back to wallboard">>]}
                    ]}
                ]};
            {ok, Details} -> ?stateless(leveilleur_monitor_details_view, details_content, #{details => Details, admin => ?get(admin), days => ?get(days), trend => ?get(trend)})
        end
    ]}).

details_content(Bindings) ->
    Details = ?get(details),
    Admin = ?get(admin),
    Status = maps:get(status, Details),
    Sla = maps:get(sla, Details),
    Latency = maps:get(latency, Sla),
    ?html({main, [{class, <<"main-container">>}], [
        {'div', [{class, <<"admin-heading">>}], [
            {'div', [], [
                {p, [{class, <<"eyebrow">>}], [<<"MONITOR DETAILS">>]},
                {'div', [{class, <<"drawer-title">>}], [
                    {h1, [], [maps:get(name, Details)]},
                    {span, [{class, <<"type-badge">>}], [type_label(maps:get(type, Details))]},
                    {span, [{class, <<"status-label ", (leveilleur_util:binary(Status))/binary>>}], [status_label(Status)]}
                ]}
            ]},
            {'div', [{class, <<"row-actions">>}], [
                case Admin of
                    true ->
                        {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {az_click, arizona_js:push_event(<<"check">>, #{<<"id">> => maps:get(id, Details)})}], [<<"Check Now">>]};
                    false -> <<>>
                end,
                case Admin of
                    true ->
                        {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {az_click, arizona_js:push_event(<<"toggle_pause">>, #{<<"id">> => maps:get(id, Details)})}], [pause_label(Status)]};
                    false -> <<>>
                end,
                case Admin of
                    true -> {a, [{class, <<"button primary">>}, {href, <<"/admin/monitors/", (maps:get(id, Details))/binary, "/edit">>}, {az_navigate, true}], [<<"Edit Monitor">>]};
                    false -> <<>>
                end
            ]}
        ]},
        {section, [{class, <<"panel detail-header">>}], [
            {'div', [{class, <<"mono muted break-all">>}], [maps:get(target, Details)]},
            {p, [], [
                {a, [{href, <<"/status/", (maps:get(project, Details))/binary>>}, {class, <<"link-button">>}, {az_navigate, true}], [maps:get(project, Details)]},
                {span, [{class, <<"mono muted">>}], [
                    <<"  /  ">>, integer_to_binary(maps:get(interval_ms, Details)), <<"ms interval  /  ">>,
                    integer_to_binary(maps:get(timeout_ms, Details)), <<"ms timeout">>
                ]}
            ]},
            {p, [{class, <<"muted">>}], [maps:get(reason, Details)]}
        ]},
        {section, [], [
            {'div', [{class, <<"section-heading">>}], [
                {h2, [], [<<"24h SLA">>]},
                {span, [{class, <<"muted">>}], [integer_to_binary(maps:get(checks, Sla)), <<" checks">>]}
            ]},
            {'div', [{class, <<"sla-grid">>}], [
                sla_card(<<"Availability">>, uptime_value(maps:get(uptime, Sla))),
                sla_card(<<"Checks">>, integer_to_binary(maps:get(checks, Sla))),
                sla_card(<<"Avg latency">>, latency_value(avg_ms, Latency)),
                sla_card(<<"p50 latency">>, latency_value(p50_ms, Latency)),
                sla_card(<<"p95 latency">>, latency_value(p95_ms, Latency)),
                sla_card(<<"p99 latency">>, latency_value(p99_ms, Latency))
            ]}
        ]},
        {section, [{class, <<"status-controls">>}], [
            {h2, [], [<<"History">>]},
            {'div', [{class, <<"segmented">>}], [
                range_button(<<"24h">>, 1, ?get(days)),
                range_button(<<"7d">>, 7, ?get(days)),
                range_button(<<"30d">>, 30, ?get(days))
            ]}
        ]},
        ?stateless(leveilleur_monitor_details_view, trend_panel, #{trend => ?get(trend), days => ?get(days)}),
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Recent history (30 checks)">>]},
            ?stateless(leveilleur_ui, ticks, #{ticks => maps:get(history, Details)})
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Last 10 checks">>]},
            {'div', [{class, <<"log-list">>}], [
                ?each(fun log_row/1, maps:get(logs, Details))
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Alert rules">>]},
            case maps:get(rules, Details) of
                [] -> {p, [{class, <<"muted">>}], [<<"No alert rules attached.">>]};
                Rules -> {'div', [{class, <<"rule-list">>}], [?each(fun rule_row/1, Rules)]}
            end
        ]}
    ]}).

handle_event(<<"history_range">>, #{<<"value">> := Value}, Bindings) ->
    Days = case leveilleur_util:integer(Value, 1) of
        7 -> 7;
        30 -> 30;
        _ -> 1
    end,
    {Bindings#{days => Days, trend => leveilleur_history_stats:summary(maps:get(monitor_id, Bindings), Days)}, #{}, []};
handle_event(Event, Payload, Bindings) ->
    case leveilleur_ui:authorization(Bindings) of
        admin -> authorized_event(Event, Payload, Bindings);
        user -> {leveilleur_ui:refresh_auth(Bindings), #{}, []};
        unauthorized -> {leveilleur_ui:refresh_auth(Bindings), #{}, [arizona_js:reload()]}
    end.

authorized_event(<<"check">>, #{<<"id">> := Id}, Bindings) ->
    _ = leveilleur_service:check_now(Id),
    {refresh(Bindings), #{}, []};
authorized_event(<<"toggle_pause">>, #{<<"id">> := Id}, Bindings) ->
    case leveilleur_service:get_monitor(Id) of
        {ok, #monitor{enabled = true}} -> _ = leveilleur_service:pause_monitor(Id), ok;
        {ok, #monitor{enabled = false}} -> _ = leveilleur_service:resume_monitor(Id), ok;
        {error, not_found} -> ok
    end,
    {refresh(Bindings), #{}, []};
authorized_event(_Event, _Payload, Bindings) ->
    {Bindings, #{}, []}.

handle_info({check_result, #monitor{id = Id}, _Result}, #{monitor_id := Id} = Bindings) -> {refresh(Bindings), #{}, []};
handle_info({check_result, _Monitor, _Result}, Bindings) -> {Bindings#{counts => leveilleur_ui:counts()}, #{}, []};
handle_info(config_changed, Bindings) -> {refresh(Bindings), #{}, []};
handle_info({session_revoked, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info({role_changed, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info(_Info, Bindings) -> {Bindings, #{}, []}.

unmount(_Bindings) -> ok.

refresh(Bindings0) ->
    Bindings = leveilleur_ui:refresh_auth(Bindings0),
    Days = maps:get(days, Bindings, 1),
    Bindings#{
        details => leveilleur_ui:details(maps:get(monitor_id, Bindings)),
        counts => leveilleur_ui:counts(),
        trend => leveilleur_history_stats:summary(maps:get(monitor_id, Bindings), Days)
    }.

range_button(Label, Days, Current) ->
    {button, [{type, <<"button">>}, {class, case Days =:= Current of true -> <<"active">>; false -> <<>> end}, {az_click, arizona_js:push_event(<<"history_range">>, #{<<"value">> => integer_to_binary(Days)})}], [Label]}.

trend_panel(Bindings) ->
    Trend = ?get(trend),
    Series = maps:get(series, Trend),
    Downtime = maps:get(downtime, Trend),
    ?html({section, [{class, <<"panel">>}], [
        {'div', [{class, <<"section-heading">>}], [
            {h2, [], [<<"Daily availability">>]},
            {span, [{class, <<"muted">>}], [integer_to_binary(?get(days)), <<" days">>]}
        ]},
        {'div', [{class, <<"trend-chart">>}], [?each(fun trend_day/1, Series)]},
        case Downtime of
            [] -> {p, [{class, <<"muted">>}], [<<"No downtime in this period.">>]};
            _ ->
                {'div', [{class, <<"downtime-list">>}], [
                    {h3, [], [<<"Downtime">>]},
                    ?each(fun downtime_row/1, Downtime)
                ]}
        end
    ]}).

trend_day(#{date := Date, uptime := Uptime, avg_ms := Average, status := Status, checks := Checks}) ->
    Title = [Date, <<" / ">>, integer_to_binary(Checks), <<" checks / ">>, uptime_text(Uptime), <<" uptime / avg ">>, latency_text(Average)],
    Height = case Uptime of
        null -> 4;
        _ -> max(4, round(Uptime))
    end,
    {'div', [{class, <<"trend-day">>}], [
        {span, [{class, <<"trend-value mono">>}], [uptime_text(Uptime)]},
        {span, [{class, <<"trend-bar ", (leveilleur_util:binary(Status))/binary>>}, {style, <<"height:", (integer_to_binary(Height))/binary, "%">>}, {title, Title}], []},
        {span, [{class, <<"trend-date mono">>}], [binary:part(Date, 5, 5)]}
    ]}.

downtime_row(Period) ->
    {'div', [{class, <<"downtime-row">>}], [
        {span, [{class, <<"mono muted">>}], [leveilleur_util:iso8601(maps:get(start, Period)), <<" to ">>, leveilleur_util:iso8601(maps:get(end_time, Period))]},
        {span, [{class, <<"mono">>}], [duration_label(maps:get(duration_ms, Period))]},
        {span, [{class, <<"truncate">>}], [maps:get(reason, Period, <<>>)]}
    ]}.

uptime_text(null) -> <<"No data">>;
uptime_text(Value) -> [leveilleur_util:binary(Value), <<"%">>].

latency_text(null) -> <<"No data">>;
latency_text(Value) -> [integer_to_binary(Value), <<"ms">>].

duration_label(Milliseconds) when Milliseconds >= 3600000 -> [integer_to_binary(Milliseconds div 3600000), <<"h">>];
duration_label(Milliseconds) when Milliseconds >= 60000 -> [integer_to_binary(Milliseconds div 60000), <<"m">>];
duration_label(Milliseconds) -> [integer_to_binary(Milliseconds div 1000), <<"s">>].

sla_card(Label, Value) ->
    {'div', [{class, <<"sla-card">>}], [
        {span, [{class, <<"muted">>}], [Label]},
        {strong, [{class, <<"mono">>}], [Value]}
    ]}.

uptime_value(null) -> <<"No data">>;
uptime_value(Value) -> [leveilleur_util:binary(Value), <<"%">>].

latency_value(Key, Latency) ->
    case maps:get(Key, Latency, undefined) of
        undefined -> <<"No data">>;
        Value -> [integer_to_binary(Value), <<"ms">>]
    end.

log_row(Result) ->
    {'div', [{class, <<"log-row">>}], [
        {span, [{class, <<"mono muted">>}], [maps:get(<<"timestamp">>, Result)]},
        {span, [{class, <<"status-label ", (maps:get(<<"status">>, Result))/binary>>}], [maps:get(<<"status">>, Result)]},
        {span, [{class, <<"mono">>}], [integer_to_binary(maps:get(<<"latency_ms">>, Result)), <<"ms">>]},
        {span, [{class, <<"truncate">>}], [maps:get(<<"reason">>, Result)]}
    ]}.

rule_row(Rule) ->
    {'div', [{class, <<"rule-row">>}], [
        {strong, [], [maps:get(channel, Rule)]},
        {span, [{class, <<"mono muted">>}], [
            <<"on ">>, maps:get(trigger, Rule),
            <<" after ">>, integer_to_binary(maps:get(threshold, Rule)), <<" checks">>
        ]}
    ]}.

type_label(http) -> <<"HTTP">>;
type_label(tls_cert) -> <<"TLS">>;
type_label(tcp) -> <<"TCP">>;
type_label(dns) -> <<"DNS">>;
type_label(leveilleur_node) -> <<"NODE">>.

status_label(down) -> <<"DOWN">>;
status_label(warn) -> <<"WARN">>;
status_label(up) -> <<"UP">>;
status_label(paused) -> <<"PAUSED">>;
status_label(pending) -> <<"PENDING">>.

pause_label(paused) -> <<"Resume Monitor">>;
pause_label(_) -> <<"Pause Monitor">>.
