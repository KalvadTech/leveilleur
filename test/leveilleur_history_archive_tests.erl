-module(leveilleur_history_archive_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

-define(DAY_MS, 86400000).

history_archive_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        {"short retention reads the 24h window from Parquet", fun short_retention/0},
        {"enough recent rows skip Parquet", fun limit_from_mnesia/0},
        {"a range at the retention limit skips Parquet", fun retention_limit/0},
        {"history returns only the rows of its monitor", fun monitor_rows/0},
        {"the details page reloads only for its own monitor", fun details_refresh/0},
        {"partitions before the range are not read", fun date_pruning/0},
        {"complete days are compacted into one file", fun compaction/0},
        {"days still receiving rows are not compacted", fun open_day/0},
        {"expired days are removed", fun expiry/0}
    ]}.

short_retention() ->
    ok = leveilleur_store:put_setting(retention_hours, 6),
    Now = erlang:system_time(millisecond),
    Archived = result(<<"api">>, Now - 12 * 3600000, down),
    Recent = result(<<"api">>, Now - 1000, up),
    ok = write_partition([Archived]),
    ok = mnesia:dirty_write(Recent),
    ?assertEqual(
        [Recent, Archived], leveilleur_history_archive:range(<<"api">>, Now - ?DAY_MS, 1000)
    ).

limit_from_mnesia() ->
    ok = leveilleur_store:put_setting(retention_hours, 1),
    Now = erlang:system_time(millisecond),
    Recent = result(<<"api">>, Now - 1000, up),
    ok = mnesia:dirty_write(Recent),
    ok = write_partition([result(<<"api">>, Now, down)]),
    ?assertEqual([Recent], leveilleur_history_archive:range(<<"api">>, 0, 1)).

retention_limit() ->
    Now = erlang:system_time(millisecond),
    Recent = result(<<"api">>, Now - 1000, up),
    ok = mnesia:dirty_write(Recent),
    ok = write_partition([result(<<"api">>, Now, down)]),
    ?assertEqual(
        [Recent], leveilleur_history_archive:range(<<"api">>, Now - ?DAY_MS - 5, 1000)
    ).

monitor_rows() ->
    [Old, First, Last] = [result(<<"api">>, Timestamp, up) || Timestamp <- [1, 2, 3]],
    Others = [result(Id, 3, down) || Id <- [<<"aph">>, <<"api2">>, <<"web">>]],
    lists:foreach(fun mnesia:dirty_write/1, [Old, First, Last | Others]),
    ?assertEqual([Last, First], leveilleur_history:history(<<"api">>, 10, 2)),
    ?assertEqual([Last], leveilleur_history:history(<<"api">>, 1, 0)).

