-module(leveilleur_monitor_form_view).
-include_lib("arizona/include/arizona_stateful.hrl").

-export([mount/1, render/1]).

mount(Bindings) ->
    Session = leveilleur_ui:session(maps:get(cookies, Bindings, [])),
    State = maps:merge(Session, #{
        id => maps:get(id, Bindings),
        monitor_id => maps:get(<<"id">>, Bindings, undefined),
        projects => leveilleur_service:list_projects(),
        channels => leveilleur_service:list_alert_channels()
    }),
    {State, #{}}.

render(Bindings) ->
    Editing = ?get(monitor_id) =/= undefined,
    ?html({'div', [
        {id, ?get(id)},
        {class, <<"app-shell">>},
        {'data-page', <<"monitor-form">>},
        {'data-csrf', ?get(csrf)},
        {'data-monitor-id', case ?get(monitor_id) of undefined -> <<>>; MonitorId -> MonitorId end},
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
                {'div', [], [
                    {p, [{class, <<"eyebrow">>}], [<<"MONITOR SETUP">>]},
                    {h1, [], [case Editing of true -> <<"Edit Monitor">>; false -> <<"New Monitor">> end]}
                ]},
                {a, [{class, <<"button secondary">>}, {href, back_path(?get(monitor_id))}], [<<"Back">>]}
            ]},
            ?stateless(leveilleur_monitor_form, render, #{projects => ?get(projects), channels => ?get(channels)})
        ]},
        {'div', [{id, <<"toast">>}, {class, <<"toast hidden">>}, {'aria-live', <<"polite">>}], []}
    ]}).

back_path(undefined) -> <<"/admin/monitors">>;
back_path(Id) -> <<"/monitors/", Id/binary>>.
