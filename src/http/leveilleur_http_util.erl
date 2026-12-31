-module(leveilleur_http_util).

-export([
    json/3,
    html/3,
    text/4,
    redirect/3,
    redirect/4,
    reply/4,
    headers/1,
    header/3,
    read_json/1,
    read_body/2,
    security_headers/0,
    session_cookie/3,
    clear_session_cookie/1,
    redirect_uri/1,
    request_base_url/1,
    no_store/0
]).

json(Status, Data, Req) ->
    Body = leveilleur_util:json_encode(Data),
    reply(Status, security_headers(), Body, Req).

html(Status, Body, Req) ->
    Headers = (security_headers())#{<<"content-type">> => <<"text/html; charset=utf-8">>},
    reply(Status, Headers, Body, Req).

text(Status, ContentType, Body, Req) ->
    Headers = (security_headers())#{<<"content-type">> => ContentType},
    reply(Status, Headers, Body, Req).

redirect(Status, Location, Req) ->
    reply(Status, (security_headers())#{<<"location">> => Location}, <<>>, Req).

redirect(Status, Location, Cookie, Req) ->
    reply(Status, (security_headers())#{<<"location">> => Location, <<"set-cookie">> => Cookie}, <<>>, Req).

reply(Status, Headers, Body, Req) ->
    {{Status, maps:to_list(Headers), Body}, Req}.

%% A header sent more than once comes back as one joined value, while
%% roadrunner_req:header/2 gives only the first line.
headers(Req) -> arizona_roadrunner_req:parse_headers(Req).

header(Name, Req, Default) -> maps:get(Name, headers(Req), Default).

read_json(Req) ->
    case read_body(Req, 1048576) of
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
session_cookie(Token, ExpiresAt, Req) ->
    MaxAge = max(0, (ExpiresAt - erlang:system_time(millisecond)) div 1000),
    serialize_cookie(Token, MaxAge, Req).

clear_session_cookie(Req) -> serialize_cookie(<<>>, 0, Req).

serialize_cookie(Value, MaxAge, Req) ->
    iolist_to_binary(roadrunner_cookie:serialize(<<"lv_session">>, Value, #{
        path => <<"/">>,
        http_only => true,
        same_site => lax,
        secure => secure_request(Req),
        max_age => MaxAge
    })).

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

%% The raw Host header has a port only when the client sent one. The
%% server's parsed port fills in the listener default, which is wrong behind
%% a TLS proxy.
request_base_url(Req) ->
    Scheme = case header(<<"x-forwarded-proto">>, Req, <<>>) of
        <<"https", _/binary>> -> <<"https">>;
        _ -> atom_to_binary(roadrunner_req:scheme(Req))
    end,
    Host = header(<<"host">>, Req, <<>>),
    <<Scheme/binary, "://", Host/binary>>.

no_store() -> #{<<"cache-control">> => <<"no-store">>}.

%% One byte over the limit is enough to know that a body is too large.
read_body(Req, Limit) ->
    case roadrunner_req:read_body(Req, #{length => Limit + 1}) of
        {error, content_length_too_large} -> {error, body_too_large, Req};
        {error, _Reason} -> {error, invalid_body, Req};
        {Tag, Data, Req1} ->
            case Tag =:= ok andalso iolist_size(Data) =< Limit of
                true -> {ok, iolist_to_binary(Data), Req1};
                false -> {error, body_too_large, Req1}
            end
    end.

secure_request(Req) ->
    roadrunner_req:scheme(Req) =:= https orelse
        header(<<"x-forwarded-proto">>, Req, <<>>) =:= <<"https">>.
