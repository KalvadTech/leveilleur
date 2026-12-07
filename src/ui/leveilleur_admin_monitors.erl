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
                {a, [{href, <<"/monitors/", (maps:get(id, Monitor))/binary>>}, {class, <<"link-button">>}], [<<"Status">>]},
                {button, [{type, <<"button">>}, {class, <<"link-button">>}, {'data-action', <<"toggle-monitor">>}, {'data-id', maps:get(id, Monitor)}, {'data-enabled', leveilleur_util:binary(maps:get(enabled, Monitor))}], [pause_label(maps:get(enabled, Monitor))]},
                {a, [{class, <<"link-button">>}, {href, <<"/admin/monitors/", (maps:get(id, Monitor))/binary, "/edit">>}], [<<"Edit">>]},
                {button, [{type, <<"button">>}, {class, <<"link-button danger">>}, {'data-action', <<"delete-monitor">>}, {'data-id', maps:get(id, Monitor)}], [<<"Delete">>]}
            ]}
        ]}
    end, ?get(monitors)),
    ?html({'div', [{class, <<"admin-stack">>}], [
        {section, [{class, <<"panel">>}], [
            {'div', [{class, <<"panel-heading">>}], [
                {h2, [], [<<"Monitors">>]},
                {a, [{class, <<"button primary">>}, {href, <<"/admin/monitors/new">>}], [<<"New monitor">>]}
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
