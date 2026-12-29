-module(leveilleur_wallboard_view).
-include_lib("arizona/include/arizona_stateful.hrl").

-include("leveilleur.hrl").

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
        items => Items,
        monitors => leveilleur_ui:stream(Items),
        counts => leveilleur_ui:counts(Items),
        projects => leveilleur_service:list_projects(),
        filter => all,
        project_filter => <<"all">>,
        search => <<>>,
        empty => Items =:= [],
        filtered_empty => false
    }),
    {State, #{}}.

render(Bindings) ->
    ?html({'div', [
        {id, ?get(id)},
        {class, <<"app-shell">>},
        {'data-page', <<"wallboard">>},
        {tabindex, -1},
        {autofocus, true},
        {az_keydown, arizona_js:on_key(<<"/">>, arizona_js:focus(<<"#monitor-search">>))}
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
                        {button, [{type, <<"button">>}, {class, filter_class(all, ?get(filter))}, {az_click, arizona_js:push_event(<<"filter">>, #{<<"value">> => <<"all">>})}], [<<"All">>]},
                        {button, [{type, <<"button">>}, {class, filter_class(issues, ?get(filter))}, {az_click, arizona_js:push_event(<<"filter">>, #{<<"value">> => <<"issues">>})}], [<<"Issues Only">>]}
                    ]},
                    {select, [{class, <<"select">>}, {name, <<"project">>}, {'aria-label', <<"Filter by project">>}, {az_change, arizona_js:push_event(<<"project_filter">>)}], [
                        {option, [{value, <<"all">>}, {selected, ?get(project_filter) =:= <<"all">>}], [<<"All Projects">>]},
                        ?each(fun(Project) ->
                            {option, [{value, Project#project.slug}, {selected, Project#project.slug =:= ?get(project_filter)}], [Project#project.name]}
                        end, ?get(projects))
                    ]}
                ]},
                {'div', [{class, <<"search-box">>}], [
                    {input, [{id, <<"monitor-search">>}, {name, <<"search">>}, {type, <<"search">>}, {placeholder, <<"Search monitors or hosts...">>}, {value, ?local(search, ?get(search))}, {'aria-label', <<"Search monitors">>}, {'az-debounce', <<"200">>}, {az_input, arizona_js:push_event(<<"search">>)}]},
                    {kbd, [], [<<"/">>]}
                ]}
            ]},
            case ?get(empty) of
                true -> {'div', [{class, <<"empty-state">>}], [
                    {h2, [], [<<"No monitors yet">>]},
                    case ?get(admin) of
                        true -> {a, [{class, <<"button primary">>}, {href, <<"/admin/monitors/new">>}, {az_navigate, true}], [<<"Create your first monitor">>]};
                        false -> {p, [{class, <<"muted">>}], [<<"Ask an administrator to add one.">>]}
                    end
                ]};
                false -> <<>>
            end,
            {'div', [{class, <<"monitor-grid">>}], [
                ?each(fun(Item, Key) -> {'div', [{class, <<"stream-item">>}, {az_key, Key}], [?stateless(leveilleur_ui, monitor_card, Item)]} end, ?get(monitors))
            ]},
            {p, [{class, empty_filter_class(?get(filtered_empty))}], [<<"No monitors match the current filter.">>]}
        ]}
    ]}).

handle_event(<<"filter">>, #{<<"value">> := Value}, Bindings) ->
    Filter = case Value of <<"issues">> -> issues; _ -> all end,
    {apply_filters(Bindings#{filter => Filter}), #{}, []};
handle_event(<<"project_filter">>, #{<<"value">> := Value}, Bindings) ->
    {apply_filters(Bindings#{project_filter => Value}), #{}, []};
handle_event(<<"search">>, #{<<"value">> := Value}, Bindings) ->
    {apply_filters(Bindings#{search => Value}), #{}, []};
handle_event(_Event, _Payload, Bindings) -> {Bindings, #{}, []}.

handle_info({check_result, _Monitor, _Result}, Bindings) -> {refresh(Bindings), #{}, []};
handle_info(config_changed, Bindings) -> {refresh(Bindings), #{}, []};
handle_info({session_revoked, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info({role_changed, _} = Info, Bindings) -> leveilleur_ui:auth_info(Info, Bindings);
handle_info(_Info, Bindings) -> {Bindings, #{}, []}.

unmount(_Bindings) -> ok.

refresh(Bindings0) ->
    Bindings = leveilleur_ui:refresh_auth(Bindings0),
    Items = leveilleur_ui:items(),
    State = Bindings#{
        items => Items,
        counts => leveilleur_ui:counts(Items),
        projects => leveilleur_service:list_projects(),
        empty => Items =:= []
    },
    apply_filters(State).

apply_filters(Bindings) ->
    Items = visible_items(Bindings),
    Stream = arizona_stream:reset(maps:get(monitors, Bindings), Items),
    Bindings#{
        monitors => Stream,
        filtered_empty => Items =:= [] andalso maps:get(items, Bindings) =/= []
    }.

visible_items(Bindings) ->
    Filter = maps:get(filter, Bindings),
    Project = maps:get(project_filter, Bindings),
    Search = string:lowercase(string:trim(maps:get(search, Bindings))),
    lists:filter(fun(Item) ->
        Status = maps:get(status, Item),
        Issue = lists:member(Status, [down, warn]),
        MatchesFilter = Filter =:= all orelse Issue,
        MatchesProject = Project =:= <<"all">> orelse maps:get(project, Item) =:= Project,
        Text = string:lowercase(iolist_to_binary([maps:get(name, Item), <<" ">>, maps:get(host, Item)])),
        MatchesSearch = Search =:= <<>> orelse binary:match(Text, Search) =/= nomatch,
        MatchesFilter andalso MatchesProject andalso MatchesSearch
    end, maps:get(items, Bindings)).

filter_class(Filter, Filter) -> <<"active">>;
filter_class(_, _) -> <<>>.

empty_filter_class(true) -> <<"empty-filter">>;
empty_filter_class(false) -> <<"empty-filter hidden">>.
