-module(leveilleur_ui_components).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([
    topbar/1,
    monitor_card/1,
    status_row/1,
    uptime_card/1,
    ticks/1,
    tick/1,
    toast/1
]).

topbar(Bindings) ->
    Counts = health_counts(?get(counts, #{})),
    ?html({header, [{class, <<"topbar">>}], [
        {'div', [{class, <<"topbar-inner">>}], [
            {'div', [{class, <<"topbar-left">>}], [
                {a, [{href, <<"/">>}, {class, <<"brand">>}, {az_navigate, true}], [
                    {span, [{class, <<"brand-dot up">>}], []},
                    {span, [], [<<"Le Veilleur">>]}
                ]},
                {'div', [{class, <<"health-pill">>}], [
                    {span, [{class, <<"down-text">>}], [integer_to_binary(maps:get(down, Counts, 0)), <<" Down">>]},
                    {span, [{class, <<"muted">>}], [<<"/">>]},
                    {span, [{class, <<"warn-text">>}], [integer_to_binary(maps:get(warn, Counts, 0)), <<" Warn">>]},
                    {span, [{class, <<"muted">>}], [<<"/">>]},
                    {span, [{class, <<"up-text">>}], [integer_to_binary(maps:get(up, Counts, 0)), <<" Up">>]}
                ]}
            ]},
            {nav, [{class, <<"topnav">>}], [
                {a, [{href, <<"/">>}, {az_navigate, true}], [<<"Wallboard">>]},
                case ?get(admin, false) of
                    true -> {a, [{href, <<"/admin/monitors">>}, {class, ?get(nav_class, <<>>)}, {az_navigate, true}], [<<"Admin">>]};
                    false -> <<>>
                end
            ]},
            {'div', [{class, <<"topbar-actions">>}], [
                case ?get(authenticated, false) of
                    true ->
                        {'div', [{class, <<"user-menu">>}], [
                            {span, [{class, <<"avatar">>}, {title, ?get(user_name)}], [?get(avatar)]},
                            {form, [{method, <<"post">>}, {action, <<"/logout">>}, {class, <<"logout-form">>}], [
                                {input, [{type, <<"hidden">>}, {name, <<"csrf">>}, {value, ?get(csrf)}]},
                                {button, [{type, <<"submit">>}, {class, <<"link-button">>}], [<<"Sign out">>]}
                            ]}
                        ]};
                    false -> <<>>
                end
            ]}
        ]}
    ]}).

monitor_card(Bindings) ->
    Status = ?get(status),
    ?html({a, [
        {id, <<"monitor-", (?get(id))/binary>>},
        {class, <<"monitor-card ", (leveilleur_util:binary(Status))/binary>>},
        {'data-monitor-id', ?get(id)},
        {'data-status', leveilleur_util:binary(Status)},
        {'data-project', ?get(project)},
        {'data-search', string:lowercase(iolist_to_binary([?get(name), <<" ">>, ?get(host)]))},
        {href, <<"/monitors/", (?get(id))/binary>>}, {az_navigate, true}
    ], [
        {'div', [{class, <<"card-line card-title">>}], [
            {span, [{class, <<"truncate">>}], [?get(name)]},
            {span, [{class, <<"type-badge">>}], [type_label(?get(type))]}
        ]},
        {'div', [{class, <<"card-line card-subtitle">>}], [
            {span, [], [?get(project)]},
            {span, [{class, <<"muted">>}], [<<"/">>]},
            {span, [{class, <<"mono truncate">>}], [?get(host)]}
        ]},
        {'div', [{class, <<"card-line card-metric">>}], [
            {span, [{class, <<"mono metric ", (leveilleur_util:binary(Status))/binary, "-text">>}], [?get(metric)]},
            {span, [{class, <<"status-dot ", (leveilleur_util:binary(Status))/binary>>}], []}
        ]}
    ]}).

status_row(Bindings) ->
    Status = ?get(status),
    ?html({a, [
        {class, <<"status-row">>},
        {'data-monitor-id', ?get(id)},
        {href, <<"/monitors/", (?get(id))/binary>>}, {az_navigate, true}
    ], [
        {'div', [{class, <<"status-row-name">>}], [
            {span, [{class, <<"status-dot ", (leveilleur_util:binary(Status))/binary>>}], []},
            {strong, [], [?get(name)]},
            {span, [{class, <<"type-badge">>}], [type_label(?get(type))]},
            {span, [{class, <<"mono muted hide-mobile">>}], [?get(host)]}
        ]},
        {'div', [{class, <<"status-row-metric">>}], [
            {span, [{class, <<"mono metric ", (leveilleur_util:binary(Status))/binary, "-text">>}], [?get(metric)]},
            {span, [{class, <<"status-label ", (leveilleur_util:binary(Status))/binary>>}], [status_label(Status)]}
        ]}
    ]}).

uptime_card(Bindings) ->
    ?html({'div', [{class, <<"uptime-card">>}], [
        {'div', [{class, <<"uptime-heading">>}], [
            {'div', [], [
                {strong, [], [?get(name)]},
                {span, [{class, <<"type-badge">>}], [type_label(?get(type))]}
            ]},
            {'div', [{class, <<"mono muted">>}], [
                case ?get(uptime) of
                    null -> <<"No data">>;
                    Value -> [leveilleur_util:binary(Value), <<"% (24h)">>]
                end,
                <<"  ">>,
                {span, [{class, <<"metric ", (leveilleur_util:binary(?get(status)))/binary, "-text">>}], [?get(metric)]}
            ]}
        ]},
        ?stateless(leveilleur_ui, ticks, #{ticks => ?get(history)}),
        {a, [{class, <<"link-button">>}, {href, <<"/monitors/", (?get(id))/binary>>}, {az_navigate, true}], [<<"Details">>]}
    ]}).

ticks(Bindings) ->
    ?html({'div', [{class, <<"ticks">>}], [?each(fun tick/1, ?get(ticks))]}).

tick(#{status := Status, title := Title}) ->
    {span, [{class, <<"tick ", (leveilleur_util:binary(Status))/binary>>}, {title, Title}], []}.

status_label(down) -> <<"DOWN">>;
status_label(warn) -> <<"WARN">>;
status_label(up) -> <<"UP">>;
status_label(paused) -> <<"PAUSED">>;
status_label(pending) -> <<"PENDING">>.

health_counts(Counts) when map_size(Counts) > 0 -> Counts;
health_counts(_) -> leveilleur_ui_data:counts().

type_label(http) -> <<"HTTP">>;
type_label(tls_cert) -> <<"TLS">>;
type_label(tcp) -> <<"TCP">>;
type_label(dns) -> <<"DNS">>;
type_label(leveilleur_node) -> <<"NODE">>.

toast(Bindings) ->
    ?html(case ?get(toast, undefined) of
        {error, Message} ->
            {'div', [{id, <<"toast">>}, {class, <<"toast form-error">>}, {'aria-live', <<"polite">>}], [
                {span, [], [Message]},
                {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"dismiss_toast">>)}], [<<"Close">>]}
            ]};
        {success, Message} ->
            {'div', [{id, <<"toast">>}, {class, <<"toast">>}, {'aria-live', <<"polite">>}], [
                {span, [], [Message]},
                {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"dismiss_toast">>)}], [<<"Close">>]}
            ]};
        undefined ->
            {'div', [{id, <<"toast">>}, {class, <<"toast hidden">>}, {'aria-live', <<"polite">>}], []}
    end).
