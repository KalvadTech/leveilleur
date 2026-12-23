-module(leveilleur_access_middleware).
-behaviour(cowboy_middleware).

-include("leveilleur.hrl").

-export([execute/2, live_admin/2, live_wallboard/2, live_status/2]).

execute(Req, Env) ->
    Path = effective_path(Req),
    Session = leveilleur_auth:session_from_req(Req),
    case authorize(Path, Session) of
        allow -> {ok, Req, Env};
        forbidden -> {stop, leveilleur_http_util:text(403, <<"text/plain; charset=utf-8">>, <<"Forbidden">>, Req)};
        {login, LoginPath} -> deny(Path, LoginPath, Req);
        welcome -> {stop, leveilleur_http_util:redirect(302, <<"/welcome">>, Req)}
    end.

authorize(<<"/admin">> = Path, Session) -> authorize_admin(Path, Session);
authorize(<<"/admin/", _/binary>> = Path, Session) -> authorize_admin(Path, Session);
authorize(<<"/monitors/", _/binary>> = Path, Session) -> authorize_wallboard(Path, Session);
authorize(<<"/">> = Path, Session) -> authorize_wallboard(Path, Session);
authorize(<<"/status/", Slug/binary>> = Path, Session) -> authorize_status(Slug, Path, Session);
authorize(_Path, _Session) -> allow.

%% Arizona runs route middlewares on the HTTP render, the WebSocket upgrade, and
%% every navigate or patch frame. The Cowboy middleware above only sees the
%% upgrade path, so each live route must carry its own guard.
live_admin(Req, Bindings) -> live(fun authorize_admin/2, Req, Bindings).

live_wallboard(Req, Bindings) -> live(fun authorize_wallboard/2, Req, Bindings).

live_status(Req0, Bindings) ->
    {PathBindings, Req} = arizona_req:bindings(Req0),
    Slug = maps:get(<<"slug">>, PathBindings, <<>>),
    live(fun(Path, Session) -> authorize_status(Slug, Path, Session) end, Req, Bindings).

live(Authorize, Req0, Bindings) ->
    {Cookies, Req} = arizona_req:cookies(Req0),
    Path = arizona_req:path(Req),
    case Authorize(Path, leveilleur_auth:session_from_cookies(Cookies)) of
        allow -> {cont, Req, Bindings};
        forbidden -> {halt, arizona_req:put_resp_status(Req, 403)};
        {login, LoginPath} -> {halt, arizona_req:redirect(Req, login_target(LoginPath))};
        welcome -> {halt, arizona_req:redirect(Req, <<"/welcome">>)}
    end.

authorize_status(Slug, Path, Session) ->
    case leveilleur_service:get_project(Slug) of
        {ok, #project{public = true}} -> allow;
        {ok, #project{}} -> session_or_login(Path, Session);
        {error, not_found} -> allow
    end.

authorize_admin(Path, Session) ->
    case is_admin(Session) of
        true -> allow;
        false ->
            case Session of
                {ok, _} -> forbidden;
                _ -> welcome_or_login(Path, Session)
            end
    end.

authorize_wallboard(Path, Session) ->
    case {leveilleur_store:user_count(), is_admin(Session)} of
        {0, false} -> welcome;
        _ ->
            case leveilleur_store:setting(wallboard_public, false) of
                true -> allow;
                false -> session_or_login(Path, Session)
            end
    end.

session_or_login(_Path, {ok, _}) -> allow;
session_or_login(Path, _) -> {login, Path}.

welcome_or_login(Path, Session) ->
    case leveilleur_store:user_count() of
        0 -> welcome;
        _ -> session_or_login(Path, Session)
    end.

is_admin({ok, Session}) -> leveilleur_auth:role(Session) =:= admin;
is_admin(_) -> false.

deny(Path, LoginPath, Req) when LoginPath =/= <<"/ws">> ->
    {stop, leveilleur_http_util:redirect(302, login_target(Path), Req)};
deny(_Path, _LoginPath, Req) ->
    {stop, leveilleur_http_util:json(401, #{<<"error">> => <<"authentication required">>}, Req)}.

login_target(Path) ->
    Next = uri_string:quote(Path),
    case leveilleur_oidc:configured() of
        true -> <<"/auth/oidc/login?next=", Next/binary>>;
        false -> <<"/login?next=", Next/binary>>
    end.

effective_path(Req) ->
    case cowboy_req:path(Req) of
        <<"/ws">> ->
            proplists:get_value(<<"_az_path">>, cowboy_req:parse_qs(Req), <<"/">>);
        Path -> Path
    end.
