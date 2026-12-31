-module(leveilleur_badge_handler).

-behaviour(roadrunner_handler).

-export([handle/1]).

handle(Req) ->
    #{kind := Kind} = roadrunner_req:state(Req),
    #{<<"id">> := Name} = roadrunner_req:bindings(Req),
    Id = trim_svg(Name),
    Metric = case proplists:get_value(<<"metric">>, roadrunner_req:parse_qs(Req), <<"status">>) of
        <<"uptime">> -> uptime;
        _ -> status
    end,
    Result = case Kind of
        project -> leveilleur_badges:project(Id, Metric);
        monitor -> leveilleur_badges:monitor(Id, Metric)
    end,
    respond(Result, Req).

respond({ok, Public, Badge}, Req) ->
    case authorize(Public, Req) of
        true ->
            Cache = case Public of
                true -> <<"public, max-age=30">>;
                false -> <<"no-store">>
            end,
            Headers = (leveilleur_http_util:security_headers())#{
                <<"content-type">> => <<"image/svg+xml; charset=utf-8">>,
                <<"cache-control">> => Cache
            },
            leveilleur_http_util:reply(200, Headers, leveilleur_badges:render(Badge), Req);
        false ->
            leveilleur_http_util:text(401, <<"text/plain; charset=utf-8">>, <<"Authentication required">>, Req)
    end;
respond({error, not_found}, Req) ->
    leveilleur_http_util:text(404, <<"text/plain; charset=utf-8">>, <<"Not found">>, Req).

authorize(true, _Req) -> true;
authorize(false, Req) ->
    case leveilleur_auth:session_from_req(Req) of
        {ok, _} -> true;
        {error, unauthorized} ->
            case leveilleur_auth:authenticate_req(Req, read) of
                {ok, _} -> true;
                {error, _} -> false
            end
    end.

trim_svg(Value) ->
    Size = byte_size(Value),
    case Size > 4 andalso binary:part(Value, Size - 4, 4) =:= <<".svg">> of
        true -> binary:part(Value, 0, Size - 4);
        false -> Value
    end.
