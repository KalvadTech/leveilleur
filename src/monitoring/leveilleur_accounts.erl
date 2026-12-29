-module(leveilleur_accounts).

-include("leveilleur.hrl").

-export([
    status_summary/0,
    active_incidents/0,
    settings/0,
    update_setting/2,
    bootstrap_oidc/2,
    list_users/0,
    create_local_user/2,
    update_user_role/2,
    list_api_keys/0,
    create_api_key/2,
    delete_api_key/1
]).

status_summary() ->
    Monitors = [leveilleur_dto:monitor(M) || M <- leveilleur_monitors:list_monitors()],
    Counts = lists:foldl(fun(M, Acc) ->
        Status = maps:get(<<"status">>, M),
        maps:update_with(Status, fun(N) -> N + 1 end, 1, Acc)
    end, #{<<"down">> => 0, <<"warn">> => 0, <<"up">> => 0, <<"pending">> => 0, <<"paused">> => 0}, Monitors),
    Issues = [M || M <- Monitors, lists:member(maps:get(<<"status">>, M), [<<"down">>, <<"warn">>])],
    Overall = case maps:get(<<"down">>, Counts, 0) of
        N when N > 0 -> down;
        _ -> case maps:get(<<"warn">>, Counts, 0) of
            W when W > 0 -> warn;
            _ -> up
        end
    end,
    #{
        <<"status">> => leveilleur_util:binary(Overall),
        <<"counts">> => Counts,
        <<"monitors">> => Monitors,
        <<"issues">> => Issues,
        <<"generated_at">> => leveilleur_util:iso8601(erlang:system_time(millisecond))
    }.

active_incidents() -> maps:get(<<"issues">>, status_summary()).

