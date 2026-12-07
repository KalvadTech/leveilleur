-module(leveilleur_wallboard_view).
-include_lib("arizona/include/arizona_stateful.hrl").

-include("leveilleur.hrl").

-export([mount/1, render/1, handle_event/3, handle_info/2, unmount/1]).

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
        monitors => leveilleur_ui:stream(Items),
        counts => counts(Items),
        projects => leveilleur_service:list_projects(),
        empty => Items =:= []
    }),
    {State, #{}}.

render(Bindings) ->
    ?html({'div', [
        {id, ?get(id)},
        {class, <<"app-shell">>},
        {'data-page', <<"wallboard">>},
        {'data-csrf', ?get(csrf)},
        {'data-authenticated', leveilleur_util:binary(?get(authenticated))}
    ], [
        ?stateless(leveilleur_ui, topbar, #{
            counts => ?get(counts),
            admin => ?get(admin),
            authenticated => ?get(authenticated),
            csrf => ?get(csrf),
            user_name => ?get(user_name),
            avatar => ?get(avatar)
        }),
        {main, [{class, <<"main-container">>}], [
            {section, [{class, <<"filter-bar">>}], [
                {'div', [{class, <<"filter-group">>}], [
                    {'div', [{class, <<"segmented">>}], [
                        {button, [{type, <<"button">>}, {class, <<"active">>}, {'data-filter', <<"all">>}], [<<"All">>]},
                        {button, [{type, <<"button">>}, {'data-filter', <<"issues">>}], [<<"Issues Only">>]}
                    ]},
                    {select, [{class, <<"select">>}, {'data-project-filter', <<"true">>}, {'aria-label', <<"Filter by project">>}], [
                        {option, [{value, <<"all">>}], [<<"All Projects">>]},
                        ?each(fun project_option/1, ?get(projects))
                    ]}
                ]},
                {'div', [{class, <<"search-box">>}], [
                    {input, [{type, <<"search">>}, {placeholder, <<"Search monitors or hosts...">>}, {'data-search-input', <<"true">>}, {'aria-label', <<"Search monitors">>}]},
                    {kbd, [], [<<"/">>]}
                ]}
            ]},
            case ?get(empty) of
                true -> {'div', [{class, <<"empty-state">>}], [
                    {h2, [], [<<"No monitors yet">>]},
                    case ?get(admin) of
                        true -> {a, [{class, <<"button primary">>}, {href, <<"/admin/monitors/new">>}], [<<"Create your first monitor">>]};
                        false -> {p, [{class, <<"muted">>}], [<<"Ask an administrator to add one.">>]}
                    end
                ]};
                false -> <<>>
            end,
            {'div', [{class, <<"monitor-grid">>}, {'data-monitor-grid', <<"true">>}], [
                ?each(fun(Item, Key) -> {'div', [{class, <<"stream-item">>}, {az_key, Key}], [?stateless(leveilleur_ui, monitor_card, Item)]} end, ?get(monitors))
            ]},
            {p, [{class, <<"empty-filter hidden">>}, {'data-empty-filter', <<"true">>}], [<<"No monitors match the current filter.">>]}
        ]}
    ]}).

handle_event(_Event, _Payload, Bindings) -> {Bindings, #{}, []}.

handle_info({check_result, _Monitor, _Result}, Bindings) -> {refresh(Bindings), #{}, []};
handle_info(config_changed, Bindings) -> {refresh(Bindings), #{}, []};
handle_info(_Info, Bindings) -> {Bindings, #{}, []}.

unmount(_Bindings) -> ok.

refresh(Bindings) ->
    Items = leveilleur_ui:items(),
    Stream = arizona_stream:reset(maps:get(monitors, Bindings), Items),
    Bindings#{
        monitors => Stream,
        counts => counts(Items),
        projects => leveilleur_service:list_projects(),
        empty => Items =:= []
    }.

counts(Items) ->
    lists:foldl(fun(#{status := Status}, Acc) ->
        maps:update_with(Status, fun(N) -> N + 1 end, 1, Acc)
    end, #{down => 0, warn => 0, up => 0}, Items).

project_option(Project) ->
    {option, [{value, Project#project.slug}], [Project#project.name]}.
