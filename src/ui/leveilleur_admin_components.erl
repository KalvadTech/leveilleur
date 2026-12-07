-module(leveilleur_admin_components).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([
    field/6,
    select_field/3,
    option/1,
    textarea_field/3,
    checkbox_field/3
]).

field(Id, Name, Label, Placeholder, Type, ExtraClass) ->
    {'div', [{class, <<"field ", ExtraClass/binary>>}], [
        {label, [{for, Id}], [Label]},
        {input, [{id, Id}, {name, Name}, {type, Type}, {placeholder, Placeholder}]}
    ]}.

select_field(Id, Label, Values) ->
    {'div', [{class, <<"field">>}], [
        {label, [{for, Id}], [Label]},
        {select, [{id, Id}], [?each(fun option/1, Values)]}
    ]}.

option(Value) ->
    {option, [{value, Value}], [Value]}.

textarea_field(Id, Label, Placeholder) ->
    {'div', [{class, <<"field wide">>}], [
        {label, [{for, Id}], [Label]},
        {textarea, [{id, Id}, {placeholder, Placeholder}, {rows, 3}], []}
    ]}.

checkbox_field(Id, Label, Checked) ->
    {label, [{class, <<"checkbox-field">>}], [
        {input, [{id, Id}, {type, <<"checkbox">>}, {checked, Checked}]},
        {span, [], [Label]}
    ]}.
