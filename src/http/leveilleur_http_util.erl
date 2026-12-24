-module(leveilleur_http_util).

-export([
    json/3,
    html/3,
    text/4,
    redirect/3,
    read_json/1,
    security_headers/0,
    set_session_cookie/3,
    clear_session_cookie/1,
    redirect_uri/1,
    request_base_url/1,
    no_store/0
]).

json(Status, Data, Req) ->
    Body = leveilleur_util:json_encode(Data),
    cowboy_req:reply(Status, security_headers(), Body, Req).

html(Status, Body, Req) ->
    Headers = (security_headers())#{<<"content-type">> => <<"text/html; charset=utf-8">>},
    cowboy_req:reply(Status, Headers, Body, Req).

text(Status, ContentType, Body, Req) ->
    Headers = (security_headers())#{<<"content-type">> => ContentType},
    cowboy_req:reply(Status, Headers, Body, Req).

redirect(Status, Location, Req) ->
    Headers = (security_headers())#{<<"location">> => Location, <<"content-length">> => <<"0">>},
    cowboy_req:reply(Status, Headers, Req).

read_json(Req) ->
    case read_body(Req, [], 0) of
        {ok, Body, Req1} when byte_size(Body) =:= 0 -> {ok, #{}, Req1};
        {ok, Body, Req1} ->
            case leveilleur_util:json_decode(Body) of
                {ok, Value} -> {ok, Value, Req1};
                {error, Reason} -> {error, Reason, Req1}
            end;
        {error, Reason, Req1} -> {error, Reason, Req1}
    end.

security_headers() ->
    #{
        <<"content-type">> => <<"application/json; charset=utf-8">>,
        <<"cache-control">> => <<"no-store">>,
        <<"x-content-type-options">> => <<"nosniff">>,
        <<"x-frame-options">> => <<"DENY">>,
        <<"referrer-policy">> => <<"no-referrer">>,
        <<"content-security-policy">> => <<"default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self' ws: wss:; img-src 'self' data: https:; font-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'">>,
        <<"permissions-policy">> => <<"camera=(), microphone=(), geolocation=()">>
    }.

%% Lax, not Strict: after an OIDC login the browser reaches the app through a
%% redirect chain that starts on the identity provider, and drops Strict
%% cookies for the whole chain. Links from alert emails hit the same problem.
%% State changes are POSTs with a CSRF token or WebSocket events, which Lax
%% still keeps from other sites.
set_session_cookie(Token, ExpiresAt, Req) ->
    MaxAge = max(0, (ExpiresAt - erlang:system_time(millisecond)) div 1000),
    cowboy_req:set_resp_cookie(<<"lv_session">>, Token, Req, #{
        path => <<"/">>,
        http_only => true,
        same_site => lax,
        secure => secure_request(Req),
        max_age => MaxAge
    }).

clear_session_cookie(Req) ->
    cowboy_req:set_resp_cookie(<<"lv_session">>, <<>>, Req, #{
        path => <<"/">>,
        http_only => true,
        same_site => lax,
        secure => secure_request(Req),
        max_age => 0
    }).

redirect_uri(Req) ->
    case leveilleur_store:setting(oidc, #{}) of
        #{redirect_uri := Uri} when is_binary(Uri), byte_size(Uri) > 0 -> Uri;
        _ -> <<(base_url(Req))/binary, "/auth/oidc/callback">>
    end.

base_url(Req) ->
    case leveilleur_store:setting(public_url, <<>>) of
        Url when is_binary(Url), byte_size(Url) > 0 -> Url;
        _ -> request_base_url(Req)
    end.

%% The raw Host header has a port only when the client sent one. Cowboy's
%% parsed port fills in the listener default, which is wrong behind a TLS
%% proxy.
request_base_url(Req) ->
    Scheme = case cowboy_req:header(<<"x-forwarded-proto">>, Req, cowboy_req:scheme(Req)) of
        <<"https", _/binary>> -> <<"https">>;
        _ -> cowboy_req:scheme(Req)
    end,
    Host = cowboy_req:header(<<"host">>, Req, cowboy_req:host(Req)),
    <<Scheme/binary, "://", Host/binary>>.

no_store() -> #{<<"cache-control">> => <<"no-store">>}.

read_body(Req, Acc, Size) ->
    case cowboy_req:read_body(Req, #{length => 65536, period => 10000}) of
        {ok, Data, Req1} when Size + byte_size(Data) =< 1048576 ->
            {ok, iolist_to_binary(lists:reverse([Data | Acc])), Req1};
        {more, Data, Req1} when Size + byte_size(Data) =< 1048576 ->
            read_body(Req1, [Data | Acc], Size + byte_size(Data));
        {_More, _Data, Req1} -> {error, body_too_large, Req1}
    end.

secure_request(Req) ->
    Forwarded = cowboy_req:header(<<"x-forwarded-proto">>, Req, <<>>),
    cowboy_req:scheme(Req) =:= <<"https">> orelse Forwarded =:= <<"https">>.
