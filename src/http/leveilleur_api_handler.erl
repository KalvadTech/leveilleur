-module(leveilleur_api_handler).

-include("leveilleur.hrl").

-export([init/2]).

init(Req0, State) ->
    Parts = path_parts(cowboy_req:path(Req0)),
    Method = cowboy_req:method(Req0),
    Scope = required_scope(Parts, Method),
    case authenticate(Req0, Scope) of
        {ok, Auth} ->
            case authorize_csrf(Req0, Method, Auth) of
                ok -> dispatch(Parts, Method, Req0, State);
                {error, Reason} -> finish_error(Reason, Req0, State)
            end;
        {error, Reason} -> finish_error(Reason, Req0, State)
    end.

dispatch(Parts, Method, Req0, State) ->
    case Method of
        <<"GET">> -> respond(route(Parts, Method, #{}, Req0), Req0, State);
        <<"POST">> -> with_json(Parts, Method, Req0, State);
        <<"PUT">> -> with_json(Parts, Method, Req0, State);
        <<"PATCH">> -> with_json(Parts, Method, Req0, State);
        <<"DELETE">> -> with_json(Parts, Method, Req0, State);
        _ -> finish_error(method_not_allowed, Req0, State)
    end.

with_json(Parts, Method, Req0, State) ->
    case leveilleur_http_util:read_json(Req0) of
        {ok, Input, Req1} -> respond(route(Parts, Method, Input, Req1), Req1, State);
        {error, Reason, Req1} -> finish_error(Reason, Req1, State)
    end.

route([<<"status">>], <<"GET">>, _Input, _Req) -> data(leveilleur_service:status_summary());
route([<<"projects">>], <<"GET">>, _Input, _Req) ->
    data([leveilleur_dto:project(P) || P <- leveilleur_service:list_projects()]);
route([<<"projects">>], <<"POST">>, Input, _Req) ->
    service(leveilleur_service:create_project(Input), fun leveilleur_dto:project/1, 201);
route([<<"projects">>, Slug], Method, Input, _Req) ->
    case Method of
        <<"GET">> -> service(leveilleur_service:get_project(Slug), fun leveilleur_dto:project/1, 200);
        <<"PUT">> -> service(leveilleur_service:update_project(Slug, Input), fun leveilleur_dto:project/1, 200);
        <<"PATCH">> -> service(leveilleur_service:update_project(Slug, Input), fun leveilleur_dto:project/1, 200);
        <<"DELETE">> -> no_content(leveilleur_service:delete_project(Slug));
        _ -> {error, method_not_allowed}
    end;
route([<<"monitors">>], <<"GET">>, _Input, _Req) ->
    data([leveilleur_dto:monitor(M) || M <- leveilleur_service:list_monitors()]);
route([<<"monitors">>], <<"POST">>, Input, _Req) ->
    service(leveilleur_service:create_monitor(Input), fun leveilleur_dto:monitor/1, 201);
route([<<"monitors">>, Id], Method, Input, _Req) ->
    case Method of
        <<"GET">> -> service(leveilleur_service:get_monitor(Id), fun leveilleur_dto:monitor/1, 200);
        <<"PUT">> -> service(leveilleur_service:update_monitor(Id, Input), fun leveilleur_dto:monitor/1, 200);
        <<"PATCH">> -> service(leveilleur_service:update_monitor(Id, Input), fun leveilleur_dto:monitor/1, 200);
        <<"DELETE">> -> no_content(leveilleur_service:delete_monitor(Id));
        _ -> {error, method_not_allowed}
    end;
route([<<"monitors">>, Id, <<"history">>], <<"GET">>, _Input, Req) ->
    Params = cowboy_req:parse_qs(Req),
    case proplists:get_value(<<"days">>, Params, undefined) of
        undefined ->
            Limit = min(1000, max(1, leveilleur_util:integer(proplists:get_value(<<"limit">>, Params, <<"100">>), 100))),
            Since = max(0, leveilleur_util:integer(proplists:get_value(<<"since_ms">>, Params, <<"0">>), 0)),
            service(leveilleur_service:history(Id, Limit, Since), fun(V) -> V end, 200);
        DaysInput ->
            Days = min(30, max(1, leveilleur_util:integer(DaysInput, 1))),
            case leveilleur_service:get_monitor(Id) of
                {ok, _} -> data(leveilleur_service:history_summary(Id, Days));
                {error, not_found} -> {error, not_found}
            end
    end;
route([<<"monitors">>, Id, <<"check">>], <<"POST">>, _Input, _Req) ->
    service(leveilleur_service:check_now(Id), fun(V) -> V end, 200);
route([<<"monitors">>, Id, <<"pause">>], <<"POST">>, _Input, _Req) ->
    service(leveilleur_service:pause_monitor(Id), fun leveilleur_dto:monitor/1, 200);
route([<<"monitors">>, Id, <<"resume">>], <<"POST">>, _Input, _Req) ->
    service(leveilleur_service:resume_monitor(Id), fun leveilleur_dto:monitor/1, 200);
route([<<"probe">>, <<"test">>], <<"POST">>, Input, _Req) ->
    service(leveilleur_service:test_probe(Input), fun(V) -> V end, 200);
route([<<"alert-channels">>], <<"GET">>, _Input, _Req) ->
    data([leveilleur_dto:channel(C) || C <- leveilleur_service:list_alert_channels()]);
route([<<"alert-channels">>], <<"POST">>, Input, _Req) ->
    service(leveilleur_service:create_alert_channel(Input), fun leveilleur_dto:channel/1, 201);
route([<<"alert-channels">>, Id], Method, Input, _Req) ->
    case Method of
        <<"GET">> -> service(leveilleur_service:get_alert_channel(Id), fun leveilleur_dto:channel/1, 200);
        <<"PUT">> -> service(leveilleur_service:update_alert_channel(Id, Input), fun leveilleur_dto:channel/1, 200);
        <<"PATCH">> -> service(leveilleur_service:update_alert_channel(Id, Input), fun leveilleur_dto:channel/1, 200);
        <<"DELETE">> -> no_content(leveilleur_service:delete_alert_channel(Id));
        _ -> {error, method_not_allowed}
    end;
route([<<"alert-channels">>, Id, <<"preview">>], <<"POST">>, Input, _Req) ->
    Kind = maps:get(<<"kind">>, Input, <<"alert">>),
    MonitorId = maps:get(<<"monitor_id">>, Input, <<>>),
    service(leveilleur_service:preview_alert_channel(Id, Kind, MonitorId), fun(V) -> V end, 200);
route([<<"alert-channels">>, Id, <<"test">>], <<"POST">>, _Input, _Req) ->
    service(leveilleur_service:test_alert_channel(Id), fun(_) -> #{<<"sent">> => true} end, 200);
route([<<"alert-rules">>], <<"GET">>, _Input, Req) ->
    Rules = case proplists:get_value(<<"monitor_id">>, cowboy_req:parse_qs(Req), undefined) of
        undefined -> leveilleur_service:list_alert_rules();
        MonitorId -> leveilleur_service:list_alert_rules(MonitorId)
    end,
    data([leveilleur_dto:rule(R) || R <- Rules]);
route([<<"alert-rules">>], <<"POST">>, Input, _Req) ->
    service(leveilleur_service:create_alert_rule(Input), fun leveilleur_dto:rule/1, 201);
route([<<"alert-rules">>, Id], Method, Input, _Req) ->
    case Method of
        <<"GET">> -> service(leveilleur_service:get_alert_rule(Id), fun leveilleur_dto:rule/1, 200);
        <<"PUT">> -> service(leveilleur_service:update_alert_rule(Id, Input), fun leveilleur_dto:rule/1, 200);
        <<"PATCH">> -> service(leveilleur_service:update_alert_rule(Id, Input), fun leveilleur_dto:rule/1, 200);
        <<"DELETE">> -> no_content(leveilleur_service:delete_alert_rule(Id));
        _ -> {error, method_not_allowed}
    end;
route([<<"maintenance-windows">>], <<"GET">>, _Input, _Req) ->
    data([leveilleur_dto:maintenance_window(W) || W <- leveilleur_service:list_maintenance_windows()]);
route([<<"maintenance-windows">>], <<"POST">>, Input, _Req) ->
    service(leveilleur_service:create_maintenance_window(Input), fun leveilleur_dto:maintenance_window/1, 201);
route([<<"maintenance-windows">>, Id], Method, Input, _Req) ->
    case Method of
        <<"GET">> -> service(leveilleur_service:get_maintenance_window(Id), fun leveilleur_dto:maintenance_window/1, 200);
        <<"PUT">> -> service(leveilleur_service:update_maintenance_window(Id, Input), fun leveilleur_dto:maintenance_window/1, 200);
        <<"PATCH">> -> service(leveilleur_service:update_maintenance_window(Id, Input), fun leveilleur_dto:maintenance_window/1, 200);
        <<"DELETE">> -> no_content(leveilleur_service:delete_maintenance_window(Id));
        _ -> {error, method_not_allowed}
    end;
route([<<"announcements">>], <<"GET">>, _Input, _Req) ->
    data([leveilleur_dto:announcement(A) || A <- leveilleur_service:list_announcements()]);
route([<<"announcements">>], <<"POST">>, Input, _Req) ->
    service(leveilleur_service:create_announcement(Input), fun leveilleur_dto:announcement/1, 201);
route([<<"announcements">>, Id], Method, Input, _Req) ->
    case Method of
        <<"GET">> -> service(leveilleur_service:get_announcement(Id), fun leveilleur_dto:announcement/1, 200);
        <<"PUT">> -> service(leveilleur_service:update_announcement(Id, Input), fun leveilleur_dto:announcement/1, 200);
        <<"PATCH">> -> service(leveilleur_service:update_announcement(Id, Input), fun leveilleur_dto:announcement/1, 200);
        <<"DELETE">> -> no_content(leveilleur_service:delete_announcement(Id));
        _ -> {error, method_not_allowed}
    end;
route([<<"settings">>], <<"GET">>, _Input, _Req) ->
    data(leveilleur_dto:settings(leveilleur_service:settings()));
route([<<"settings">>, Key], <<"GET">>, _Input, _Req) ->
    case setting_key(Key) of
        undefined -> {error, not_found};
        Atom ->
            Settings = leveilleur_dto:settings(leveilleur_service:settings()),
            data(maps:get(Atom, Settings))
    end;
route([<<"settings">>, Key], Method, Input, _Req) when Method =:= <<"PUT">>; Method =:= <<"PATCH">> ->
    case setting_key(Key) of
        undefined -> {error, not_found};
        Atom -> service(leveilleur_service:update_setting(Atom, Input), fun(V) -> V end, 200)
    end;
route([<<"local-users">>], <<"POST">>, Input, _Req) ->
    Username = maps:get(<<"username">>, Input, <<>>),
    Password = maps:get(<<"password">>, Input, <<>>),
    service(leveilleur_service:create_local_user(Username, Password), fun leveilleur_dto:user/1, 201);
route([<<"users">>], <<"GET">>, _Input, _Req) ->
    data([leveilleur_dto:user(U) || U <- leveilleur_service:list_users()]);
route([<<"users">>, Sub], Method, Input, _Req) when Method =:= <<"PUT">>; Method =:= <<"PATCH">> ->
    Role = maps:get(<<"role">>, Input, <<>>),
    service(leveilleur_service:update_user_role(Sub, Role), fun leveilleur_dto:user/1, 200);
route([<<"api-keys">>], <<"GET">>, _Input, _Req) ->
    data([leveilleur_dto:api_key(K) || K <- leveilleur_service:list_api_keys()]);
route([<<"api-keys">>], <<"POST">>, Input, _Req) ->
    Name = maps:get(<<"name">>, Input, <<>>),
    Scopes = maps:get(<<"scopes">>, Input, []),
    case leveilleur_service:create_api_key(Name, Scopes) of
        {ok, Key, Token} -> {201, #{<<"data">> => leveilleur_dto:api_key(Key), <<"token">> => Token}};
        {error, Reason} -> {error, Reason}
    end;
route([<<"api-keys">>, Id], <<"DELETE">>, _Input, _Req) ->
    no_content(leveilleur_service:delete_api_key(Id));
route(_Parts, _Method, _Input, _Req) -> {error, not_found}.

authenticate(Req, Scope) ->
    case leveilleur_auth:authenticate_req(Req, Scope) of
        {ok, Auth} -> {ok, Auth};
        {error, Reason} ->
            case credentials_present(Req) of
                true -> {error, Reason};
                false ->
                    case leveilleur_auth:session_from_req(Req) of
                        {ok, Session} ->
                            Scopes = case leveilleur_auth:role(Session) of admin -> [read, write, admin]; user -> [read] end,
                            case leveilleur_auth:has_scope(#{scopes => Scopes}, Scope) of
                                true -> {ok, #{kind => session, session => Session, scopes => Scopes}};
                                false -> {error, forbidden}
                            end;
                        {error, unauthorized} -> {error, Reason}
                    end
            end
    end.

authorize_csrf(Req, Method, #{kind := session, session := Session}) ->
    case Method of
        <<"GET">> -> ok;
        <<"HEAD">> -> ok;
        _ -> leveilleur_auth:require_csrf(Req, Session)
    end;
authorize_csrf(_Req, _Method, _Auth) -> ok.

credentials_present(Req) ->
    Headers = cowboy_req:headers(Req),
    maps:is_key(<<"authorization">>, Headers) orelse maps:is_key(<<"x-api-key">>, Headers).

required_scope([<<"settings">> | _], _) -> admin;
required_scope([<<"api-keys">> | _], _) -> admin;
required_scope([<<"users">> | _], _) -> admin;
required_scope([<<"local-users">> | _], _) -> admin;
required_scope(_, <<"GET">>) -> read;
required_scope(_, <<"HEAD">>) -> read;
required_scope(_, _) -> write.

path_parts(Path) ->
    Prefix = <<"/api/v1/">>,
    PrefixSize = byte_size(Prefix),
    case Path of
        <<Prefix:PrefixSize/binary, Rest/binary>> -> binary:split(Rest, <<"/">>, [global, trim_all]);
        <<"/api/v1">> -> [];
        _ -> []
    end.

setting_key(<<"sentry">>) -> sentry;
setting_key(<<"oidc">>) -> oidc;
setting_key(<<"smtp_defaults">>) -> smtp_defaults;
setting_key(<<"wallboard_public">>) -> wallboard_public;
setting_key(<<"retention_hours">>) -> retention_hours;
setting_key(_) -> undefined.

data(Data) -> {200, #{<<"data">> => Data}}.

service(Result, Mapper, Status) ->
    case Result of
        ok -> {Status, #{<<"data">> => Mapper(ok)}};
        {ok, Value} -> {Status, #{<<"data">> => Mapper(Value)}};
        {error, Reason} -> {error, Reason}
    end.

no_content(Result) ->
    case Result of
        ok -> {204, empty};
        {error, Reason} -> {error, Reason}
    end.

respond({error, Reason}, Req, State) -> finish_error(Reason, Req, State);
respond({Status, empty}, Req0, State) ->
    Req = cowboy_req:reply(Status, leveilleur_http_util:no_store(), Req0),
    {ok, Req, State};
respond({Status, Body}, Req0, State) ->
    Req = leveilleur_http_util:json(Status, Body, Req0),
    {ok, Req, State}.

finish_error(Reason, Req0, State) ->
    Status = error_status(Reason),
    Body = error_body(Reason),
    Req = leveilleur_http_util:json(Status, Body, Req0),
    {ok, Req, State}.

error_status(not_found) -> 404;
error_status(unauthorized) -> 401;
error_status(forbidden) -> 403;
error_status(invalid_json) -> 400;
error_status(body_too_large) -> 413;
error_status(method_not_allowed) -> 405;
error_status({invalid, _, _}) -> 422;
error_status({in_use, _}) -> 409;
error_status(_) -> 500.

error_body({invalid, Field, Message}) ->
    #{<<"error">> => #{<<"code">> => <<"validation_error">>, <<"field">> => Field, <<"message">> => Message}};
error_body({in_use, Message}) -> #{<<"error">> => #{<<"code">> => <<"conflict">>, <<"message">> => Message}};
error_body(Reason) -> #{<<"error">> => #{<<"message">> => leveilleur_dto:error(Reason)}}.
