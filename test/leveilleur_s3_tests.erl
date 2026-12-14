-module(leveilleur_s3_tests).

-include_lib("eunit/include/eunit.hrl").
-include("leveilleur.hrl").

-export([init/2]).

s3_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        fun(State) -> {"upload, list, and download", fun() -> round_trip(State) end} end,
        fun(State) -> {"multipart upload", fun() -> multipart(State) end} end,
        fun(State) -> {"checksum failure", fun() -> checksum_failure(State) end} end,
        fun(State) -> {"connection check", fun() -> connection_check(State) end} end,
        fun(State) ->
            {"application backup and restore",
                {timeout, 60, fun() -> application_round_trip(State) end}}
        end
    ]}.

round_trip(State) ->
    Config = config(State),
    Path = source_file("small", State),
    ok = file:write_file(Path, <<"archive contents">>),
    Metadata = #{created_at => <<"2026-12-14T02:00:00Z">>, application_version => <<"0.1.0">>},
    {ok, Uploaded} = leveilleur_s3:put_file(Path, object_key("small"), Metadata, Config),
    ?assertEqual(16, maps:get(size, Uploaded)),
    ?assertEqual(64, byte_size(maps:get(sha256, Uploaded))),
    {ok, Remote} = leveilleur_s3:metadata(object_key("small"), Config),
    ?assertEqual(<<"0.1.0">>, maps:get(application_version, Remote)),
    {ok, [Listed]} = leveilleur_s3:list(Config),
    ?assertEqual(leveilleur_util:binary(object_key("small")), maps:get(key, Listed)),
    {ok, Downloaded} = leveilleur_s3:download(object_key("small"), Config),
    ?assertEqual({ok, <<"archive contents">>}, file:read_file(maps:get(path, Downloaded))),
    ok = leveilleur_s3:delete(object_key("small"), Config),
    ?assertEqual({ok, []}, leveilleur_s3:list(Config)).

multipart(State) ->
    Config = config(State),
    Path = source_file("large", State),
    Body = binary:copy(<<"a">>, 8388608 + 123),
    ok = file:write_file(Path, Body),
    {ok, Uploaded} = leveilleur_s3:put_file(Path, object_key("large"), #{}, Config),
    ?assertEqual(byte_size(Body), maps:get(size, Uploaded)),
    {ok, Downloaded} = leveilleur_s3:download(object_key("large"), Config),
    ?assertEqual({ok, Body}, file:read_file(maps:get(path, Downloaded))).

checksum_failure(State) ->
    Config = config(State),
    Path = source_file("checksum", State),
    ok = file:write_file(Path, <<"archive">>),
    {ok, _} = leveilleur_s3:put_file(Path, object_key("checksum"), #{}, Config),
    Table = maps:get(table, State),
    Key = leveilleur_util:binary(object_key("checksum")),
    [{_, Object}] = ets:lookup(Table, {object, Key}),
    Headers = maps:get(headers, Object),
    Bad = Object#{headers => Headers#{<<"x-amz-meta-sha256">> => binary:copy(<<"0">>, 64)}},
    true = ets:insert(Table, {{object, Key}, Bad}),
    ?assertMatch(
        {error, {checksum_mismatch, _}}, leveilleur_s3:download(object_key("checksum"), Config)
    ).

connection_check(State) ->
    ?assertEqual(ok, leveilleur_s3:check(config(State))).

application_round_trip(State) ->
    true = os:putenv("PORT", integer_to_list(free_port())),
    {ok, _} = application:ensure_all_started(leveilleur),
    Config = config(State),
    {ok, _} = leveilleur_backup_config:update(Config#{
        schedule_enabled => true, cron => <<"* * * * *">>
    }),
    wait_next_run(50),
    {ok, _} = leveilleur_backup_config:update(Config#{schedule_enabled => false}),
    {ok, _} = leveilleur_service:create_project(#{
        <<"slug">> => <<"before">>, <<"name">> => <<"Before backup">>
    }),
    HistoryFile = filename:join([
        maps:get(data_dir, State), "history", "date=2026-12-01", "checks.parquet"
    ]),
    ok = filelib:ensure_dir(HistoryFile),
    ok = file:write_file(HistoryFile, <<"old parquet">>),
    wait_idle(300),
    {ok, accepted} = leveilleur_backup_worker:run_now(),
    Backup = wait_result(last_backup, 300),
    ?assertEqual(ok, maps:get(status, Backup)),
    Remote = maps:get(remote, Backup),
    Key = maps:get(key, Remote),
    {ok, _} = leveilleur_service:create_project(#{
        <<"slug">> => <<"after">>, <<"name">> => <<"After backup">>
    }),
    ok = file:write_file(HistoryFile, <<"new parquet">>),
    {ok, accepted} = leveilleur_backup_worker:restore(Key),
    Restore = wait_result(last_restore, 600),
    ?assertEqual(ok, maps:get(status, Restore)),
    ?assertMatch({ok, _}, leveilleur_store:read(project, <<"before">>)),
    ?assertEqual({error, not_found}, leveilleur_store:read(project, <<"after">>)),
    ?assertEqual({ok, <<"old parquet">>}, file:read_file(HistoryFile)),
    ?assertEqual(
        maps:get(endpoint, Config), maps:get(endpoint, leveilleur_backup_config:current())
    ),
    Port = ranch:get_port(leveilleur_http),
    {ok, {{_, 200, _}, _, _}} = httpc:request(
        "http://127.0.0.1:" ++ integer_to_list(Port) ++ "/healthz"
    ),
    SessionToken = <<"backup-session">>,
    Subject = <<"local:backup-admin">>,
    ok = mnesia:dirty_write(#user{
        sub = Subject, name = <<"Backup Admin">>, role = admin, created_at = 0
    }),
    ok = mnesia:dirty_write(#session{
        id = leveilleur_util:hash_token(SessionToken),
        claims = #{<<"sub">> => Subject, <<"name">> => <<"Backup Admin">>, <<"role">> => admin},
        csrf = <<"csrf">>,
        expires_at = erlang:system_time(millisecond) + 60000
    }),
    Url = "http://127.0.0.1:" ++ integer_to_list(Port) ++ "/admin/backups",
    {ok, {{_, 200, _}, _, Body}} = httpc:request(
        get, {Url, [{"cookie", "lv_session=backup-session"}]}, [], [{body_format, binary}]
    ),
    ?assertNotEqual(nomatch, binary:match(Body, <<"S3 storage">>)),
    ?assertNotEqual(nomatch, binary:match(Body, maps:get(name, Remote))).

