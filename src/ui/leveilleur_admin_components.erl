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
    checkbox_field/3
]).

field(Id, Name, Label, Placeholder, Type, ExtraClass) ->
    field(#{id => Id, name => Name, label => Label, placeholder => Placeholder, type => Type, extra_class => ExtraClass}).

field(Bindings) ->
    ?html({'div', [{class, <<"field ", (?get(extra_class))/binary>>}], [
        {label, [{for, ?get(id)}], [?get(label)]},
        {input, [{id, ?get(id)}, {name, ?get(name)}, {type, ?get(type)}, {placeholder, ?get(placeholder)}]}
    ]}).

select_field(Id, Label, Values) ->
    select_field(#{id => Id, label => Label, values => Values}).

select_field(Bindings) ->
    ?html({'div', [{class, <<"field">>}], [
        {label, [{for, ?get(id)}], [?get(label)]},
        {select, [{id, ?get(id)}], [?each(fun option/1, ?get(values))]}
    ]}).

option(Value) ->
    {option, [{value, Value}], [Value]}.

textarea_field(Id, Label, Placeholder) ->
    textarea_field(#{id => Id, label => Label, placeholder => Placeholder}).

textarea_field(Bindings) ->
    ?html({'div', [{class, <<"field wide">>}], [
        {label, [{for, ?get(id)}], [?get(label)]},
        {textarea, [{id, ?get(id)}, {placeholder, ?get(placeholder)}, {rows, 3}], []}
    ]}).

checkbox_field(Id, Label, Checked) ->
    checkbox_field(#{id => Id, label => Label, checked => Checked}).

checkbox_field(Bindings) ->
    ?html({label, [{class, <<"checkbox-field">>}], [
        {input, [{id, ?get(id)}, {type, <<"checkbox">>}, {checked, ?get(checked)}]},
        {span, [], [?get(label)]}
    ]}).
