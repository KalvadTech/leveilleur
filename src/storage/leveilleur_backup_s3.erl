-module(leveilleur_backup_s3).

-export([create/0, list/0, download/1, test/0]).

create() ->
    case leveilleur_backup_config:connection() of
        {ok, Config} -> create(Config);
        {error, _} = Error -> Error
    end.

create(Config) ->
    case leveilleur_backup:create() of
        {ok, Path} ->
            Key = object_key(filename:basename(Path), Config),
            Metadata = #{
                created_at => leveilleur_util:iso8601(erlang:system_time(millisecond)),
                application_version => application_version()
            },
            case leveilleur_s3:put_file(Path, Key, Metadata, Config) of
                {ok, Remote} ->
                    _ = file:delete(Path),
                    case prune(Config, Key) of
                        ok -> ok;
                        {error, Reason} -> logger:error("S3 backup retention failed: ~0tp", [Reason])
                    end,
                    {ok, decorate(Remote, Config)};
                {error, _} = Error -> Error
            end;
        {error, _} = Error -> Error
    end.

list() ->
    case leveilleur_backup_config:connection() of
        {ok, Config} ->
            case leveilleur_s3:list(Config) of
                {ok, Objects} -> add_metadata(Objects, Config, []);
                {error, _} = Error -> Error
            end;
        {error, _} = Error -> Error
    end.

add_metadata([], _Config, Acc) -> {ok, lists:reverse(Acc)};
add_metadata([Object | Rest], Config, Acc) ->
    Key = binary_to_list(maps:get(key, Object)),
    case leveilleur_s3:metadata(Key, Config) of
        {ok, Metadata} ->
            CreatedAt = case maps:get(created_at, Metadata) of
                <<>> -> maps:get(last_modified, Object);
                Value -> Value
            end,
            Remote = maps:merge(Object, Metadata),
            Decorated = decorate(Remote#{created_at => CreatedAt}, Config),
            add_metadata(Rest, Config, [Decorated | Acc]);
        {error, _} = Error -> Error
    end.

download(KeyInput) ->
    case leveilleur_backup_config:connection() of
        {ok, Config} ->
            Key = leveilleur_util:binary(KeyInput),
            case valid_key(Key, Config) of
                true -> leveilleur_s3:download(binary_to_list(Key), Config);
                false -> {error, {invalid_backup, key}}
            end;
        {error, _} = Error -> Error
    end.

test() ->
    case leveilleur_backup_config:connection() of
        {ok, Config} -> leveilleur_s3:check(Config);
        {error, _} = Error -> Error
    end.

prune(Config, KeepKey) ->
    RetentionMs = maps:get(retention_days, Config) * 86400000,
    Cutoff = erlang:system_time(millisecond) - RetentionMs,
    case leveilleur_s3:list(Config) of
        {ok, Objects} ->
            Expired = [binary_to_list(maps:get(key, Object)) || Object <- Objects,
                maps:get(last_modified_ms, Object) > 0,
                maps:get(last_modified_ms, Object) < Cutoff,
                maps:get(key, Object) =/= leveilleur_util:binary(KeepKey)],
            delete_expired(Expired, Config);
        {error, _} = Error -> Error
    end.

delete_expired([], _Config) -> ok;
delete_expired([Key | Rest], Config) ->
    case leveilleur_s3:delete(Key, Config) of
        ok -> delete_expired(Rest, Config);
        {error, _} = Error -> Error
    end.

object_key(Name, Config) ->
    case maps:get(prefix, Config) of
        <<>> -> Name;
        Prefix -> binary_to_list(<<Prefix/binary, "/", (leveilleur_util:binary(Name))/binary>>)
    end.

decorate(Remote, Config) ->
    Key = maps:get(key, Remote),
    Remote#{
        uri => <<"s3://", (maps:get(bucket, Config))/binary, "/", Key/binary>>,
        name => leveilleur_util:binary(filename:basename(binary_to_list(Key)))
    }.

valid_key(Key, Config) ->
    Expected = leveilleur_util:binary(object_key("leveilleur-backup-", Config)),
    Size = byte_size(Expected),
    case Key of
        <<Expected:Size/binary, _/binary>> ->
            lists:suffix(".tar.gz", binary_to_list(Key)) andalso
                not lists:member("..", filename:split(binary_to_list(Key))) andalso
                binary:match(Key, <<"\\">>) =:= nomatch;
        _ -> false
    end.

application_version() ->
    case application:get_key(leveilleur, vsn) of
        {ok, Version} -> leveilleur_util:binary(Version);
        undefined -> <<"0.1.0">>
    end.
