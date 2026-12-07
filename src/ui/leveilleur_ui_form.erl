-module(leveilleur_ui_form).

-export([
    value/3,
    text/3,
    checked/2,
    integer/3,
    headers_map/1,
    headers_text/1,
    comma_list/1,
    error_message/1
]).

value(Key, Map, Default) when is_binary(Key), is_map(Map) ->
    maps:get(Key, Map, Default);
value(Key, Map, Default) ->
    leveilleur_util:get(Key, Map, Default).

text(Key, Map, Default) ->
    case value(Key, Map, undefined) of
        undefined -> Default;
        Value -> leveilleur_util:binary(Value)
    end.

checked(Key, Map) ->
    case value(Key, Map, false) of
        <<"on">> -> true;
        Value -> leveilleur_util:boolean(Value)
    end.

integer(Key, Map, Default) ->
    leveilleur_util:integer(value(Key, Map, Default), Default).

headers_map(Value) when is_map(Value) -> Value;
headers_map(Value) when is_binary(Value) ->
    lists:foldl(fun header_line/2, #{}, binary:split(Value, <<"\n">>, [global, trim_all]));
headers_map(_) -> #{}.

header_line(Line, Acc) ->
    case binary:split(Line, <<":">>) of
        [Name, Rest] ->
            case string:trim(Name) of
                <<>> -> Acc;
                Trimmed -> Acc#{Trimmed => string:trim(Rest)}
            end;
        _ -> Acc
    end.

headers_text(Value) when is_binary(Value) -> Value;
headers_text(Value) when is_map(Value) ->
    iolist_to_binary(lists:join(<<"\n">>, [
        <<(leveilleur_util:binary(Name))/binary, ": ", (leveilleur_util:binary(Item))/binary>>
        || {Name, Item} <- maps:to_list(Value)
    ]));
headers_text(_) -> <<>>.

comma_list(Value) when is_binary(Value) ->
    [string:trim(Item) || Item <- binary:split(Value, <<",">>, [global]), string:trim(Item) =/= <<>>];
comma_list(Value) when is_list(Value) -> Value;
comma_list(_) -> [].

error_message({invalid, Field, Message}) -> <<Field/binary, ": ", Message/binary>>;
error_message({in_use, Message}) -> Message;
error_message(not_found) -> <<"not found">>;
error_message(unauthorized) -> <<"authentication required">>;
error_message(forbidden) -> <<"forbidden">>;
error_message(Reason) -> leveilleur_util:format_reason(Reason).
