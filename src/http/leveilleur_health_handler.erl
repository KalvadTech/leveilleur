-module(leveilleur_health_handler).

-export([init/2]).

init(Req0, State) ->
    Healthy = leveilleur_store:healthy() andalso whereis(leveilleur_sup) =/= undefined,
    {Status, Text} = case Healthy of true -> {200, <<"ok">>}; false -> {503, <<"unavailable">>} end,
    Body = #{<<"status">> => Text, <<"mnesia">> => leveilleur_store:healthy()},
    Req = leveilleur_http_util:json(Status, Body, Req0),
    {ok, Req, State}.
