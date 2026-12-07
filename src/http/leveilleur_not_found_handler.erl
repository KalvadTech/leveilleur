-module(leveilleur_not_found_handler).

-export([init/2]).

init(Req0, State) ->
    Req = leveilleur_http_util:json(404, #{<<"error">> => #{<<"message">> => <<"not found">>}}, Req0),
    {ok, Req, State}.