free_port() ->
    {ok, Socket} = gen_tcp:listen(0, []),
    {ok, Port} = inet:port(Socket),
    ok = gen_tcp:close(Socket),
    Port.

wait_next_run(0) ->
    erlang:error(backup_schedule_timeout);
wait_next_run(Attempts) ->
    case maps:get(next_run, leveilleur_backup_worker:status()) of
        undefined ->
            timer:sleep(100),
            wait_next_run(Attempts - 1);
        NextRun when is_integer(NextRun) ->
            ok
    end.

wait_idle(0) ->
    erlang:error(backup_operation_timeout);
wait_idle(Attempts) ->
    case maps:get(operation, leveilleur_backup_worker:status()) of
        idle ->
            ok;
        _ ->
            timer:sleep(100),
            wait_idle(Attempts - 1)
    end.

wait_result(_Key, 0) ->
    erlang:error(backup_result_timeout);
wait_result(Key, Attempts) ->
    Status = leveilleur_backup_worker:status(),
    case {maps:get(operation, Status), maps:get(Key, Status)} of
        {idle, undefined} ->
            timer:sleep(100),
            wait_result(Key, Attempts - 1);
        {idle, Result} ->
            Result;
        _ ->
            timer:sleep(100),
            wait_result(Key, Attempts - 1)
    end.

