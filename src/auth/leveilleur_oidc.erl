-module(leveilleur_oidc).

-include("leveilleur.hrl").
-include_lib("oidcc/include/oidcc_token.hrl").
-include_lib("oidcc/include/oidcc_token_introspection.hrl").

-export([configured/0, reload/0, authorization_url/2, callback/3, validate_token/1, admin_group_member/1]).

configured() ->
    case leveilleur_store:setting(oidc, undefined) of
        #{issuer := _, client_id := _} -> true;
        _ -> false
    end.

reload() ->
    stop_provider(),
    case leveilleur_store:setting(oidc, undefined) of
        #{issuer := Issuer} when is_binary(Issuer) ->
            Config = #{issuer => Issuer, name => {local, leveilleur_oidc_provider}},
            case supervisor:start_child(leveilleur_oidc_sup, [Config]) of
                {ok, _Pid} -> ok;
                {error, Reason} -> {error, Reason}
            end;
        _ -> ok
    end.

authorization_url(Next, RedirectUri) ->
    case config() of
        {ok, Config} ->
            {ok, Request} = leveilleur_store:new_oidc_request(Next),
            Opts = #{
                redirect_uri => RedirectUri,
                state => Request#oidc_request.state,
                nonce => Request#oidc_request.nonce,
                pkce_verifier => Request#oidc_request.verifier,
                require_pkce => true,
                scopes => maps:get(scopes, Config, [<<"openid">>, <<"profile">>, <<"email">>])
            },
            case oidcc:create_redirect_url(
                leveilleur_oidc_provider,
                maps:get(client_id, Config),
                maps:get(client_secret, Config),
                Opts
            ) of
                {ok, Url} -> {ok, iolist_to_binary(Url)};
                {error, Reason} -> {error, Reason}
            end;
        error -> {error, oidc_not_configured}
    end.

callback(Code, State, RedirectUri) ->
    case leveilleur_store:consume_oidc_request(State) of
        {ok, Request} ->
            case config() of
                {ok, Config} ->
                    Opts = #{
                        redirect_uri => RedirectUri,
                        pkce_verifier => Request#oidc_request.verifier,
                        require_pkce => true,
                        nonce => Request#oidc_request.nonce
                    },
                    case oidcc:retrieve_token(
                        Code,
                        leveilleur_oidc_provider,
                        maps:get(client_id, Config),
                        maps:get(client_secret, Config),
                        Opts
                    ) of
                        {ok, #oidcc_token{id = #oidcc_token_id{claims = Claims}}} ->
                            {ok, #{claims => public_claims(Claims), next => Request#oidc_request.next}};
                        {ok, _TokenWithoutId} -> {error, missing_id_token};
                        {error, Reason} -> {error, Reason}
                    end;
                error -> {error, oidc_not_configured}
            end;
        {error, Reason} -> {error, Reason}
    end.

validate_token(Token) ->
    case config() of
        {ok, Config} ->
            ClientId = maps:get(client_id, Config),
            ClientSecret = maps:get(client_secret, Config),
            case oidcc:introspect_token(Token, leveilleur_oidc_provider, ClientId, ClientSecret, #{client_self_only => false}) of
                {ok, #oidcc_token_introspection{active = true} = Introspection} ->
                    Claims = maps:merge(Introspection#oidcc_token_introspection.extra, #{
                        <<"sub">> => Introspection#oidcc_token_introspection.sub,
                        <<"scope">> => Introspection#oidcc_token_introspection.scope
                    }),
                    {ok, Claims};
                {ok, #oidcc_token_introspection{active = false}} -> {error, unauthorized};
                {error, introspection_not_supported} -> userinfo(Token, ClientId, ClientSecret);
                {error, _} -> userinfo(Token, ClientId, ClientSecret)
            end;
        error -> {error, unauthorized}
    end.

userinfo(Token, ClientId, ClientSecret) ->
    case oidcc:retrieve_userinfo(Token, leveilleur_oidc_provider, ClientId, ClientSecret, #{expected_subject => any}) of
        {ok, Claims} -> {ok, Claims};
        {error, _} -> {error, unauthorized}
    end.

config() ->
    case leveilleur_store:setting(oidc, undefined) of
        #{issuer := _, client_id := _, client_secret := _} = Config ->
            case whereis(leveilleur_oidc_provider) of
                undefined ->
                    case reload() of
                        ok -> {ok, Config};
                        {error, _} -> error
                    end;
                _ -> {ok, Config}
            end;
        _ -> error
    end.

stop_provider() ->
    case whereis(leveilleur_oidc_provider) of
        undefined -> ok;
        Pid ->
            _ = supervisor:terminate_child(leveilleur_oidc_sup, Pid),
            ok
    end.

public_claims(Claims) ->
    maps:with([
        <<"sub">>,
        <<"email">>,
        <<"name">>,
        <<"picture">>,
        <<"preferred_username">>,
        <<"groups">>
    ], Claims).

admin_group_member(Claims) ->
    case leveilleur_store:setting(oidc, #{}) of
        #{admin_group := Group} when is_binary(Group), Group =/= <<>> ->
            case maps:get(<<"groups">>, Claims, []) of
                List when is_list(List) ->
                    lists:member(Group, [leveilleur_util:binary(G) || G <- List, is_binary(G) orelse is_list(G)]);
                _ -> false
            end;
        _ -> false
    end.
