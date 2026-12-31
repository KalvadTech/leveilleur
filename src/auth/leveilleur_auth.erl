-module(leveilleur_auth).

-include("leveilleur.hrl").

-export([
    authenticate_req/2,
    authenticate_headers/2,
    session_from_req/1,
    session_from_cookies/1,
    has_scope/2,
    role/1,
    require_csrf/2,
    cookie_token/1
]).

authenticate_req(Req, Scope) ->
    authenticate_headers(leveilleur_http_util:headers(Req), Scope).

authenticate_headers(Headers, Scope) ->
    case bearer_token(Headers) of
        {ok, Token} -> authenticate_token(Token, Scope);
        error ->
            case maps:get(<<"x-api-key">>, Headers, undefined) of
                undefined -> {error, unauthorized};
                Token -> authenticate_api_key(Token, Scope)
            end
    end.

authenticate_token(<<"lv_", _/binary>> = Token, Scope) -> authenticate_api_key(Token, Scope);
authenticate_token(Token, Scope) ->
    case leveilleur_oidc:validate_token(Token) of
        {ok, Claims} ->
            Scopes = oidc_scopes(Claims),
            Auth = #{kind => oidc, claims => Claims, scopes => Scopes},
            case has_scope(Auth, Scope) of
                true -> {ok, Auth};
                false -> {error, forbidden}
            end;
        {error, unauthorized} -> {error, unauthorized}
    end.

authenticate_api_key(Token, Scope) ->
    case leveilleur_store:authenticate_api_key(Token) of
        {ok, #api_key{scopes = Scopes} = Key} ->
            Auth = #{kind => api_key, claims => #{<<"key_id">> => Key#api_key.id}, scopes => Scopes},
            case has_scope(Auth, Scope) of
                true -> {ok, Auth};
                false -> {error, forbidden}
            end;
        {error, unauthorized} -> {error, unauthorized}
    end.

session_from_req(Req) ->
    session_from_cookies(roadrunner_req:parse_cookies(Req)).

session_from_cookies(Cookies) ->
    case lists:keyfind(<<"lv_session">>, 1, Cookies) of
        {_, Token} ->
            case leveilleur_store:session(Token) of
                {ok, Session} -> {ok, current_role(Session)};
                {error, unauthorized} -> {error, unauthorized}
            end;
        false -> {error, unauthorized}
    end.

has_scope(Auth, Scope) ->
    Scopes = maps:get(scopes, Auth, []),
    lists:member(admin, Scopes) orelse lists:member(Scope, Scopes) orelse
        (Scope =:= read andalso lists:member(write, Scopes)).

role(#session{claims = Claims}) -> maps:get(<<"role">>, Claims, user).

require_csrf(Req, Session) ->
    Header = leveilleur_http_util:header(<<"x-csrf-token">>, Req, <<>>),
    case leveilleur_util:constant_time_equal(Header, Session#session.csrf) of
        true -> ok;
        false -> {error, forbidden}
    end.

cookie_token(Req) ->
    case lists:keyfind(<<"lv_session">>, 1, roadrunner_req:parse_cookies(Req)) of
        {_, Token} -> Token;
        false -> undefined
    end.

oidc_scopes(Claims) ->
    case maps:get(<<"sub">>, Claims, undefined) of
        undefined -> [read];
        Sub ->
            Scopes = case leveilleur_store:read(user, Sub) of
                {ok, #user{role = admin}} -> [read, write, admin];
                _ -> case leveilleur_oidc:admin_group_member(Claims) of
                    true -> [read, write, admin];
                    false -> [read]
                end
            end,
            Scopes
    end.

current_role(#session{claims = Claims} = Session) ->
    case maps:get(<<"sub">>, Claims, undefined) of
        undefined -> Session;
        Sub ->
            case leveilleur_store:read(user, Sub) of
                {ok, #user{role = Role}} -> Session#session{claims = Claims#{<<"role">> => Role}};
                {error, not_found} -> Session
            end
    end.

bearer_token(Headers) ->
    case maps:get(<<"authorization">>, Headers, undefined) of
        <<"Bearer ", Token/binary>> when byte_size(Token) > 0 -> {ok, Token};
        <<"bearer ", Token/binary>> when byte_size(Token) > 0 -> {ok, Token};
        _ -> error
    end.