init(Req0, Table) ->
    Headers = cowboy_req:headers(Req0),
    Authorization = maps:get(<<"authorization">>, Headers, <<>>),
    case binary:match(Authorization, <<"/garage/s3/aws4_request">>) of
        nomatch ->
            Req = cowboy_req:reply(403, #{}, <<"invalid signature region">>, Req0),
            {ok, Req, Table};
        _ ->
            route(Req0, Table)
    end.

route(Req, Table) ->
    Method = cowboy_req:method(Req),
    Path = cowboy_req:path(Req),
    Query = cowboy_req:parse_qs(Req),
    case Path of
        <<"/backups/">> -> list_bucket(Req, Table, Query);
        <<"/backups">> -> list_bucket(Req, Table, Query);
        <<"/backups/", Key/binary>> -> object_request(Method, Key, Query, Req, Table)
    end.

object_request(<<"POST">>, Key, Query, Req, Table) ->
    case lists:keyfind(<<"uploads">>, 1, Query) of
        false -> complete_multipart(Key, Query, Req, Table);
        _ -> start_multipart(Key, Req, Table)
    end;
object_request(<<"PUT">>, Key, Query, Req, Table) ->
    case {lists:keyfind(<<"uploadId">>, 1, Query), lists:keyfind(<<"partNumber">>, 1, Query)} of
        {{_, _}, {_, _}} -> upload_part(Key, Query, Req, Table);
        _ -> put_object(Key, Req, Table)
    end;
object_request(<<"HEAD">>, Key, _Query, Req, Table) ->
    get_object(Key, true, Req, Table);
object_request(<<"GET">>, Key, _Query, Req, Table) ->
    get_object(Key, false, Req, Table);
object_request(<<"DELETE">>, Key, Query, Req, Table) ->
    case lists:keyfind(<<"uploadId">>, 1, Query) of
        {_, UploadId} -> ets:delete(Table, {multipart, UploadId});
        false -> ets:delete(Table, {object, Key})
    end,
    reply(204, #{}, <<>>, Req, Table).

start_multipart(_Key, Req, Table) ->
    UploadId = integer_to_binary(erlang:unique_integer([positive])),
    true = ets:insert(
        Table, {{multipart, UploadId}, #{headers => metadata_headers(Req), parts => #{}}}
    ),
    Body = xml({'InitiateMultipartUploadResult', [{'UploadId', [binary_to_list(UploadId)]}]}),
    reply(200, #{<<"content-type">> => <<"application/xml">>}, Body, Req, Table).

upload_part(_Key, Query, Req0, Table) ->
    {_, UploadId} = lists:keyfind(<<"uploadId">>, 1, Query),
    {_, NumberBinary} = lists:keyfind(<<"partNumber">>, 1, Query),
    Number = binary_to_integer(NumberBinary),
    {ok, Body, Req} = read_body(Req0, []),
    [{_, Multipart}] = ets:lookup(Table, {multipart, UploadId}),
    Parts = maps:get(parts, Multipart),
    ETag = integer_to_binary(erlang:unique_integer([positive])),
    Updated = Multipart#{parts => Parts#{Number => {ETag, Body}}},
    true = ets:insert(Table, {{multipart, UploadId}, Updated}),
    reply(200, #{<<"etag">> => ETag}, <<>>, Req, Table).

complete_multipart(Key, Query, Req, Table) ->
    {_, UploadId} = lists:keyfind(<<"uploadId">>, 1, Query),
    [{_, Multipart}] = ets:lookup(Table, {multipart, UploadId}),
    Parts = maps:get(parts, Multipart),
    Body = iolist_to_binary([Part || {_Number, {_ETag, Part}} <- lists:sort(maps:to_list(Parts))]),
    store_object(Key, Body, maps:get(headers, Multipart), Table),
    true = ets:delete(Table, {multipart, UploadId}),
    reply(
        200,
        #{<<"content-type">> => <<"application/xml">>},
        xml({'CompleteMultipartUploadResult', []}),
        Req,
        Table
    ).

put_object(Key, Req0, Table) ->
    {ok, Body, Req} = read_body(Req0, []),
    store_object(Key, Body, metadata_headers(Req0), Table),
    reply(200, #{}, <<>>, Req, Table).

store_object(Key, Body, Metadata, Table) ->
    Headers = Metadata#{
        <<"etag">> => <<"archive-etag">>,
        <<"last-modified">> => leveilleur_util:iso8601(erlang:system_time(millisecond))
    },
    true = ets:insert(Table, {{object, Key}, #{body => Body, headers => Headers}}).

get_object(Key, Head, Req0, Table) ->
    case ets:lookup(Table, {object, Key}) of
        [] ->
            reply(404, #{}, <<>>, Req0, Table);
        [{_, Object}] ->
            Body = maps:get(body, Object),
            BaseHeaders = (maps:get(headers, Object))#{
                <<"content-length">> => integer_to_binary(byte_size(Body))
            },
            case {Head, cowboy_req:header(<<"range">>, Req0)} of
                {true, _} ->
                    reply(200, BaseHeaders, Body, Req0, Table);
                {false, undefined} ->
                    reply(200, BaseHeaders, Body, Req0, Table);
                {false, Range} ->
                    [Start, End] = range(Range),
                    Length = End - Start + 1,
                    Part = binary:part(Body, Start, Length),
                    Headers = BaseHeaders#{<<"content-length">> => integer_to_binary(Length)},
                    reply(206, Headers, Part, Req0, Table)
            end
    end.

range(<<"bytes=", Value/binary>>) ->
    [Start, End] = binary:split(Value, <<"-">>),
    [binary_to_integer(Start), binary_to_integer(End)].

list_bucket(Req, Table, Query) ->
    Prefix = proplists:get_value(<<"prefix">>, Query, <<>>),
    Objects = lists:keysort(1, [
        {Key, Object}
     || {{object, Key}, Object} <- ets:tab2list(Table), has_prefix(Key, Prefix)
    ]),
    Token = proplists:get_value(<<"continuation-token">>, Query, <<"0">>),
    Offset = binary_to_integer(Token),
    Page = lists:sublist(Objects, Offset + 1, 1),
    Truncated = length(Objects) > Offset + 1,
    Contents = [
        {'Contents', [
            {'Key', [binary_to_list(Key)]},
            {'LastModified', [
                binary_to_list(maps:get(<<"last-modified">>, maps:get(headers, Object)))
            ]},
            {'Size', [integer_to_list(byte_size(maps:get(body, Object)))]}
        ]}
     || {Key, Object} <- Page
    ],
    Root = [
        {'IsTruncated', [atom_to_list(Truncated)]},
        {'NextContinuationToken', [integer_to_list(Offset + 1)]}
        | Contents
    ],
    reply(
        200,
        #{<<"content-type">> => <<"application/xml">>},
        xml({'ListBucketResult', Root}),
        Req,
        Table
    ).

has_prefix(Key, Prefix) ->
    Size = byte_size(Prefix),
    case Key of
        <<Prefix:Size/binary, _/binary>> -> true;
        _ -> false
    end.

metadata_headers(Req) ->
    maps:filter(
        fun(Name, _Value) -> has_prefix(Name, <<"x-amz-meta-">>) end, cowboy_req:headers(Req)
    ).

read_body(Req0, Acc) ->
    case cowboy_req:read_body(Req0) of
        {ok, Data, Req} -> {ok, iolist_to_binary(lists:reverse([Data | Acc])), Req};
        {more, Data, Req} -> read_body(Req, [Data | Acc])
    end.

reply(Status, Headers, Body, Req, Table) ->
    {ok, cowboy_req:reply(Status, Headers, Body, Req), Table}.

xml(Term) -> iolist_to_binary(xmerl:export_simple([Term], xmerl_xml)).

config(State) ->
    #{
        endpoint => <<"http://127.0.0.1:", (integer_to_binary(maps:get(port, State)))/binary>>,
        region => <<"garage">>,
        bucket => <<"backups">>,
        prefix => <<"leveilleur/test">>,
        access_key_id => <<"access">>,
        secret_access_key => <<"secret">>,
        session_token => <<>>,
        path_style => true
    }.

object_key(Name) -> "leveilleur/test/leveilleur-backup-" ++ Name ++ ".tar.gz".

source_file(Name, State) ->
    Path = filename:join(maps:get(data_dir, State), "leveilleur-backup-" ++ Name ++ ".tar.gz"),
    ok = filelib:ensure_dir(Path),
    Path.

setup() ->
    {ok, _} = application:ensure_all_started(cowboy),
    Table = ets:new(?MODULE, [public, set]),
    Dispatch = cowboy_router:compile([{'_', [{"/[...]", ?MODULE, Table}]}]),
    Listener = {?MODULE, erlang:unique_integer([positive])},
    {ok, _} = cowboy:start_clear(Listener, [{port, 0}], #{env => #{dispatch => Dispatch}}),
    Port = ranch:get_port(Listener),
    Dir = filename:join(
        "/tmp", "leveilleur-s3-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDataDir = os:getenv("DATA_DIR"),
    PreviousMnesiaDir = application:get_env(mnesia, dir),
    PreviousPort = os:getenv("PORT"),
    true = os:putenv("DATA_DIR", Dir),
    ok = filelib:ensure_path(Dir),
    #{
        listener => Listener,
        port => Port,
        table => Table,
        data_dir => Dir,
        previous_data_dir => PreviousDataDir,
        previous_mnesia_dir => PreviousMnesiaDir,
        previous_port => PreviousPort
    }.

cleanup(State) ->
    _ = application:stop(leveilleur),
    _ = leveilleur_http:stop(),
    case whereis(leveilleur_backup_sup) of
        undefined -> ok;
        _ -> supervisor:stop(leveilleur_backup_sup)
    end,
    persistent_term:erase({leveilleur_backup_worker, status}),
    _ = application:stop(mnesia),
    ok = cowboy:stop_listener(maps:get(listener, State)),
    ets:delete(maps:get(table, State)),
    case maps:get(previous_data_dir, State) of
        false -> os:unsetenv("DATA_DIR");
        Value -> os:putenv("DATA_DIR", Value)
    end,
    case maps:get(previous_mnesia_dir, State) of
        undefined -> application:unset_env(mnesia, dir);
        {ok, MnesiaDir} -> application:set_env(mnesia, dir, MnesiaDir)
    end,
    case maps:get(previous_port, State) of
        false -> os:unsetenv("PORT");
        Port -> os:putenv("PORT", Port)
    end,
    _ = file:del_dir_r(maps:get(data_dir, State)),
    ok.
