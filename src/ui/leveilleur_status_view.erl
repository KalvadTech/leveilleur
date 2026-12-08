-module(leveilleur_status_view).
-include_lib("arizona/include/arizona_stateful.hrl").

-include("leveilleur.hrl").

-export([mount/1, render/1, handle_event/3, handle_info/2, unmount/1, status_content/1]).

mount(Bindings) ->
    _ = case ?connected of
        true ->
            _ = ?subscribe(leveilleur_checks),
            _ = ?subscribe(leveilleur_auth),
            ?subscribe(leveilleur_config);
        false -> ok
    end,
    Slug = maps:get(<<"slug">>, Bindings),
    Session = leveilleur_ui:session(maps:get(cookies, Bindings, [])),
    Project = leveilleur_service:get_project(Slug),
    Items = leveilleur_ui:items(Slug),
    Mode = case Project of
        {ok, #project{display_mode = DisplayMode}} -> DisplayMode;
        {error, not_found} -> grid
    end,
    State = maps:merge(Session, #{
        id => maps:get(id, Bindings),
        slug => Slug,
        project => Project,
        monitors => leveilleur_ui:stream(Items),
        counts => leveilleur_ui:counts(),
        mode => Mode,
        updated_at => leveilleur_util:iso8601(erlang:system_time(millisecond))
    }),
    {State, #{}}.

render(Bindings) ->
    ?html({'div', [
        {id, ?get(id)},
        {class, <<"app-shell">>},
        {'data-page', <<"status">>},
        {'data-csrf', ?get(csrf)},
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
        case ?get(project) of
            {error, not_found} ->
                {main, [{class, <<"main-container">>}], [
                    {'div', [{class, <<"empty-state">>}], [
                        {h1, [], [<<"Project not found">>]}
                    ]}
                ]};
            {ok, _} -> ?stateless(leveilleur_status_view, status_content, #{project => ?get(project), monitors => ?get(monitors), mode => ?get(mode), updated_at => ?get(updated_at)})
        end
    ]}).

status_content(Bindings) ->
    {ok, Project} = ?get(project),
    Items = arizona_stream:to_list(?get(monitors)),
    Health = health(Items),
    ?html({main, [{class, <<"main-container">>}], [
        {section, [{class, <<"status-controls">>}], [
            {'div', [], [
                {p, [{class, <<"eyebrow">>}], [<<"PROJECT STATUS">>]},
                {h1, [], [Project#project.name]}
            ]},
            {'div', [{class, <<"segmented">>}], [
                mode_button(<<"grid">>, grid, ?get(mode)),
                mode_button(<<"list">>, list, ?get(mode)),
                mode_button(<<"uptime_bars">>, uptime_bars, ?get(mode))
            ]}
        ]},
        {section, [{class, <<"status-banner ", (leveilleur_util:binary(Health))/binary>>}], [
            {'div', [{class, <<"status-banner-title">>}], [
                {span, [{class, <<"status-dot ", (leveilleur_util:binary(Health))/binary>>}], []},
                {h2, [], [health_label(Health)]}
            ]},
            {'div', [{class, <<"mono muted">>}], [<<"Live / ">>, ?get(updated_at)]}
        ]},
        case Items of
            [] -> {'div', [{class, <<"empty-state">>}], [<<"No public monitors in this project.">>]};
            _ ->
                {'div', [{class, display_class(?get(mode))}], [
                    case ?get(mode) of
                        grid -> ?each(fun(Item, Key) -> {'div', [{class, <<"stream-item">>}, {az_key, Key}], [?stateless(leveilleur_ui, monitor_card, Item)]} end, ?get(monitors));
                        list -> ?each(fun(Item, Key) -> {'div', [{class, <<"stream-item">>}, {az_key, Key}], [?stateless(leveilleur_ui, status_row, Item)]} end, ?get(monitors));
                        uptime_bars -> ?each(fun(Item, Key) -> {'div', [{class, <<"stream-item">>}, {az_key, Key}], [?stateless(leveilleur_ui, uptime_card, Item)]} end, ?get(monitors))
                    end
                ]}
        end
    ]}).

handle_event(<<"mode">>, #{<<"value">> := Value}, Bindings) ->
    Mode = case Value of
        <<"list">> -> list;
        <<"uptime_bars">> -> uptime_bars;
        _ -> grid
    end,
    {Bindings#{mode => Mode}, #{}, []};
handle_event(_Event, _Payload, Bindings) -> {Bindings, #{}, []}.

handle_info({check_result, _Monitor, _Result}, Bindings) -> {refresh(Bindings), #{}, []};
handle_info(config_changed, Bindings) -> {refresh(Bindings), #{}, []};
handle_info({session_revoked, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info({role_changed, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info(_Info, Bindings) -> {Bindings, #{}, []}.

unmount(_Bindings) -> ok.

refresh(Bindings0) ->
    Bindings = leveilleur_ui:refresh_auth(Bindings0),
    Items = leveilleur_ui:items(maps:get(slug, Bindings)),
    Stream = arizona_stream:reset(maps:get(monitors, Bindings), Items),
    Now = erlang:system_time(millisecond),
    Bindings#{
        monitors => Stream,
        counts => leveilleur_ui:counts(),
        updated_at => leveilleur_util:iso8601(Now)
    }.

mode_button(Label, Mode, Current) ->
    {button, [{type, <<"button">>}, {class, case Mode =:= Current of true -> <<"active">>; false -> <<>> end}, {az_click, arizona_js:push_event(<<"mode">>, #{<<"value">> => leveilleur_util:binary(Mode)})}], [Label]}.

health(Items) ->
    Statuses = [maps:get(status, Item) || Item <- Items],
    case lists:member(down, Statuses) of
        true -> down;
        false -> case lists:member(warn, Statuses) of
            true -> warn;
            false -> up
        end
    end.

health_label(down) -> <<"Outage">>;
health_label(warn) -> <<"Degraded">>;
health_label(up) -> <<"All Systems Operational">>.

display_class(grid) -> <<"monitor-grid">>;
display_class(list) -> <<"status-list">>;
display_class(uptime_bars) -> <<"uptime-list">>.
