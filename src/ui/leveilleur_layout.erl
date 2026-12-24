-module(leveilleur_layout).
-include_lib("arizona/include/arizona_stateless.hrl").

-export([render/1]).

render(Bindings) ->
    ?html([
        <<"<!DOCTYPE html>">>,
        {html, [{lang, <<"en">>}, {class, <<"dark">>}], [
            {head, [], [
                {meta, [{charset, <<"utf-8">>}]},
                {meta, [{name, <<"viewport">>}, {content, <<"width=device-width,initial-scale=1">>}]},
                {meta, [{name, <<"color-scheme">>}, {content, <<"dark">>}]},
                {title, [], [?get(title, <<"Le Veilleur">>)]},
                {link, [{rel, <<"stylesheet">>}, {href, leveilleur_util:static_path(<<"app.css">>)}]}
            ]},
            {body, [], [
                ?inner_content,
                {script, [{type, <<"module">>}, {src, leveilleur_util:static_path(<<"live.js">>)}], []}
            ]}
        ]}
    ]).
