-module(leveilleur_sessions).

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
    {maintenance_window, set, record_info(fields, maintenance_window)},
    {api_key, set, record_info(fields, api_key)},
    {user, set, record_info(fields, user)},
    {local_user, set, record_info(fields, local_user)},
    {login_attempt, set, record_info(fields, login_attempt)},
    {session, set, record_info(fields, session)},
    {oidc_request, set, record_info(fields, oidc_request)}
]).

-export([
    create_session/1,
    session/1,
    delete_session/1,
    new_oidc_request/1,
    consume_oidc_request/1
]).

create_session(Claims) ->
    Token = leveilleur_util:token(32),
    Csrf = leveilleur_util:token(24),
    ExpiresAt = erlang:system_time(millisecond) + 7 * 24 * 60 * 60 * 1000,
    Session = #session{
        id = leveilleur_util:hash_token(Token),
        claims = Claims,
        csrf = Csrf,
        expires_at = ExpiresAt
    },
    ok = leveilleur_mnesia:write(Session),
    {ok, Token, Csrf, ExpiresAt}.

session(Token) ->
    Id = leveilleur_util:hash_token(Token),
    case leveilleur_mnesia:read(session, Id) of
        {ok, #session{expires_at = ExpiresAt} = Session} ->
            case ExpiresAt > erlang:system_time(millisecond) of
                true -> {ok, Session};
                false ->
                    _ = leveilleur_mnesia:delete(session, Id),
                    {error, unauthorized}
            end;
        {error, not_found} -> {error, unauthorized}
    end.

delete_session(Token) ->
    leveilleur_mnesia:delete(session, leveilleur_util:hash_token(Token)).

new_oidc_request(Next) ->
    State = leveilleur_util:token(24),
    Request = #oidc_request{
        state = State,
        nonce = leveilleur_util:token(24),
        verifier = leveilleur_util:token(48),
        next = safe_next(Next),
        expires_at = erlang:system_time(millisecond) + 600000
    },
    ok = leveilleur_mnesia:write(Request),
    {ok, Request}.

consume_oidc_request(State) ->
    leveilleur_mnesia:transaction(fun() ->
        case mnesia:read(oidc_request, State, write) of
            [#oidc_request{expires_at = ExpiresAt} = Request] ->
                ok = mnesia:delete(oidc_request, State, write),
                case ExpiresAt > erlang:system_time(millisecond) of
                    true -> Request;
                    false -> mnesia:abort(expired_state)
                end;
            [] -> mnesia:abort(invalid_state)
        end
    end).

safe_next(<<"/", Rest/binary>> = Next) ->
    case Rest of
        <<"/", _/binary>> -> <<"/">>;
        _ -> Next
    end;
safe_next(_) -> <<"/">>.
