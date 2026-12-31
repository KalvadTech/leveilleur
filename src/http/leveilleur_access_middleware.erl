-module(leveilleur_access_middleware).

-include("leveilleur.hrl").

-export([live_admin/2, live_wallboard/2, live_status/2]).

%% Arizona runs route middlewares on the HTTP render, the WebSocket upgrade, and
%% every navigate or patch frame. A check on the raw path in a listener middleware
%% misses those frames and other spellings of the path, so each live route
%% carries its own guard.
live_admin(Req, Bindings) -> live(fun authorize_admin/2, Req, Bindings).

live_wallboard(Req, Bindings) -> live(fun authorize_wallboard/2, Req, Bindings).

live_status(Req0, Bindings) ->
    {PathBindings, Req} = arizona_req:bindings(Req0),
    Slug = maps:get(<<"slug">>, PathBindings, <<>>),
    live(fun(Path, Session) -> authorize_status(Slug, Path, Session) end, Req, Bindings).

live(Authorize, Req0, Bindings) ->
    {Cookies, Req1} = arizona_req:cookies(Req0),
    Session = leveilleur_auth:session_from_cookies(Cookies),
    Req = arizona_req:put_viewer(Req1, viewer(Session)),
    Path = arizona_req:path(Req),
    case Authorize(Path, Session) of
        allow -> {cont, Req, Bindings};
        forbidden -> {halt, arizona_req:put_resp_status(Req, 403)};
        {login, LoginPath} -> {halt, arizona_req:redirect(Req, login_target(LoginPath))};
        welcome -> {halt, arizona_req:redirect(Req, <<"/welcome">>)}
    end.

viewer({ok, #session{id = Id}}) -> Id;
viewer(_) -> undefined.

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

login_target(Path) -> <<"/login?next=", (uri_string:quote(Path))/binary>>.
