-module(leveilleur_credentials).

-include("leveilleur.hrl").

-define(TABLES, [
    {settings, set, record_info(fields, settings)},
    {project, set, record_info(fields, project)},
    {monitor, set, record_info(fields, monitor)},
    {check_result, ordered_set, record_info(fields, check_result)},
    {monitor_status, set, record_info(fields, monitor_status)},
    {alert_channel, set, record_info(fields, alert_channel)},
    {alert_rule, set, record_info(fields, alert_rule)},
    {alert_state, set, record_info(fields, alert_state)},
    {api_key, set, record_info(fields, api_key)},
    {user, set, record_info(fields, user)},
    {local_user, set, record_info(fields, local_user)},
    {login_attempt, set, record_info(fields, login_attempt)},
    {session, set, record_info(fields, session)},
    {oidc_request, set, record_info(fields, oidc_request)}
]).

-export([
    init_oidc/0,
    consume_bootstrap/1,
    create_api_key/2,
    authenticate_api_key/1,
    ensure_user/1,
    user_count/0,
    local_user/1,
    local_auth_configured/0,
    register_local_user/3,
    login_allowed/1,
    record_login_result/2
]).

init_oidc() ->
    Token = <<"lv_bootstrap_", (leveilleur_util:token(32))/binary>>,
    ok = leveilleur_mnesia:put_setting(bootstrap_hash, leveilleur_util:hash_secret(Token)),
    {ok, Token}.

consume_bootstrap(Token) ->
    leveilleur_mnesia:transaction(fun() ->
        case mnesia:read(settings, bootstrap_hash, write) of
            [#settings{value = Hash}] ->
                case leveilleur_util:verify_secret(Token, Hash) of
                    true ->
                        ok = mnesia:delete(settings, bootstrap_hash, write),
                        true;
                    false -> mnesia:abort(invalid_token)
                end;
            [] -> mnesia:abort(invalid_token)
        end
    end).

create_api_key(Name, Scopes) ->
    Id = leveilleur_util:id(),
    Secret = leveilleur_util:token(32),
    Token = <<"lv_", Id/binary, ".", Secret/binary>>,
    Key = #api_key{
        id = Id,
        name = Name,
        hash = leveilleur_util:hash_secret(Secret),
        scopes = Scopes,
        created_at = erlang:system_time(millisecond)
    },
    ok = leveilleur_mnesia:write(Key),
    {ok, Key, Token}.

