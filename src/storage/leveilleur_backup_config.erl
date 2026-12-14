-module(leveilleur_backup_config).

-export([default/0, current/0, connection/0, update/1]).

default() ->
    #{
        endpoint => <<>>,
        region => <<"us-east-1">>,
        bucket => <<>>,
        prefix => <<"leveilleur">>,
        access_key_id => <<>>,
        secret_access_key => <<>>,
        session_token => <<>>,
        path_style => false,
        schedule_enabled => false,
        cron => <<"0 2 * * *">>,
        retention_days => 30
    }.

current() ->
    maps:merge(default(), leveilleur_store:setting(backup, #{})).

connection() ->
    Config = current(),
    try
        ok = required(endpoint, Config),
        ok = required(region, Config),
        ok = required(bucket, Config),
        ok = required(access_key_id, Config),
        ok = required(secret_access_key, Config),
        {ok, Config}
    catch
        throw:{invalid, _, _} = Error -> {error, Error}
    end.

update(Input) when is_map(Input) ->
    try normalize(Input, current()) of
        Config ->
            ok = leveilleur_store:put_setting(backup, Config),
            ok = leveilleur_backup_worker:reload(),
            {ok, Config}
    catch
        throw:{invalid, _, _} = Error -> {error, Error}
    end;
update(_) ->
    {error, {invalid, <<"backup">>, <<"must be an object">>}}.

normalize(Input, Previous) ->
    Endpoint = endpoint(text(endpoint, Input, Previous)),
    Region = required_text(region, text(region, Input, Previous)),
    Bucket = bucket(text(bucket, Input, Previous)),
    Prefix = prefix(text(prefix, Input, Previous)),
    AccessKeyId = secret(access_key_id, Input, Previous),
    SecretAccessKey = secret(secret_access_key, Input, Previous),
    SessionToken = secret(session_token, Input, Previous),
    PathStyle = boolean(path_style, Input, Previous),
    Enabled = boolean(schedule_enabled, Input, Previous),
    Cron = cron(text(cron, Input, Previous)),
    Retention = retention_days(leveilleur_util:get(retention_days, Input, maps:get(retention_days, Previous))),
    Config = Previous#{
        endpoint => Endpoint,
        region => Region,
        bucket => Bucket,
        prefix => Prefix,
        access_key_id => AccessKeyId,
        secret_access_key => SecretAccessKey,
        session_token => SessionToken,
        path_style => PathStyle,
        schedule_enabled => Enabled,
        cron => Cron,
        retention_days => Retention
    },
    case Enabled of
        true ->
            ok = required(endpoint, Config),
            ok = required(bucket, Config),
            ok = required(access_key_id, Config),
            ok = required(secret_access_key, Config);
        false -> ok
    end,
    Config.

text(Key, Input, Previous) ->
    case leveilleur_util:get(Key, Input, maps:get(Key, Previous)) of
        Value when is_binary(Value) -> string:trim(Value);
        Value when is_list(Value) -> string:trim(leveilleur_util:binary(Value));
        _ -> erlang:throw({invalid, leveilleur_util:binary(Key), <<"must be text">>})
    end.

required_text(Key, <<>>) ->
    erlang:throw({invalid, leveilleur_util:binary(Key), <<"is required">>});
required_text(_Key, Value) -> Value.

secret(Key, Input, Previous) ->
    case leveilleur_util:get(Key, Input, undefined) of
        undefined -> maps:get(Key, Previous);
        <<>> -> maps:get(Key, Previous);
        <<"********">> -> maps:get(Key, Previous);
        Value when is_binary(Value) -> Value;
        Value when is_list(Value) -> leveilleur_util:binary(Value);
        _ -> erlang:throw({invalid, leveilleur_util:binary(Key), <<"must be text">>})
    end.

boolean(Key, Input, Previous) ->
    leveilleur_util:boolean(leveilleur_util:get(Key, Input, maps:get(Key, Previous))).

retention_days(Value) ->
    case leveilleur_util:integer(Value, 0) of
        Days when Days >= 1, Days =< 3650 -> Days;
        _ -> erlang:throw({invalid, <<"retention_days">>, <<"must be between 1 and 3650">>})
    end.

cron(Value) ->
    Expression = required_text(cron, Value),
    case leveilleur_cron:parse(Expression) of
        {ok, _} -> Expression;
        {error, Message} -> erlang:throw({invalid, <<"cron">>, Message})
    end.

endpoint(<<>>) -> <<>>;
endpoint(Value) ->
    case uri_string:parse(binary_to_list(Value)) of
        #{scheme := Scheme, host := Host} = Uri when
            (Scheme =:= "https" orelse Scheme =:= "http") andalso Host =/= []
        ->
            Path = maps:get(path, Uri, ""),
            case Path =:= "" orelse Path =:= "/" of
                true -> ok;
                false -> erlang:throw({invalid, <<"endpoint">>, <<"must not include a path">>})
            end,
            case maps:is_key(userinfo, Uri) orelse maps:is_key(query, Uri) orelse maps:is_key(fragment, Uri) of
                false -> string:trim(Value, trailing, "/");
                true -> erlang:throw({invalid, <<"endpoint">>, <<"must contain only a scheme, host, and port">>})
            end;
        _ -> erlang:throw({invalid, <<"endpoint">>, <<"must be an HTTP or HTTPS URL">>})
    end.

bucket(<<>>) -> <<>>;
bucket(Value) ->
    case re:run(Value, <<"^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$">>, [{capture, none}]) of
        match -> Value;
        nomatch -> erlang:throw({invalid, <<"bucket">>, <<"must be a valid S3 bucket name">>})
    end.

prefix(<<>>) -> <<>>;
prefix(Value) ->
    Normalized = string:trim(Value, both, "/"),
    Parts = filename:split(binary_to_list(Normalized)),
    case lists:member("..", Parts) orelse binary:match(Normalized, <<"\\">>) =/= nomatch of
        true -> erlang:throw({invalid, <<"prefix">>, <<"must be a safe relative path">>});
        false -> Normalized
    end.

required(Key, Config) ->
    case maps:get(Key, Config) of
        <<>> -> erlang:throw({invalid, leveilleur_util:binary(Key), <<"is required">>});
        _ -> ok
    end.