settings() ->
    #{
        oidc => leveilleur_store:setting(oidc, #{}),
        smtp_defaults => leveilleur_store:setting(smtp_defaults, #{}),
        sentry => leveilleur_store:setting(sentry, #{}),
        backup => leveilleur_backup_config:current(),
        wallboard_public => leveilleur_store:setting(wallboard_public, false),
        public_url => leveilleur_store:setting(public_url, <<>>),
        retention_hours => leveilleur_store:setting(retention_hours, 24),
        history_retention_days => leveilleur_store:setting(history_retention_days, 365)
    }.

update_setting(public_url, Value) ->
    attempt(fun() ->
        Url = leveilleur_validate:public_url(Value),
        ok = leveilleur_store:put_setting(public_url, Url),
        ok = notify_change(),
        {ok, Url}
    end);
update_setting(sentry, Value) when is_map(Value) ->
    attempt(fun() ->
        Previous = leveilleur_store:setting(sentry, #{}),
        Dsn = keep_secret(dsn, Value, Previous),
        Environment = required_binary(environment, Value, Previous),
        Release = string:trim(optional_binary(leveilleur_util:get(release, Value, maps:get(release, Previous, <<>>)))),
        Enabled = leveilleur_util:boolean(leveilleur_util:get(enabled, Value, maps:get(enabled, Previous, true))),
        case Dsn =:= <<>> orelse leveilleur_sentry:validate_dsn(Dsn) =:= ok of
            true -> ok;
            false -> erlang:throw({invalid, <<"dsn">>, <<"must be empty or a valid Sentry DSN">>})
        end,
        Config = #{dsn => Dsn, environment => Environment, release => Release, enabled => Enabled},
        ok = leveilleur_store:put_setting(sentry, Config),
        ok = leveilleur_sentry:reload(),
        ok = notify_change(),
        {ok, leveilleur_dto:settings(#{sentry => Config})}
    end);
update_setting(oidc, Value) when is_map(Value) ->
    attempt(fun() ->
        Config = normalize_oidc(Value),
        ok = leveilleur_store:put_setting(oidc, Config),
        ok = leveilleur_store:delete(settings, bootstrap_hash),
        ok = leveilleur_oidc:reload(),
        ok = notify_change(),
        {ok, leveilleur_dto:settings(#{oidc => Config})}
    end);
update_setting(smtp_defaults, Value) when is_map(Value) ->
    attempt(fun() ->
        Previous = leveilleur_store:setting(smtp_defaults, #{}),
        Config = normalize_smtp(Value, Previous),
        _ = leveilleur_validate:ca_file(maps:get(tls_ca_file, Config, <<>>)),
        ok = leveilleur_store:put_setting(smtp_defaults, Config),
        ok = notify_change(),
        {ok, leveilleur_dto:settings(#{smtp_defaults => Config})}
    end);
update_setting(backup, Value) ->
    case leveilleur_backup_config:update(Value) of
        {ok, Config} ->
            ok = notify_change(),
            {ok, leveilleur_dto:settings(#{backup => Config})};
        {error, _} = Error -> Error
    end;
update_setting(wallboard_public, Value) ->
    Boolean = leveilleur_util:boolean(Value),
    ok = leveilleur_store:put_setting(wallboard_public, Boolean),
    ok = notify_change(),
    {ok, Boolean};
update_setting(retention_hours, Value) ->
    Hours = leveilleur_util:integer(Value, 0),
    case Hours >= 24 andalso Hours =< 8760 of
        true ->
            ok = leveilleur_store:put_setting(retention_hours, Hours),
            {ok, Hours};
        false -> {error, {invalid, <<"retention_hours">>, <<"must be between 24 and 8760">>}}
    end;
update_setting(history_retention_days, Value) ->
    Days = leveilleur_util:integer(Value, -1),
    case Days >= 1 andalso Days =< 36500 of
        true ->
            ok = leveilleur_store:put_setting(history_retention_days, Days),
            {ok, Days};
        false -> {error, {invalid, <<"history_retention_days">>, <<"must be between 1 and 36500">>}}
    end;
update_setting(_, _) -> {error, {invalid, <<"setting">>, <<"unknown setting">>}}.

bootstrap_oidc(Token, Input) ->
    attempt(fun() ->
        Config = normalize_oidc(Input),
        case leveilleur_store:transaction(fun() -> consume_bootstrap(Token, Config) end) of
            {ok, SavedConfig} ->
                ok = leveilleur_oidc:reload(),
                {ok, SavedConfig};
            {error, Reason} -> {error, Reason}
        end
    end).

consume_bootstrap(Token, Config) ->
    case mnesia:read(settings, bootstrap_hash, write) of
        [#settings{value = Hash}] -> consume_bootstrap_hash(Token, Hash, Config);
        [] -> mnesia:abort(invalid_token)
    end.

consume_bootstrap_hash(Token, Hash, Config) ->
    case leveilleur_util:verify_secret(Token, Hash) of
        true ->
            ok = mnesia:write(#settings{key = oidc, value = Config}),
            ok = mnesia:delete(settings, bootstrap_hash, write),
            Config;
        false -> mnesia:abort(invalid_token)
    end.

list_users() ->
    lists:sort(fun(A, B) -> A#user.created_at =< B#user.created_at end, leveilleur_store:all(user)).

create_local_user(Username, Password) ->
    case leveilleur_local_auth:create(Username, Password) of
        {ok, User} ->
            ok = notify_change(),
            {ok, User};
        {error, Reason} -> {error, Reason}
    end.

update_user_role(Sub, RoleInput) ->
    attempt(fun() ->
        Role = case RoleInput of
            admin -> admin;
            user -> user;
            <<"admin">> -> admin;
            <<"user">> -> user;
            _ -> erlang:throw({invalid, <<"role">>, <<"use admin or user">>})
        end,
        case leveilleur_store:read(user, Sub) of
            {ok, #user{role = admin} = Existing} when Role =:= user ->
                Admins = [U || U <- list_users(), U#user.role =:= admin],
                case Admins of
                    [_, _ | _] ->
                        Updated = Existing#user{role = user, role_source = manual},
                        ok = leveilleur_store:write(Updated),
                        ok = notify_change(),
                        arizona_pubsub:broadcast(leveilleur_auth, {role_changed, Sub}),
                        {ok, Updated};
                    _ -> {error, {in_use, <<"the last admin cannot be demoted">>}}
                end;
            {ok, Existing} ->
                Updated = Existing#user{role = Role, role_source = manual},
                ok = leveilleur_store:write(Updated),
                ok = notify_change(),
                arizona_pubsub:broadcast(leveilleur_auth, {role_changed, Sub}),
                {ok, Updated};
            {error, not_found} -> {error, not_found}
        end
    end).

list_api_keys() -> leveilleur_store:all(api_key).

create_api_key(Name, Scopes) ->
    attempt(fun() ->
        ValidName = case is_binary(Name) andalso byte_size(string:trim(Name)) > 0 of
            true -> string:trim(Name);
            false -> erlang:throw({invalid, <<"name">>, <<"is required">>})
        end,
        ValidScopes = leveilleur_validate:scopes(Scopes),
        {ok, Key, Token} = leveilleur_store:create_api_key(ValidName, ValidScopes),
        {ok, Key, Token}
    end).

delete_api_key(Id) ->
    case leveilleur_store:read(api_key, Id) of
        {ok, _} ->
            ok = leveilleur_store:delete(api_key, Id),
            ok = notify_change(),
            ok;
        {error, not_found} -> {error, not_found}
    end.

required_binary(Key, Input, Previous) ->
    Value = leveilleur_util:get(Key, Input, maps:get(Key, Previous, undefined)),
    case is_binary(Value) andalso byte_size(string:trim(Value)) > 0 of
        true -> Value;
        false -> erlang:throw({invalid, leveilleur_util:binary(Key), <<"is required">>})
    end.

keep_secret(Key, Input, Previous) ->
    case leveilleur_util:get(Key, Input, undefined) of
        undefined -> maps:get(Key, Previous, <<>>);
        <<"********">> -> maps:get(Key, Previous, <<>>);
        Value -> Value
    end.

normalize_oidc(Input) ->
    Previous = leveilleur_store:setting(oidc, #{}),
    Issuer = leveilleur_validate:url(required_binary(issuer, Input, Previous), <<"issuer">>),
    ClientId = required_binary(client_id, Input, Previous),
    ClientSecret = keep_secret(client_secret, Input, Previous),
    Name = case leveilleur_util:get(name, Input, maps:get(name, Previous, <<>>)) of
        undefined -> <<>>;
        NameValue when is_binary(NameValue) ->
            Trimmed = string:trim(NameValue),
            case string:length(Trimmed) =< 64 of
                true -> Trimmed;
                false -> erlang:throw({invalid, <<"name">>, <<"must be 64 characters or fewer">>})
            end;
        _ -> erlang:throw({invalid, <<"name">>, <<"must be text">>})
    end,
    RedirectUri = optional_binary(leveilleur_util:get(redirect_uri, Input, maps:get(redirect_uri, Previous, <<>>))),
    AdminGroup = case leveilleur_util:get(admin_group, Input, maps:get(admin_group, Previous, <<>>)) of
        undefined -> <<>>;
        Value when is_binary(Value) -> string:trim(Value);
        _ -> erlang:throw({invalid, <<"admin_group">>, <<"must be text">>})
    end,
    Scopes = case leveilleur_util:get(scopes, Input, maps:get(scopes, Previous, [<<"openid">>, <<"profile">>, <<"email">>])) of
        List when is_list(List) -> [scope_value(S) || S <- List];
        Binary when is_binary(Binary) -> binary:split(Binary, <<" ">>, [global, trim_all]);
        _ -> erlang:throw({invalid, <<"scopes">>, <<"must be a space-separated list">>})
    end,
    #{
        name => Name,
        issuer => Issuer,
        client_id => ClientId,
        client_secret => ClientSecret,
        redirect_uri => RedirectUri,
        admin_group => AdminGroup,
        scopes => Scopes
    }.

normalize_smtp(Input, Previous) ->
    maps:fold(fun(Key, Value, Acc) ->
        case smtp_key(Key) of
            undefined -> Acc;
            password when Value =:= <<"********">> -> Acc;
            Atom -> Acc#{Atom => Value}
        end
    end, Previous, Input).

smtp_key(<<"relay">>) -> relay;
smtp_key(relay) -> relay;
smtp_key(<<"port">>) -> port;
smtp_key(port) -> port;
smtp_key(<<"from">>) -> from;
smtp_key(from) -> from;
smtp_key(<<"to">>) -> to;
smtp_key(to) -> to;
smtp_key(<<"username">>) -> username;
smtp_key(username) -> username;
smtp_key(<<"password">>) -> password;
smtp_key(password) -> password;
smtp_key(<<"tls">>) -> tls;
smtp_key(tls) -> tls;
smtp_key(<<"ssl">>) -> ssl;
smtp_key(ssl) -> ssl;
smtp_key(<<"tls_hostname">>) -> tls_hostname;
smtp_key(tls_hostname) -> tls_hostname;
smtp_key(<<"tls_ca_file">>) -> tls_ca_file;
smtp_key(tls_ca_file) -> tls_ca_file;
smtp_key(_) -> undefined.

scope_value(Value) when is_binary(Value) -> Value;
scope_value(Value) when is_atom(Value) -> leveilleur_util:binary(Value);
scope_value(_) -> erlang:throw({invalid, <<"scopes">>, <<"must be a space-separated list">>}).

optional_binary(Value) when is_binary(Value) -> Value;
optional_binary(Value) -> leveilleur_util:binary(Value).

attempt(Fun) ->
    try
        Fun()
    catch
        throw:{invalid, Field, Message} -> {error, {invalid, Field, Message}}
    end.
notify_change() ->
    leveilleur_scheduler:sync(),
    arizona_pubsub:broadcast(leveilleur_config, config_changed),
    ok.
