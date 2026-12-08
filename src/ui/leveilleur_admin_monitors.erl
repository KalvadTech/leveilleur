-module(leveilleur_admin_monitors).
-include_lib("arizona/include/arizona_stateless.hrl").

-export([monitors/1]).

monitors(Bindings) ->
    Rows = ?each(fun(Monitor, Key) ->
        {'div', [{class, <<"admin-row">>}, {az_key, Key}], [
            {'div', [{class, <<"admin-row-main">>}], [
                {span, [{class, <<"status-dot ", (leveilleur_util:binary(maps:get(status, Monitor)))/binary>>}], []},
                {strong, [], [maps:get(name, Monitor)]},
                {span, [{class, <<"type-badge">>}], [leveilleur_util:binary(maps:get(type, Monitor))]},
                {span, [{class, <<"mono muted">>}], [maps:get(host, Monitor)]}
            ]},
            {'div', [{class, <<"row-actions">>}], [
                {a, [{href, <<"/monitors/", (maps:get(id, Monitor))/binary>>}, {class, <<"link-button">>}, {az_navigate, true}], [<<"Status">>]},
                {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"toggle_monitor">>, #{<<"id">> => maps:get(id, Monitor)})}], [pause_label(maps:get(enabled, Monitor))]},
                {a, [{class, <<"link-button">>}, {href, <<"/admin/monitors/", (maps:get(id, Monitor))/binary, "/edit">>}, {az_navigate, true}], [<<"Edit">>]},
                {button, [{type, <<"button">>}, {class, <<"link-button danger">>}, {az_click, arizona_js:push_event(<<"request_delete">>, #{<<"type">> => <<"monitor">>, <<"id">> => maps:get(id, Monitor), <<"label">> => maps:get(name, Monitor)})}], [<<"Delete">>]}
            ]}
        ]}
    end, ?get(monitors)),
    ?html({'div', [{class, <<"admin-stack">>}], [
        {section, [{class, <<"panel">>}], [
            {'div', [{class, <<"panel-heading">>}], [
                {h2, [], [<<"Monitors">>]},
                {a, [{class, <<"button primary">>}, {href, <<"/admin/monitors/new">>}, {az_navigate, true}], [<<"New monitor">>]}
            ]},
            {'div', [{class, <<"admin-list">>}], [Rows]}
        ]}
    ]}).

pause_label(Enabled) ->
    case Enabled of
        true -> <<"Pause">>;
        false -> <<"Unpause">>;
        _ -> <<"Pause">>
    end.
