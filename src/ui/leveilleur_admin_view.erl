-module(leveilleur_admin_view).
-include_lib("arizona/include/arizona_stateful.hrl").

-export([mount/1, render/1, handle_info/2, unmount/1]).

mount(Bindings) ->
    _ = case ?connected of
        true ->
            _ = ?subscribe(leveilleur_checks),
            ?subscribe(leveilleur_config);
        false -> ok
    end,
    Session = leveilleur_ui:session(maps:get(cookies, Bindings, [])),
    Items = leveilleur_ui:items(),
    State = maps:merge(Session, #{
        id => maps:get(id, Bindings),
        tab => maps:get(tab, Bindings, monitors),
        monitors => leveilleur_ui:stream(Items),
        projects => leveilleur_service:list_projects(),
        channels => leveilleur_service:list_alert_channels(),
        settings => leveilleur_dto:settings(leveilleur_service:settings()),
        users => leveilleur_service:list_users(),
        api_keys => leveilleur_service:list_api_keys()
    }),
    {State, #{}}.

render(Bindings) ->
    ?html({'div', [
        {id, ?get(id)},
        {class, <<"app-shell">>},
        {'data-page', <<"admin">>},
        {'data-csrf', ?get(csrf)},
        {'data-authenticated', <<"true">>}
    ], [
        ?stateless(leveilleur_ui, topbar, #{
            counts => #{},
            show_health => false,
            admin => true,
            authenticated => true,
            csrf => ?get(csrf),
            user_name => ?get(user_name),
            avatar => ?get(avatar)
        }),
        {main, [{class, <<"main-container">>}], [
            {'div', [{class, <<"admin-heading">>}], [
                {'div', [], [{p, [{class, <<"eyebrow">>}], [<<"CONTROL PLANE">>]}, {h1, [], [<<"Administration">>]}]},
                {span, [{class, <<"muted">>}], [<<"All changes apply immediately.">>]}
            ]},
            {nav, [{class, <<"admin-tabs">>}], [
                tab_link(<<"Monitors">>, monitors, ?get(tab)),
                tab_link(<<"Projects">>, projects, ?get(tab)),
                tab_link(<<"Alert Channels">>, channels, ?get(tab)),
                tab_link(<<"Settings">>, settings, ?get(tab))
            ]},
            {'div', [{id, <<"admin-content">>}], [
                case ?get(tab) of
                    monitors -> ?stateless(leveilleur_admin_ui, monitors, #{monitors => ?get(monitors)});
                    projects -> ?stateless(leveilleur_admin_ui, projects, #{projects => ?get(projects)});
                    channels -> ?stateless(leveilleur_admin_ui, channels, #{channels => ?get(channels)});
                    settings -> ?stateless(leveilleur_admin_ui, settings, #{
                        settings => ?get(settings), users => ?get(users), api_keys => ?get(api_keys)
                    })
                end
            ]}
        ]},
        {'div', [{id, <<"toast">>}, {class, <<"toast hidden">>}, {'aria-live', <<"polite">>}], []}
    ]}).

handle_info({check_result, _Monitor, _Result}, Bindings) -> {refresh_monitors(Bindings), #{}, []};
handle_info(config_changed, Bindings) -> {refresh(Bindings), #{}, []};
handle_info(_Info, Bindings) -> {Bindings, #{}, []}.

unmount(_Bindings) -> ok.

refresh(Bindings) ->
    (refresh_monitors(Bindings))#{
        projects => leveilleur_service:list_projects(),
        channels => leveilleur_service:list_alert_channels(),
        settings => leveilleur_dto:settings(leveilleur_service:settings()),
        users => leveilleur_service:list_users(),
        api_keys => leveilleur_service:list_api_keys()
    }.

refresh_monitors(Bindings) ->
    Items = leveilleur_ui:items(),
    Bindings#{monitors => arizona_stream:reset(maps:get(monitors, Bindings), Items)}.

tab_link(Label, Tab, Current) ->
    {a, [{href, tab_path(Tab)}, {class, case Tab =:= Current of true -> <<"active">>; false -> <<>> end}], [Label]}.

tab_path(monitors) -> <<"/admin/monitors">>;
tab_path(projects) -> <<"/admin/projects">>;
tab_path(channels) -> <<"/admin/alert-channels">>;
tab_path(settings) -> <<"/admin/settings">>.
