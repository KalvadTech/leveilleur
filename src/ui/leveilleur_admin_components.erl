-module(leveilleur_admin_components).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([
    field/1,
    field/6,
    select_field/1,
    select_field/3,
    option/1,
    textarea_field/1,
    textarea_field/3,
    checkbox_field/1,
    checkbox_field/3,
    confirm_delete/1
]).

field(Id, Name, Label, Placeholder, Type, ExtraClass) ->
    field(#{id => Id, name => Name, label => Label, placeholder => Placeholder, type => Type, extra_class => ExtraClass}).

field(Bindings) ->
    Name = ?get(name, ?get(id)),
    Value = ?get(value, <<>>),
    Disabled = ?get(disabled, false),
    ?html({'div', [{class, <<"field ", (?get(extra_class))/binary>>}], [
        {label, [{for, ?get(id)}], [?get(label)]},
        {input, [{id, ?get(id)}, {name, Name}, {type, ?get(type)}, {placeholder, ?get(placeholder)}, {value, Value}, {disabled, Disabled}]}
    ]}).

select_field(Id, Label, Values) ->
    select_field(#{id => Id, label => Label, values => Values}).

select_field(Bindings) ->
    Name = ?get(name, ?get(id)),
    Selected = ?get(value, <<>>),
    Change = ?get(change, undefined),
    ?html({'div', [{class, <<"field">>}], [
        {label, [{for, ?get(id)}], [?get(label)]},
        case Change of
            undefined -> {select, [{id, ?get(id)}, {name, Name}], [?each(fun(Value) -> option(Value, Selected) end, ?get(values))]};
            _ -> {select, [{id, ?get(id)}, {name, Name}, {az_change, Change}], [?each(fun(Value) -> option(Value, Selected) end, ?get(values))]}
        end
    ]}).

option(Value) -> option(Value, <<>>).

option(Value, Selected) ->
    {option, [{value, Value}, {selected, Value =:= Selected}], [Value]}.

textarea_field(Id, Label, Placeholder) ->
    textarea_field(#{id => Id, label => Label, placeholder => Placeholder}).

textarea_field(Bindings) ->
    Name = ?get(name, ?get(id)),
    Value = ?get(value, <<>>),
    ?html({'div', [{class, <<"field wide">>}], [
        {label, [{for, ?get(id)}], [?get(label)]},
        {textarea, [{id, ?get(id)}, {name, Name}, {placeholder, ?get(placeholder)}, {rows, 3}], [Value]}
    ]}).

checkbox_field(Id, Label, Checked) ->
    checkbox_field(#{id => Id, label => Label, checked => Checked}).

checkbox_field(Bindings) ->
    Name = ?get(name, ?get(id)),
    ?html({label, [{class, <<"checkbox-field">>}], [
        {input, [{id, ?get(id)}, {name, Name}, {type, <<"checkbox">>}, {value, <<"true">>}, {checked, ?get(checked)}]},
        {span, [], [?get(label)]}
    ]}).

confirm_delete(Bindings) ->
    ?html({dialog, [{id, <<"confirm-delete">>}, {class, <<"confirm-dialog">>}], [
        case ?get(confirm_delete, undefined) of
            {Type, Id, Label} ->
                {'div', [{class, <<"admin-stack">>}], [
                    {h2, [], [<<"Confirm delete">>]},
                    {p, [], [<<"Delete ">>, Label, <<"? This cannot be undone.">>]},
                    {'div', [{class, <<"form-actions">>}], [
                        {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {az_click, arizona_js:push_event(<<"cancel_delete">>)}], [<<"Cancel">>]},
                        {button, [{type, <<"button">>}, {class, <<"button danger-button">>}, {az_click, arizona_js:push_event(<<"confirm_delete">>, #{<<"type">> => Type, <<"id">> => Id})}], [<<"Delete">>]}
                    ]}
                ]};
            undefined -> <<>>
        end
    ]}).
