-module(leveilleur_badge_handler).

-export([init/2]).

init(Req0, #{kind := Kind} = State) ->
    Id = trim_svg(cowboy_req:binding(id, Req0)),
    Metric = case proplists:get_value(<<"metric">>, cowboy_req:parse_qs(Req0), <<"status">>) of
        <<"uptime">> -> uptime;
        _ -> status
    end,
    Result = case Kind of
        project -> leveilleur_badges:project(Id, Metric);
        monitor -> leveilleur_badges:monitor(Id, Metric)
    end,
    respond(Result, Req0, State).

respond({ok, Public, Badge}, Req0, State) ->
    case authorize(Public, Req0) of
        true ->
            Cache = case Public of
                true -> <<"public, max-age=30">>;
                false -> <<"no-store">>
            end,
            Headers = (leveilleur_http_util:security_headers())#{
                <<"content-type">> => <<"image/svg+xml; charset=utf-8">>,
                <<"cache-control">> => Cache
            },
            Req = cowboy_req:reply(200, Headers, leveilleur_badges:render(Badge), Req0),
            {ok, Req, State};
        false ->
            Req = leveilleur_http_util:text(401, <<"text/plain; charset=utf-8">>, <<"Authentication required">>, Req0),
            {ok, Req, State}
    end;
respond({error, not_found}, Req0, State) ->
    Req = leveilleur_http_util:text(404, <<"text/plain; charset=utf-8">>, <<"Not found">>, Req0),
    {ok, Req, State}.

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
