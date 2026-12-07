-module(leveilleur_access_middleware).
-behaviour(cowboy_middleware).

-export([execute/2]).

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
authorize(<<"/status/", Slug/binary>> = Path, Session) ->
    case leveilleur_service:get_project(Slug) of
        {ok, Project} ->
            case element(4, Project) of
                true -> allow;
                false -> session_or_login(Path, Session)
            end;
        {error, not_found} -> allow
    end;
authorize(_Path, _Session) -> allow.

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
    Next = uri_string:quote(Path),
    Target = case leveilleur_oidc:configured() of
        true -> <<"/auth/oidc/login?next=", Next/binary>>;
        false -> <<"/login?next=", Next/binary>>
    end,
    {stop, leveilleur_http_util:redirect(302, Target, Req)};
deny(_Path, _LoginPath, Req) ->
    {stop, leveilleur_http_util:json(401, #{<<"error">> => <<"authentication required">>}, Req)}.

effective_path(Req) ->
    case cowboy_req:path(Req) of
        <<"/ws">> ->
            proplists:get_value(<<"_az_path">>, cowboy_req:parse_qs(Req), <<"/">>);
        Path -> Path
    end.
