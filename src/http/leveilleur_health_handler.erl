-module(leveilleur_health_handler).

-behaviour(roadrunner_handler).

-export([handle/1]).

handle(Req) ->
    Healthy = leveilleur_store:healthy() andalso whereis(leveilleur_sup) =/= undefined,
    {Status, Text} = case Healthy of true -> {200, <<"ok">>}; false -> {503, <<"unavailable">>} end,
    Body = #{<<"status">> => Text, <<"mnesia">> => leveilleur_store:healthy()},
    leveilleur_http_util:json(Status, Body, Req).
