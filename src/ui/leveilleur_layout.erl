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
                {meta, [{name, <<"color-scheme">>}, {content, <<"dark light">>}]},
                {title, [], [?get(title, <<"Le Veilleur">>)]},
                {link, [{rel, <<"stylesheet">>}, {href, <<"/static/app.css">>}]},
                {script, [{src, <<"/static/theme.js">>}], []},
                {script, [{defer, true}, {src, <<"/static/app.js">>}], []}
            ]},
            {body, [], [
                ?inner_content,
                {script, [{type, <<"module">>}, {src, <<"/static/live.js">>}], []}
            ]}
        ]}
    ]).
