-module(leveilleur_admin_maintenance).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([maintenance/1]).

maintenance(Bindings) ->
    Monitors = arizona_stream:to_list(?get(monitors)),
    ?html({'div', [{class, <<"admin-stack">>}], [
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Maintenance window editor">>]},
            {p, [{class, <<"muted">>}], [<<"Checks and history continue. Notifications are suppressed during matching windows.">>]},
            {form, [{id, <<"maintenance-form">>}, {class, <<"form-grid">>}, {az_submit, arizona_js:push_event(<<"save_maintenance">>)}], [
                {'div', [{class, <<"field wide">>}], [
                    {label, [{for, <<"maintenance-target">>}], [<<"Monitor or project">>]},
                    {select, [{id, <<"maintenance-target">>}, {name, <<"target">>}], [
                        ?each(fun(Monitor) ->
                            Target = <<"monitor:", (maps:get(id, Monitor))/binary>>,
                            {option, [{value, Target}, {selected, Target =:= form_text(target, Bindings, <<>>)}], [maps:get(name, Monitor)]}
                        end, Monitors),
                        ?each(fun(Project) ->
                            Target = <<"project:", (Project#project.slug)/binary>>,
                            {option, [{value, Target}, {selected, Target =:= form_text(target, Bindings, <<>>)}], [Project#project.name]}
                        end, ?get(projects))
                    ]}
                ]},
                {'div', [{class, <<"field wide">>}], [
                    {label, [], [<<"Weekdays">>]},
                    {'div', [{class, <<"inline-group">>}], [
                        weekday(1, <<"Mon">>, Bindings),
                        weekday(2, <<"Tue">>, Bindings),
                        weekday(3, <<"Wed">>, Bindings),
                        weekday(4, <<"Thu">>, Bindings),
                        weekday(5, <<"Fri">>, Bindings),
                        weekday(6, <<"Sat">>, Bindings),
                        weekday(7, <<"Sun">>, Bindings)
                    ]}
                ]},
                ?stateless(leveilleur_admin_components, field, #{id => <<"maintenance-start">>, name => <<"start_minute">>, label => <<"Start (local time)">>, placeholder => <<"22:00">>, type => <<"time">>, extra_class => <<>>, value => form_time(start_minute, Bindings, <<"22:00">>)}),
                ?stateless(leveilleur_admin_components, field, #{id => <<"maintenance-end">>, name => <<"end_minute">>, label => <<"End (local time)">>, placeholder => <<"06:00">>, type => <<"time">>, extra_class => <<>>, value => form_time(end_minute, Bindings, <<"06:00">>)}),
                ?stateless(leveilleur_admin_components, field, #{id => <<"maintenance-timezone">>, name => <<"timezone">>, label => <<"IANA timezone">>, placeholder => <<"Europe/Paris">>, type => <<"text">>, extra_class => <<"wide">>, value => form_text(timezone, Bindings, <<"UTC">>)}),
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save Window">>]},
                    {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {az_click, arizona_js:push_event(<<"reset_maintenance">>)}], [<<"Reset">>]}
                ]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Scheduled windows">>]},
            {'div', [{class, <<"admin-list">>}], [?each(fun(Window) ->
                {'div', [{class, <<"admin-row">>}], [
                    {'div', [{class, <<"admin-row-main">>}], [
                        {strong, [], [scope_label(Window)]},
                        {span, [{class, <<"type-badge">>}], [days_label(Window#maintenance_window.weekdays)]},
                        {span, [{class, <<"mono muted">>}], [time_label(Window)]}
                    ]},
                    {'div', [{class, <<"row-actions">>}], [
                        {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"edit_maintenance">>, #{<<"id">> => Window#maintenance_window.id})}], [<<"Edit">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button danger">>}, {az_click, arizona_js:push_event(<<"request_delete">>, #{<<"type">> => <<"maintenance">>, <<"id">> => Window#maintenance_window.id, <<"label">> => scope_label(Window)})}], [<<"Delete">>]}
                    ]}
                ]}
            end, ?get(maintenance_windows))]}
        ]}
    ]}).

weekday(Day, Label, Bindings) ->
    {label, [{class, <<"checkbox-field">>}], [
        {input, [{type, <<"checkbox">>}, {name, <<"weekday_", (integer_to_binary(Day))/binary>>}, {value, <<"true">>}, {checked, weekday_checked(Day, Bindings)}]},
        {span, [], [Label]}
    ]}.

weekday_checked(Day, Bindings) ->
    Form = ?get(form, #{}),
    case maps:is_key(weekdays, Form) of
        true -> lists:member(Day, maps:get(weekdays, Form));
        false -> true
    end.

scope_label(#maintenance_window{monitor_id = Id}) when is_binary(Id) -> Id;
scope_label(#maintenance_window{project_slug = Slug}) -> Slug.

days_label(Days) ->
    iolist_to_binary(lists:join(<<",">>, [day_name(Day) || Day <- Days])).

day_name(1) -> <<"Mon">>;
day_name(2) -> <<"Tue">>;
day_name(3) -> <<"Wed">>;
day_name(4) -> <<"Thu">>;
day_name(5) -> <<"Fri">>;
day_name(6) -> <<"Sat">>;
day_name(7) -> <<"Sun">>.

time_label(Window) ->
    [time_value(Window#maintenance_window.start_minute), <<" - ">>, time_value(Window#maintenance_window.end_minute), <<" ">>, Window#maintenance_window.timezone].

time_value(Minutes) ->
    [pad(Minutes div 60), <<":">>, pad(Minutes rem 60)].

pad(Value) when Value < 10 -> <<"0", (integer_to_binary(Value))/binary>>;
pad(Value) -> integer_to_binary(Value).

form_text(Key, Bindings, Default) ->
    leveilleur_ui_form:text(Key, ?get(form, #{}), Default).

form_time(Key, Bindings, Default) ->
    case leveilleur_ui_form:value(Key, ?get(form, #{}), Default) of
        Value when is_integer(Value) -> time_value(Value);
        Value -> Value
    end.