details_refresh() ->
    Bindings = #{monitor_id => <<"api">>, details => kept, counts => old, trend => kept},
    Check = fun(Id) ->
        Info = {check_result, #monitor{id = Id}, result(Id, 1, up)},
        {New, _, _} = leveilleur_monitor_details_view:handle_info(Info, Bindings),
        New
    end,
    Counts = #{down => 0, warn => 0, up => 0},
    ?assertEqual(Bindings#{counts => Counts}, Check(<<"web">>)),
    ?assertMatch(#{details := {error, not_found}, trend := #{checks := 0}}, Check(<<"api">>)).

date_pruning() ->
    Now = erlang:system_time(millisecond),
    Inside = result(<<"api">>, Now - 2 * ?DAY_MS, down),
    Misplaced = result(<<"api">>, Now - ?DAY_MS - 1000, down),
    ok = write_partition([Inside]),
    ok = write_file(partition_dir("2020-01-01"), [Misplaced]),
    ?assertEqual([Inside], leveilleur_history_archive:range(<<"api">>, Now - 3 * ?DAY_MS, 1000)).

compaction() ->
    Now = erlang:system_time(millisecond),
    Day = Now - 5 * ?DAY_MS,
    A = result(<<"api">>, Day, up),
    B = result(<<"web">>, Day + 1000, down),
    Dir = partition_dir(date(Day)),
    ok = write_file(Dir, [A]),
    ok = write_file(Dir, [B, A]),
    ?assertEqual(2, length(leveilleur_history_archive:files(Dir))),
    ok = leveilleur_flusher:maintain(Now),
    [File] = leveilleur_history_archive:files(Dir),
    {ok, Rows} = leveilleur_parquet_reader:read_file(File),
    ?assertEqual([A, B], lists:sort(Rows)),
    ok = leveilleur_flusher:maintain(Now),
    ?assertEqual([File], leveilleur_history_archive:files(Dir)).

open_day() ->
    ok = leveilleur_store:put_setting(retention_hours, 48),
    Now = erlang:system_time(millisecond),
    Day = Now - ?DAY_MS,
    Dir = partition_dir(date(Day)),
    ok = write_file(Dir, [result(<<"api">>, Day, up)]),
    ok = write_file(Dir, [result(<<"api">>, Day + 1, up)]),
    ok = leveilleur_flusher:maintain(Now),
    ?assertEqual(2, length(leveilleur_history_archive:files(Dir))).

expiry() ->
    ok = leveilleur_store:put_setting(history_retention_days, 30),
    Now = erlang:system_time(millisecond),
    Old = partition_dir(date(Now - 40 * ?DAY_MS)),
    Kept = partition_dir(date(Now - 10 * ?DAY_MS)),
    ok = write_file(Old, [result(<<"api">>, Now - 40 * ?DAY_MS, up)]),
    ok = write_file(Kept, [result(<<"api">>, Now - 10 * ?DAY_MS, up)]),
    ok = leveilleur_flusher:maintain(Now),
    ?assertNot(filelib:is_dir(Old)),
    ?assert(filelib:is_dir(Kept)),
    ok = leveilleur_store:put_setting(history_retention_days, 0),
    ok = leveilleur_flusher:maintain(Now + 365 * ?DAY_MS),
    ?assert(filelib:is_dir(Kept)).

result(MonitorId, Timestamp, Status) ->
    #check_result{
        key = {MonitorId, Timestamp},
        status = Status,
        latency_ms = 10,
        reason = <<"reason">>,
        metrics = #{<<"code">> => 200}
    }.

date(Timestamp) ->
    {{Year, Month, Day}, _} = calendar:system_time_to_universal_time(Timestamp, millisecond),
    lists:flatten(io_lib:format("~4..0B-~2..0B-~2..0B", [Year, Month, Day])).

partition_dir(Date) ->
    filename:join([os:getenv("DATA_DIR"), "history", "date=" ++ Date]).

write_partition(Results) ->
    lists:foreach(
        fun(#check_result{key = {_, Timestamp}} = Result) ->
            ok = write_file(partition_dir(date(Timestamp)), [Result])
        end,
        Results
    ).

write_file(Dir, Results) ->
    Writer0 = parquer_writer:new(schema(), #{default_compression => {zstd, #{}}}),
    Records = [
        #{
            <<"monitor_id">> => MonitorId,
            <<"timestamp_ms">> => Timestamp,
            <<"status">> => leveilleur_util:binary(Status),
            <<"latency_ms">> => Latency,
            <<"reason">> => Reason,
            <<"metrics_json">> => leveilleur_util:json_encode(Metrics)
        }
     || #check_result{
            key = {MonitorId, Timestamp},
            status = Status,
            latency_ms = Latency,
            reason = Reason,
            metrics = Metrics
        } <- Results
    ],
    {IOData1, Writer1} = parquer_writer:write_many(Writer0, Records),
    {IOData2, _Metadata} = parquer_writer:close(Writer1),
    Path = filename:join(
        Dir, "checks-" ++ integer_to_list(erlang:unique_integer([positive])) ++ ".parquet"
    ),
    ok = filelib:ensure_dir(Path),
    file:write_file(Path, [IOData1, IOData2]).

schema() ->
    parquer_schema:root(<<"check_result">>, [
        parquer_schema:string(<<"monitor_id">>, required),
        parquer_schema:int64(<<"timestamp_ms">>, required),
        parquer_schema:string(<<"status">>, required),
        parquer_schema:int64(<<"latency_ms">>, required),
        parquer_schema:string(<<"reason">>, required),
        parquer_schema:string(<<"metrics_json">>, required)
    ]).

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-archive-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    PreviousDataDir = os:getenv("DATA_DIR"),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    true = os:putenv("DATA_DIR", Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    {atomic, ok} = mnesia:create_table(check_result, [
        {attributes, record_info(fields, check_result)},
        {ram_copies, [node()]},
        {type, ordered_set}
    ]),
    {atomic, ok} = mnesia:create_table(settings, [
        {attributes, record_info(fields, settings)},
        {ram_copies, [node()]}
    ]),
    {atomic, ok} = mnesia:create_table(monitor, [
        {attributes, record_info(fields, monitor)},
        {ram_copies, [node()]}
    ]),
    ok = mnesia:wait_for_tables([check_result, settings, monitor], 5000),
    {PreviousDir, PreviousDataDir, Dir}.

cleanup({PreviousDir, PreviousDataDir, Dir}) ->
    _ = application:stop(mnesia),
    _ = mnesia:delete_schema([node()]),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    case PreviousDataDir of
        false -> os:unsetenv("DATA_DIR");
        _ -> os:putenv("DATA_DIR", PreviousDataDir)
    end,
    _ = file:del_dir_r(Dir),
    ok.
