-module(leveilleur_admin_view).
-include_lib("arizona/include/arizona_stateful.hrl").

-export([mount/1, render/1, handle_event/3, handle_info/2, unmount/1]).

mount(Bindings) ->
    _ = case ?connected of
        true ->
            _ = ?subscribe(leveilleur_checks),
            _ = ?subscribe(leveilleur_auth),
            ?subscribe(leveilleur_config);
        false -> ok
    end,
    Session = leveilleur_ui:session(maps:get(cookies, Bindings, [])),
    Items = leveilleur_ui:items(),
    State = maps:merge(Session, #{
        id => maps:get(id, Bindings),
        tab => maps:get(tab, Bindings, monitors),
        monitors => leveilleur_ui:stream(Items),
        counts => leveilleur_ui:counts(Items),
        projects => leveilleur_service:list_projects(),
        channels => leveilleur_service:list_alert_channels(),
        settings => leveilleur_dto:settings(leveilleur_service:settings()),
        users => leveilleur_service:list_users(),
        api_keys => leveilleur_service:list_api_keys(),
        editing_project => undefined,
        project_form => #{},
        editing_channel => undefined,
        channel_form => #{medium => <<"ntfy">>},
        preview => undefined,
        preview_form => #{kind => <<"alert">>},
        maintenance_windows => leveilleur_service:list_maintenance_windows(),
        editing_maintenance => undefined,
        maintenance_form => #{timezone => <<"UTC">>},
        announcements => leveilleur_service:list_announcements(),
        editing_announcement => undefined,
        announcement_form => #{starts_at => erlang:system_time(millisecond)},
        confirm_delete => undefined,
        new_api_key => undefined,
        toast => undefined,
        toast_ref => undefined
    }),
    {State, #{}}.

render(Bindings) ->
    ?html({'div', [
        {id, ?get(id)},
        {class, <<"app-shell">>},
        {'data-page', <<"admin">>}
    ], [
        ?stateless(leveilleur_ui, topbar, #{
            counts => ?get(counts),
            admin => ?get(admin),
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
                tab_link(<<"Maintenance">>, maintenance, ?get(tab)),
                tab_link(<<"Announcements">>, announcements, ?get(tab)),
                tab_link(<<"Settings">>, settings, ?get(tab))
            ]},
            {'div', [{id, <<"admin-content">>}], [
                case ?get(tab) of
                    monitors -> ?stateless(leveilleur_admin_ui, monitors, #{monitors => ?get(monitors)});
                    projects -> ?stateless(leveilleur_admin_ui, projects, #{
                        projects => ?get(projects),
                        form => ?get(project_form),
                        editing => ?get(editing_project)
                    });
                    channels -> ?stateless(leveilleur_admin_ui, channels, #{
                        channels => ?get(channels),
                        monitors => ?get(monitors),
                        preview => ?get(preview),
                        preview_form => ?get(preview_form),
                        form => ?get(channel_form),
                        editing => ?get(editing_channel)
                    });
                    maintenance -> ?stateless(leveilleur_admin_ui, maintenance, #{
                        maintenance_windows => ?get(maintenance_windows),
                        monitors => ?get(monitors),
                        projects => ?get(projects),
                        form => ?get(maintenance_form),
                        editing => ?get(editing_maintenance)
                    });
                    announcements -> ?stateless(leveilleur_admin_ui, announcements, #{
                        announcements => ?get(announcements),
                        projects => ?get(projects),
                        form => ?get(announcement_form),
                        editing => ?get(editing_announcement)
                    });
                    settings -> ?stateless(leveilleur_admin_ui, settings, #{
                        settings => ?get(settings),
                        users => ?get(users),
                        api_keys => ?get(api_keys),
                        new_api_key => ?get(new_api_key)
                    })
                end
            ]}
        ]},
        ?stateless(leveilleur_admin_components, confirm_delete, #{confirm_delete => ?get(confirm_delete)}),
        ?stateless(leveilleur_ui, toast, #{toast => ?get(toast)})
    ]}).

handle_event(Event, Payload, Bindings) ->
    leveilleur_admin_events:handle(Event, Payload, Bindings).

handle_info({check_result, _Monitor, _Result}, Bindings) -> {leveilleur_admin_events:refresh(Bindings), #{}, []};
handle_info(config_changed, Bindings) -> {leveilleur_admin_events:refresh(Bindings), #{}, []};
handle_info({clear_toast, Ref}, Bindings) -> {leveilleur_admin_events:clear_toast(Ref, Bindings), #{}, []};
handle_info({session_revoked, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info({role_changed, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info(_Info, Bindings) -> {Bindings, #{}, []}.

unmount(_Bindings) -> ok.

tab_link(Label, Tab, Current) ->
    {a, [{href, tab_path(Tab)}, {class, case Tab =:= Current of true -> <<"active">>; false -> <<>> end}], [Label]}.

tab_path(monitors) -> <<"/admin/monitors">>;
tab_path(projects) -> <<"/admin/projects">>;
tab_path(channels) -> <<"/admin/alert-channels">>;
tab_path(maintenance) -> <<"/admin/maintenance">>;
tab_path(announcements) -> <<"/admin/announcements">>;
tab_path(settings) -> <<"/admin/settings">>.
