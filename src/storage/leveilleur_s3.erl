-module(leveilleur_s3).

-include_lib("kernel/include/file.hrl").
-include_lib("erlcloud/include/erlcloud_aws.hrl").

-define(CHUNK_SIZE, 8388608).

-export([check/1, put_file/4, download/2, list/1, metadata/2, delete/2]).

check(Config) ->
    case request(get, "", [{"list-type", "2"}, {"max-keys", "1"}], <<>>, [], Config) of
        {ok, _, _} ->
            Key = prefixed_key(".connection-" ++ binary_to_list(leveilleur_util:id()), Config),
            case request(put, Key, [], <<"ok">>, [{"content-type", "text/plain"}], Config) of
                {ok, _, _} ->
                    case request(delete, Key, [], <<>>, [], Config) of
                        {ok, _, _} -> ok;
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error -> Error
            end;
        {error, _} = Error -> Error
    end.

put_file(Path, Key, Metadata, Config) ->
    case file:read_file_info(Path) of
        {ok, #file_info{size = Size}} ->
            case file_sha256(Path) of
                {ok, Sha256} ->
                    Headers = metadata_headers(Metadata#{sha256 => Sha256}),
                    case write_object(Path, Size, Key, Headers, Config) of
                        ok -> verify_upload(Key, Size, Sha256, Config);
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error -> Error
            end;
        {error, Reason} -> {error, {file, Reason}}
    end.

verify_upload(Key, Size, Sha256, Config) ->
    case metadata(Key, Config) of
        {ok, #{size := Size, sha256 := Sha256} = Remote} -> {ok, Remote};
        {ok, Remote} -> {error, {upload_verification_failed, Remote}};
        {error, _} = Error -> Error
    end.

write_object(Path, Size, Key, Headers, Config) when Size =< ?CHUNK_SIZE ->
    case file:read_file(Path) of
        {ok, Body} -> response_ok(request(put, Key, [], Body, Headers, Config));
        {error, Reason} -> {error, {file, Reason}}
    end;
write_object(Path, _Size, Key, Headers, Config) ->
    multipart_upload(Path, Key, Headers, Config).

multipart_upload(Path, Key, Headers, Config) ->
    case request(post, Key, [{"uploads", ""}], <<>>, Headers, Config) of
        {ok, _, Body} ->
            case xml_text("/*/UploadId", Body) of
                <<>> -> {error, {s3, missing_upload_id}};
                UploadId -> multipart_parts(Path, Key, UploadId, Config)
            end;
        {error, _} = Error -> Error
    end.

multipart_parts(Path, Key, UploadId, Config) ->
    case file:open(Path, [read, binary]) of
        {ok, Io} ->
            Result = try upload_parts(Io, Key, UploadId, 1, [], Config)
            after file:close(Io)
            end,
            case Result of
                {ok, Parts} -> complete_multipart(Key, UploadId, Parts, Config);
                {error, _} = Error ->
                    _ = abort_multipart(Key, UploadId, Config),
                    Error
            end;
        {error, Reason} -> {error, {file, Reason}}
    end.

upload_parts(Io, Key, UploadId, Number, Parts, Config) ->
    case file:read(Io, ?CHUNK_SIZE) of
        eof -> {ok, lists:reverse(Parts)};
        {ok, Body} ->
            Params = [{"partNumber", integer_to_list(Number)}, {"uploadId", UploadId}],
            case request(put, Key, Params, Body, [], Config) of
                {ok, Headers, _} ->
                    case proplists:get_value("etag", Headers) of
                        undefined -> {error, {s3, missing_etag}};
                        ETag -> upload_parts(Io, Key, UploadId, Number + 1, [{Number, ETag} | Parts], Config)
                    end;
                {error, _} = Error -> Error
            end;
        {error, Reason} -> {error, {file, Reason}}
    end.

complete_multipart(Key, UploadId, Parts, Config) ->
    Body = iolist_to_binary(xmerl:export_simple([
        {'CompleteMultipartUpload', [
            {'Part', [
                {'PartNumber', [integer_to_list(Number)]},
                {'ETag', [ETag]}
            ]} || {Number, ETag} <- Parts
        ]}
    ], xmerl_xml)),
    Params = [{"uploadId", UploadId}],
    case request(post, Key, Params, Body, [{"content-type", "application/xml"}], Config) of
        {ok, _, ResponseBody} ->
            case xml_text("/Error/Code", ResponseBody) of
                <<>> -> ok;
                Code -> {error, {s3, binary_to_list(Code)}}
            end;
        {error, _} = Error ->
            _ = abort_multipart(Key, UploadId, Config),
            Error
    end.

abort_multipart(Key, UploadId, Config) ->
    response_ok(request(delete, Key, [{"uploadId", UploadId}], <<>>, [], Config)).

download(Key, Config) ->
    case metadata(Key, Config) of
        {ok, #{size := Size, sha256 := Expected} = Remote} when Size > 0, byte_size(Expected) =:= 64 ->
            download_to_file(Key, Size, string:lowercase(Expected), Remote, Config);
        {ok, #{size := 0}} -> {error, {invalid_backup, empty}};
        {ok, _} -> {error, {invalid_backup, missing_checksum}};
        {error, _} = Error -> Error
    end.

download_to_file(Key, Size, Expected, Remote, Config) ->
    BackupDir = filename:join(leveilleur_util:data_dir(), "backups"),
    Name = "leveilleur-restore-" ++ binary_to_list(leveilleur_util:id()) ++ ".tar.gz",
    Destination = filename:join(BackupDir, Name),
    Temporary = Destination ++ ".tmp",
    ok = filelib:ensure_dir(Destination),
    case file:open(Temporary, [write, exclusive, binary]) of
        {ok, Io} ->
            Result = try
                case download_ranges(Io, Key, Size, 0, crypto:hash_init(sha256), Config) of
                    {ok, Actual} ->
                        case file:sync(Io) of
                            ok -> {ok, Actual};
                            {error, Reason} -> {error, {sync, Reason}}
                        end;
                    {error, _} = Error -> Error
                end
            after file:close(Io)
            end,
            finish_download(Result, Temporary, Destination, Expected, Remote);
        {error, Reason} -> {error, {file, Reason}}
    end.

download_ranges(_Io, _Key, Size, Size, Hash, _Config) ->
    {ok, string:lowercase(binary:encode_hex(crypto:hash_final(Hash)))};
download_ranges(Io, Key, Size, Offset, Hash0, Config) ->
    Last = min(Offset + ?CHUNK_SIZE, Size) - 1,
    Range = lists:flatten(io_lib:format("bytes=~b-~b", [Offset, Last])),
    case request(get, Key, [], <<>>, [{"range", Range}], Config) of
        {ok, _, Body} when byte_size(Body) =:= Last - Offset + 1 ->
            case file:write(Io, Body) of
                ok -> download_ranges(Io, Key, Size, Last + 1, crypto:hash_update(Hash0, Body), Config);
                {error, Reason} -> {error, {file, Reason}}
            end;
        {ok, _, Body} -> {error, {download_size_mismatch, byte_size(Body)}};
        {error, _} = Error -> Error
    end.

finish_download({ok, Expected}, Temporary, Destination, Expected, Remote) ->
    case file:rename(Temporary, Destination) of
        ok -> {ok, Remote#{path => Destination}};
        {error, Reason} ->
            _ = file:delete(Temporary),
            {error, {rename, Reason}}
    end;
finish_download({ok, Actual}, Temporary, _Destination, _Expected, _Remote) ->
    _ = file:delete(Temporary),
    {error, {checksum_mismatch, Actual}};
finish_download({error, _} = Error, Temporary, _Destination, _Expected, _Remote) ->
    _ = file:delete(Temporary),
    Error.

metadata(Key, Config) ->
    case request(head, Key, [], <<>>, [], Config) of
        {ok, Headers, _} ->
            {ok, #{
                key => leveilleur_util:binary(Key),
                size => integer_header("content-length", Headers),
                sha256 => binary_header("x-amz-meta-sha256", Headers),
                application_version => binary_header("x-amz-meta-application-version", Headers),
                created_at => binary_header("x-amz-meta-created-at", Headers),
                last_modified => binary_header("last-modified", Headers),
                etag => binary_header("etag", Headers)
            }};
        {error, _} = Error -> Error
    end.

list(Config) ->
    list_pages(undefined, [], Config).

list_pages(Token, Acc, Config) ->
    Base = [
        {"list-type", "2"},
        {"prefix", prefixed_key("", Config)},
        {"max-keys", "1000"}
    ],
    Params = case Token of
        undefined -> Base;
        _ -> [{"continuation-token", Token} | Base]
    end,
    case request(get, "", Params, <<>>, [], Config) of
        {ok, _, Body} ->
            case parse_list(Body, Acc) of
                {ok, Objects, true, Next} when Next =/= <<>> ->
                    case binary_to_list(Next) of
                        Token -> {error, {s3, invalid_pagination}};
                        NextToken -> list_pages(NextToken, Objects, Config)
                    end;
                {ok, _Objects, true, _} -> {error, {s3, invalid_pagination}};
                {ok, Objects, false, _} ->
                    {ok, lists:sort(fun(A, B) ->
                        {maps:get(last_modified_ms, A), maps:get(key, A)} >=
                            {maps:get(last_modified_ms, B), maps:get(key, B)}
                    end, Objects)};
                {error, _} = Error -> Error
            end;
        {error, _} = Error -> Error
    end.

parse_list(Body, Acc) ->
    try
        {Doc, _} = xmerl_scan:string(binary_to_list(Body), [{quiet, true}]),
        Nodes = xmerl_xpath:string("/*/Contents", Doc),
        Objects = lists:foldl(fun(Node, Objects) ->
            Key = xml_text("Key", Node),
            case is_backup_key(Key) of
                true -> [list_object(Key, Node) | Objects];
                false -> Objects
            end
        end, Acc, Nodes),
        Truncated = xml_text("/*/IsTruncated", Doc) =:= <<"true">>,
        {ok, Objects, Truncated, xml_text("/*/NextContinuationToken", Doc)}
    catch
        _:_ -> {error, {s3, invalid_list_response}}
    end.

list_object(Key, Node) ->
    Modified = xml_text("LastModified", Node),
    #{
        key => Key,
        size => leveilleur_util:integer(xml_text("Size", Node), 0),
        last_modified_ms => rfc3339_ms(Modified),
        last_modified => leveilleur_util:iso8601(rfc3339_ms(Modified))
    }.

rfc3339_ms(Value) ->
    try calendar:rfc3339_to_system_time(binary_to_list(Value)) * 1000
    catch _:_ -> 0
    end.

is_backup_key(Key) ->
    Name = filename:basename(binary_to_list(Key)),
    lists:prefix("leveilleur-backup-", Name) andalso lists:suffix(".tar.gz", Name).

delete(Key, Config) ->
    response_ok(request(delete, Key, [], <<>>, [], Config)).

request(Method, Key, Params, Body, Headers, Config) ->
    try
        State = request_state(Config),
        {Path, Host, Port, Scheme, Aws, Region} = request_target(Key, State),
        Signed = erlcloud_aws:sign_v4(
            Method,
            Path,
            Aws,
            [{"host", Host} | Headers],
            Body,
            Region,
            "s3",
            Params
        ),
        Query = case Params of
            [] -> "";
            _ -> "?" ++ erlcloud_http:make_query_string(Params)
        end,
        Url = Scheme ++ "://" ++ Host ++ Port ++ Path ++ Query,
        HttpOptions = [
            {timeout, 300000},
            {connect_timeout, 10000},
            {autoredirect, false},
            {ssl, leveilleur_probe:ssl_options()}
        ],
        Request = case Method of
            get -> {Url, Signed};
            head -> {Url, Signed};
            delete -> {Url, Signed};
            _ ->
                ContentType = proplists:get_value("content-type", Signed, "application/octet-stream"),
                {Url, lists:keydelete("content-type", 1, Signed), ContentType, Body}
        end,
        case httpc:request(Method, Request, HttpOptions, [{body_format, binary}]) of
            {ok, {{_, Status, _}, ResponseHeaders, ResponseBody}} when Status >= 200, Status < 300 ->
                {ok, normalize_headers(ResponseHeaders), ResponseBody};
            {ok, {{_, Status, StatusLine}, _, _}} -> {error, {s3, Status, StatusLine}};
            {error, Reason} -> {error, {s3_network, Reason}}
        end
    catch
        Class:CaughtReason -> {error, {s3_client, Class, CaughtReason}}
    end.

request_state(Config) ->
    Uri = uri_string:parse(binary_to_list(maps:get(endpoint, Config))),
    Scheme = maps:get(scheme, Uri),
    Host = maps:get(host, Uri),
    Port = maps:get(port, Uri, default_port(Scheme)),
    AccessKey = binary_to_list(maps:get(access_key_id, Config)),
    SecretKey = binary_to_list(maps:get(secret_access_key, Config)),
    Aws0 = erlcloud_s3:new(AccessKey, SecretKey, Host, Port),
    Aws = Aws0#aws_config{
        s3_scheme = Scheme ++ "://",
        security_token = optional_string(maps:get(session_token, Config)),
        s3_bucket_access_method = case maps:get(path_style, Config) of
            true -> path;
            false -> vhost
        end
    },
    #{
        scheme => Scheme,
        host => Host,
        port => Port,
        aws => Aws,
        region => binary_to_list(maps:get(region, Config)),
        bucket => binary_to_list(maps:get(bucket, Config)),
        prefix => binary_to_list(maps:get(prefix, Config)),
        path_style => maps:get(path_style, Config)
    }.

request_target(Key, State) ->
    #{host := Host, bucket := Bucket, path_style := PathStyle} = State,
    Escaped = erlcloud_http:url_encode_loose(Key),
    {Path, TargetHost} = case PathStyle of
        true -> {"/" ++ Bucket ++ "/" ++ Escaped, Host};
        false -> {"/" ++ Escaped, Bucket ++ "." ++ Host}
    end,
    Scheme = maps:get(scheme, State),
    Port = case maps:get(port, State) of
        80 when Scheme =:= "http" -> "";
        443 when Scheme =:= "https" -> "";
        Value -> ":" ++ integer_to_list(Value)
    end,
    {Path, host_header(TargetHost), Port, Scheme, maps:get(aws, State), maps:get(region, State)}.

host_header(Host) ->
    case lists:member($:, Host) of
        true -> "[" ++ Host ++ "]";
        false -> Host
    end.

default_port("https") -> 443;
default_port(_) -> 80.

optional_string(<<>>) -> undefined;
optional_string(Value) -> binary_to_list(Value).

prefixed_key(Key, Config) ->
    Prefix = binary_to_list(maps:get(prefix, Config)),
    case {Prefix, Key} of
        {"", _} -> Key;
        {_, ""} -> Prefix ++ "/";
        _ -> Prefix ++ "/" ++ Key
    end.

metadata_headers(Metadata) ->
    [{"content-type", "application/gzip"} | maps:fold(fun(Key, Value, Acc) ->
        BinaryKey = binary:replace(leveilleur_util:binary(Key), <<"_">>, <<"-">>, [global]),
        Name = "x-amz-meta-" ++ binary_to_list(string:lowercase(BinaryKey)),
        [{Name, binary_to_list(leveilleur_util:binary(Value))} | Acc]
    end, [], Metadata)].

normalize_headers(Headers) ->
    [{string:lowercase(Name), Value} || {Name, Value} <- Headers].

integer_header(Name, Headers) ->
    leveilleur_util:integer(proplists:get_value(Name, Headers, "0"), 0).

binary_header(Name, Headers) ->
    leveilleur_util:binary(proplists:get_value(Name, Headers, "")).

xml_text(Path, Doc) when is_tuple(Doc) ->
    leveilleur_util:binary(erlcloud_xml:get_text(Path, Doc));
xml_text(Path, Body) when is_binary(Body) ->
    try
        {Doc, _} = xmerl_scan:string(binary_to_list(Body), [{quiet, true}]),
        xml_text(Path, Doc)
    catch
        _:_ -> <<>>
    end.

response_ok({ok, _, _}) -> ok;
response_ok({error, _} = Error) -> Error.

file_sha256(Path) ->
    case file:open(Path, [read, binary]) of
        {ok, Io} ->
            try hash_file(Io, crypto:hash_init(sha256))
            after file:close(Io)
            end;
        {error, Reason} -> {error, {file, Reason}}
    end.

hash_file(Io, Hash0) ->
    case file:read(Io, ?CHUNK_SIZE) of
        eof -> {ok, string:lowercase(binary:encode_hex(crypto:hash_final(Hash0)))};
        {ok, Data} -> hash_file(Io, crypto:hash_update(Hash0, Data));
        {error, Reason} -> {error, {file, Reason}}
    end.
