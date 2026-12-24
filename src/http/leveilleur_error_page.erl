-module(leveilleur_error_page).
-include_lib("arizona/include/arizona_stateless.hrl").

-export([response/4, render/2, live_error/1]).

response(Status, Headers, Body, RequestId) when is_integer(Status), Status >= 500 ->
    case html_response(Headers) of
        true ->
            Html = iolist_to_binary(arizona_render:render_to_iolist(render(Status, RequestId))),
            Updated = (maps:merge(leveilleur_http_util:security_headers(), Headers))#{
                <<"content-type">> => <<"text/html; charset=utf-8">>,
                <<"content-length">> => integer_to_binary(byte_size(Html)),
                <<"cache-control">> => <<"no-store">>
            },
            {Status, Updated, Html};
        false -> {Status, Headers, Body}
    end;
response(Status, Headers, Body, _RequestId) ->
    {Status, Headers, Body}.

%% Arizona's error_template for a crash on a live page. Without one, Arizona
%% answers plain text, which response/4 leaves alone.
live_error(#{request_id := RequestId}) -> render(500, RequestId).

render(Status, RequestId) ->
    ?html([
        <<"<!DOCTYPE html>">>,
        {html, [{lang, <<"en">>}, {class, <<"dark">>}], [
            {head, [], [
                {meta, [{charset, <<"utf-8">>}]},
                {meta, [{name, <<"viewport">>}, {content, <<"width=device-width,initial-scale=1">>}]},
                {meta, [{name, <<"color-scheme">>}, {content, <<"dark">>}]},
                {title, [], [integer_to_binary(Status), <<" - Le Veilleur">>]},
                {link, [{rel, <<"stylesheet">>}, {href, leveilleur_util:static_path(<<"app.css">>)}]}
            ]},
            {body, [{class, <<"error-page">>}], [
                {main, [{class, <<"error-panel">>}], [
                    {p, [{class, <<"eyebrow">>}], [<<"SYSTEM FAULT">>]},
                    {h1, [], [<<"Request failed">>]},
                    {p, [{class, <<"error-code mono">>}], [<<"HTTP ">>, integer_to_binary(Status)]},
                    {p, [], [<<"Le Veilleur could not complete this request. The error has been logged.">>]},
                    {p, [{class, <<"mono muted">>}], [<<"Error ID: ">>, RequestId]},
                    {'div', [{class, <<"form-actions">>}], [
                        {a, [{href, <<>>}, {class, <<"button primary">>}], [<<"Retry">>]},
                        {a, [{href, <<"/admin">>}, {class, <<"button secondary">>}], [<<"Administration">>]}
                    ]}
                ]}
            ]}
        ]}
    ]).

html_response(Headers) ->
    ContentType = leveilleur_util:binary(maps:get(<<"content-type">>, Headers, <<>>)),
    binary:match(ContentType, <<"text/html">>) =/= nomatch.
