-module(leveilleur_monitor_form_view).
-include_lib("arizona/include/arizona_stateful.hrl").

-export([mount/1, render/1, handle_event/3, handle_info/2]).

mount(Bindings) ->
    _ = case ?connected of
        true ->
            _ = ?subscribe(leveilleur_checks),
            _ = ?subscribe(leveilleur_auth),
            ?subscribe(leveilleur_config);
        false -> ok
    end,
    MonitorId = maps:get(<<"id">>, Bindings, undefined),
    Session = leveilleur_ui:session(maps:get(cookies, Bindings, [])),
    Base = maps:merge(Session, #{
        id => maps:get(id, Bindings),
        monitor_id => MonitorId,
        projects => leveilleur_service:list_projects(),
        channels => leveilleur_service:list_alert_channels(),
        counts => leveilleur_ui:counts()
    }),
    {maps:merge(Base, leveilleur_monitor_form_events:initial(MonitorId)), #{}}.

render(Bindings) ->
    Editing = ?get(monitor_id) =/= undefined,
    ?html({'div', [
        {id, ?get(id)},
        {class, <<"app-shell">>},
        {'data-page', <<"monitor-form">>}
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
                {'div', [], [
                    {p, [{class, <<"eyebrow">>}], [<<"MONITOR SETUP">>]},
                    {h1, [], [case Editing of true -> <<"Edit Monitor">>; false -> <<"New Monitor">> end]}
                ]},
                {a, [{class, <<"button secondary">>}, {href, back_path(?get(monitor_id))}, {az_navigate, true}], [<<"Back">>]}
            ]},
            ?stateless(leveilleur_monitor_form, render, #{
                projects => ?get(projects),
                channels => ?get(channels),
                monitor_type => ?get(monitor_type),
                form => ?get(form),
                rules => ?get(rules),
                probe_result => ?get(probe_result)
            })
        ]},
        ?stateless(leveilleur_ui, toast, #{toast => ?get(toast)})
    ]}).

handle_event(Event, Payload, Bindings) ->
    leveilleur_monitor_form_events:handle(Event, Payload, Bindings).

handle_info({check_result, _Monitor, _Result}, Bindings) ->
    State = leveilleur_ui:refresh_auth(Bindings),
    {State#{counts => leveilleur_ui:counts()}, #{}, []};
handle_info(config_changed, Bindings) ->
    State0 = leveilleur_ui:refresh_auth(Bindings),
    State = State0#{
        projects => leveilleur_service:list_projects(),
        channels => leveilleur_service:list_alert_channels(),
        counts => leveilleur_ui:counts()
    },
    {State, #{}, []};
handle_info({clear_toast, Ref}, Bindings) ->
    {leveilleur_monitor_form_events:clear_toast(Ref, Bindings), #{}, []};
handle_info({session_revoked, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info({role_changed, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info(_Info, Bindings) ->
    {Bindings, #{}, []}.

back_path(undefined) -> <<"/admin/monitors">>;
back_path(Id) -> <<"/monitors/", Id/binary>>.