authenticate_api_key(<<"lv_", Rest/binary>>) ->
    case binary:split(Rest, <<".">>) of
        [Id, Secret] when byte_size(Id) > 0, byte_size(Secret) > 0 ->
            case leveilleur_mnesia:read(api_key, Id) of
                {ok, #api_key{hash = Hash} = Key} ->
                    case leveilleur_util:verify_secret(Secret, Hash) of
                        true -> {ok, Key};
                        false -> {error, unauthorized}
                    end;
                {error, not_found} -> {error, unauthorized}
            end;
        _ -> {error, unauthorized}
    end;
authenticate_api_key(_) ->
    {error, unauthorized}.

ensure_user(Claims) ->
    case maps:get(<<"sub">>, Claims, undefined) of
        undefined -> {error, missing_subject};
        Sub ->
            Now = erlang:system_time(millisecond),
            leveilleur_mnesia:transaction(fun() ->
                _ = mnesia:lock({table, user}, write),
                case mnesia:read(user, Sub, write) of
                    [Existing] ->
                        {Role, Source} = resolve_role(Claims, Existing),
                        Updated = Existing#user{
                            email = maps:get(<<"email">>, Claims, Existing#user.email),
                            name = maps:get(<<"name">>, Claims, Existing#user.name),
                            picture = maps:get(<<"picture">>, Claims, Existing#user.picture),
                            role = Role,
                            role_source = Source,
                            last_login = Now
                        },
                        ok = mnesia:write(Updated),
                        Updated;
                    [] ->
                        {Role, Source} = new_role(Claims),
                        User = #user{
                            sub = Sub,
                            email = maps:get(<<"email">>, Claims, undefined),
                            name = maps:get(<<"name">>, Claims, Sub),
                            picture = maps:get(<<"picture">>, Claims, undefined),
                            role = Role,
                            role_source = Source,
                            created_at = Now,
                            last_login = Now
                        },
                        ok = mnesia:write(User),
                        User
                end
            end)
    end.


%% Role rules on login:
%% - group members get admin, marked as group-derived
%% - group-derived roles are recomputed and demoted when membership disappears
%% - manual roles are never changed by group membership
%% - the last admin is never demoted
new_role(Claims) ->
    BaseRole = case mnesia:all_keys(user) of [] -> admin; _ -> user end,
    case {leveilleur_oidc:admin_group_member(Claims), BaseRole} of
        {true, user} -> {admin, group};
        _ -> {BaseRole, manual}
    end.

resolve_role(Claims, Existing) ->
    Source = role_source(Existing),
    case {leveilleur_oidc:admin_group_member(Claims), Existing#user.role, Source} of
        {true, admin, Source} -> {admin, Source};
        {true, user, _} -> {admin, group};
        {false, admin, group} -> demote_role(Existing);
        {false, Role, Source} -> {Role, Source}
    end.

role_source(#user{role_source = group}) -> group;
role_source(#user{}) -> manual.

demote_role(#user{sub = Sub}) ->
    OtherAdmins = [U || U <- mnesia:match_object(user, #user{role = admin, _ = '_'}, write), U#user.sub =/= Sub],
    case OtherAdmins of
        [] -> {admin, manual};
        _ -> {user, group}
    end.

user_count() -> length(mnesia:dirty_all_keys(user)).

local_user(Username) -> leveilleur_mnesia:read(local_user, Username).

local_auth_configured() -> mnesia:dirty_all_keys(local_user) =/= [].

register_local_user(Username, PasswordHash, BootstrapToken) ->
    Now = erlang:system_time(millisecond),
    leveilleur_mnesia:transaction(fun() ->
        _ = mnesia:lock({table, user}, write),
        _ = mnesia:lock({table, local_user}, write),
        case mnesia:read(local_user, Username, write) of
            [] -> ok;
            [_] -> mnesia:abort({in_use, <<"username already exists">>})
        end,
        ok = maybe_consume_bootstrap(BootstrapToken),
        Role = case mnesia:all_keys(user) of [] -> admin; _ -> user end,
        User = #user{
            sub = <<"local:", Username/binary>>,
            name = Username,
            role = Role,
            created_at = Now,
            last_login = Now
        },
        ok = mnesia:write(User),
        ok = mnesia:write(#local_user{username = Username, password_hash = PasswordHash}),
        User
    end).

login_allowed(Key) ->
    Now = erlang:system_time(millisecond),
    case leveilleur_mnesia:read(login_attempt, Key) of
        {ok, #login_attempt{locked_until = LockedUntil}} when LockedUntil > Now ->
            {error, {locked, (LockedUntil - Now + 999) div 1000}};
        _ -> ok
    end.

record_login_result(Key, true) ->
    leveilleur_mnesia:delete(login_attempt, Key);
record_login_result(Key, false) ->
    Now = erlang:system_time(millisecond),
    leveilleur_mnesia:transaction(fun() ->
        Previous = case mnesia:read(login_attempt, Key, write) of
            [Attempt] -> Attempt;
            [] -> #login_attempt{key = Key, window_started = Now}
        end,
        Expired = Now - Previous#login_attempt.window_started >= 60000,
        WindowStarted = case Expired of
            true -> Now;
            false -> Previous#login_attempt.window_started
        end,
        Failures = case Expired of
            true -> 1;
            false -> Previous#login_attempt.failures + 1
        end,
        LockedUntil = case Failures >= 5 of
            true -> Now + 60000;
            false -> 0
        end,
        ok = mnesia:write(Previous#login_attempt{
            failures = Failures,
            window_started = WindowStarted,
            locked_until = LockedUntil
        }),
        ok
    end).

maybe_consume_bootstrap(undefined) -> ok;
maybe_consume_bootstrap(Token) ->
    case mnesia:read(settings, bootstrap_hash, write) of
        [#settings{value = Hash}] ->
            case leveilleur_util:verify_secret(Token, Hash) of
                true -> mnesia:delete(settings, bootstrap_hash, write);
                false -> mnesia:abort(invalid_token)
            end;
        [] -> mnesia:abort(invalid_token)
    end.
