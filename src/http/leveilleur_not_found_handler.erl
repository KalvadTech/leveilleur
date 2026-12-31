-module(leveilleur_not_found_handler).

-behaviour(roadrunner_handler).

-export([handle/1]).

handle(Req) ->
    case roadrunner_router:match(roadrunner_req:method(Req), roadrunner_req:raw_path(Req), roadrunner_req:state(Req)) of
        {method_not_allowed, Allowed} ->
            Allow = iolist_to_binary(lists:join(<<", ">>, Allowed)),
            leveilleur_http_util:reply(405, #{<<"allow">> => Allow}, <<>>, Req);
        _ ->
            leveilleur_http_util:json(404, #{<<"error">> => #{<<"message">> => <<"not found">>}}, Req)
    end.
