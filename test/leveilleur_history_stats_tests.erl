-module(leveilleur_history_stats_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

history_stats_test_() ->
    {setup, fun setup/0, fun cleanup/1, [
        {"Parquet and Mnesia merge into daily stats", fun merged_stats/0},
        {"history event selects the requested range", fun history_event/0}
    ]}.

history_event() ->
    State = #{monitor_id => <<"api">>, days => 1},
    {Updated, #{}, []} = leveilleur_monitor_details_view:handle_event(
        <<"history_range">>, #{<<"value">> => <<"7">>}, State
    ),
    ?assertEqual(7, maps:get(days, Updated)),
    ?assertEqual(7, maps:get(days, maps:get(trend, Updated))),
    ?assertEqual(7, length(maps:get(series, maps:get(trend, Updated)))).

merged_stats() ->
    Now = erlang:system_time(millisecond),
    MonitorId = <<"api">>,
    OldDown = result(MonitorId, Now - 2 * 86400000, down, <<"failed">>),
    OldUp = result(MonitorId, Now - 86400000, up, <<"ok">>),
    RecentDown = result(MonitorId, Now - 1000, down, <<"latest">>),
    Outside = result(MonitorId, Now - 30 * 86400000, down, <<"outside">>),
    ok = write_parquet([Outside, OldDown, OldUp, RecentDown]),
    ok = mnesia:dirty_write(RecentDown),
    Summary = leveilleur_history_stats:summary(MonitorId, 30),
    ?assertEqual(3, maps:get(checks, Summary)),
    ?assertEqual(33.3, maps:get(uptime, Summary)),
    Series = maps:get(series, Summary),
    ?assertEqual(30, length(Series)),
    ?assertEqual([1, 1, 1], [Checks || #{checks := Checks} <- Series, Checks > 0]),
    ?assertEqual(maps:get(checks, Summary), lists:sum([Checks || #{checks := Checks} <- Series])),
    [Closed, Open] = maps:get(downtime, Summary),
    ?assertEqual(<<"failed">>, maps:get(reason, Closed)),
    ?assertEqual(<<"latest">>, maps:get(reason, Open)),
    ?assert(maps:get(duration_ms, Closed) >= 86400000).

result(MonitorId, Timestamp, Status, Reason) ->
    #check_result{
        key = {MonitorId, Timestamp},
        status = Status,
        latency_ms = 10,
        reason = Reason,
        metrics = #{}
    }.

write_parquet(Results) ->
    Groups = maps:groups_from_list(fun partition/1, Results),
    lists:foreach(fun({Date, Rows}) -> ok = write_parquet(Date, Rows) end, maps:to_list(Groups)).

partition(#check_result{key = {_, Timestamp}}) ->
    {{Year, Month, Day}, _} = calendar:system_time_to_universal_time(Timestamp, millisecond),
    lists:flatten(io_lib:format("~4..0B-~2..0B-~2..0B", [Year, Month, Day])).

write_parquet(Date, Results) ->
    Writer0 = parquer_writer:new(schema(), #{default_compression => {zstd, #{}}}),
    Records = [
        #{
            <<"monitor_id">> => MonitorId,
            <<"timestamp_ms">> => Timestamp,
            <<"status">> => leveilleur_util:binary(Status),
            <<"latency_ms">> => Latency,
            <<"reason">> => Reason,
            <<"metrics_json">> => <<"{}">>
        }
     || #check_result{
            key = {MonitorId, Timestamp}, status = Status, latency_ms = Latency, reason = Reason
        } <- Results
    ],
    {IOData1, Writer1} = parquer_writer:write_many(Writer0, Records),
    {IOData2, _Metadata} = parquer_writer:close(Writer1),
    Path = filename:join([os:getenv("DATA_DIR"), "history", "date=" ++ Date, "checks.parquet"]),
    ok = filelib:ensure_dir(Path),
    ok = file:write_file(Path, [IOData1, IOData2]).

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
        "/tmp", "leveilleur-history-" ++ integer_to_list(erlang:unique_integer([positive]))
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
    ok = mnesia:wait_for_tables([check_result, settings], 5000),
    {PreviousDir, PreviousDataDir, Dir}.

cleanup({PreviousDir, PreviousDataDir, Dir}) ->
    _ = application:stop(mnesia),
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
