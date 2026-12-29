-module(leveilleur_history_stats_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

-define(DAY_MS, 86400000).

history_stats_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        {"daily rows give the 30 day summary", fun month_summary/0},
        {"history event selects the requested range", fun history_event/0},
        {"percentiles over many days are within 5%", fun percentiles/0},
        {"one day has exact percentiles", fun exact_percentiles/0},
        {"downtime joins across midnight", fun downtime_midnight/0},
        {"downtime ends at the first check of the next day", fun downtime_next_day/0},
        {"a flapping monitor keeps a small row", fun downtime_cap/0},
        {"stored results fill the daily rows once", fun backfill/0},
        {"history returns the last results of its monitor", fun last_results/0},
        {"the details page reloads only for its own monitor", fun details_refresh/0},
        {"old results and days are deleted", fun expiry/0}
    ]}.

history_event() ->
    State = #{monitor_id => <<"api">>, days => 1},
    {Updated, #{}, []} = leveilleur_monitor_details_view:handle_event(
        <<"history_range">>, #{<<"value">> => <<"7">>}, State
    ),
    ?assertEqual(7, maps:get(days, Updated)),
    ?assertEqual(7, maps:get(days, maps:get(trend, Updated))),
    ?assertEqual(7, length(maps:get(series, maps:get(trend, Updated)))).

month_summary() ->
    Now = erlang:system_time(millisecond),
    ok = save(result(Now - 30 * ?DAY_MS, down, 10, <<"outside">>)),
    ok = save(result(Now - 2 * ?DAY_MS, down, 10, <<"failed">>)),
    ok = save(result(Now - ?DAY_MS, up, 20, <<"ok">>)),
    ok = save(result(Now, down, 60, <<"latest">>)),
    ok = save((result(Now, down, 9000, <<"other">>))#check_result{key = {<<"web">>, Now}}),
    Summary = leveilleur_history_stats:summary(<<"api">>, 30),
    ?assertEqual(3, maps:get(checks, Summary)),
    ?assertEqual(33.3, maps:get(uptime, Summary)),
    ?assertMatch(#{min_ms := 10, max_ms := 60, avg_ms := 30}, maps:get(latency, Summary)),
    Series = maps:get(series, Summary),
    ?assertEqual(30, length(Series)),
    ?assertMatch(
        [
            #{checks := 1, status := down, avg_ms := 10},
            #{checks := 1, status := up, avg_ms := 20, uptime := 100.0},
            #{checks := 1, status := down, avg_ms := 60, uptime := +0.0}
        ],
        lists:nthtail(27, Series)
    ),
    ?assertMatch(#{checks := 0, status := pending, avg_ms := null, uptime := null}, hd(Series)),
    [Closed, Open] = maps:get(downtime, Summary),
    ?assertMatch(#{reason := <<"failed">>, duration_ms := ?DAY_MS}, Closed),
    ?assertMatch(#{reason := <<"latest">>, start := Now}, Open).

percentiles() ->
    Now = erlang:system_time(millisecond),
    Latencies = [N * N rem 4999 + 1 || N <- lists:seq(1, 3000)],
    lists:foreach(
        fun({I, Latency}) ->
            ok = save(result(Now - (I rem 5) * ?DAY_MS - I, up, Latency, <<>>))
        end,
        lists:enumerate(Latencies)
    ),
    Exact = leveilleur_history_stats:latency_stats(Latencies),
    Stored = maps:get(latency, leveilleur_history_stats:summary(<<"api">>, 7)),
    Keys = [min_ms, max_ms, avg_ms],
    ?assertEqual(maps:with(Keys, Exact), maps:with(Keys, Stored)),
    lists:foreach(
        fun(Key) ->
            Expected = maps:get(Key, Exact),
            ?assert(abs(maps:get(Key, Stored) - Expected) =< Expected * 0.05 + 1)
        end,
        [p50_ms, p95_ms, p99_ms]
    ).

exact_percentiles() ->
    Midnight = leveilleur_daily_stats:day(erlang:system_time(millisecond)) * ?DAY_MS,
    [ok = save(result(Midnight + N, up, N, <<>>)) || N <- lists:seq(1, 200)],
    ?assertEqual(
        #{min_ms => 1, max_ms => 200, avg_ms => 101, p50_ms => 100, p95_ms => 190, p99_ms => 198},
        maps:get(latency, leveilleur_history_stats:summary(<<"api">>, 1))
    ).

downtime_midnight() ->
    Midnight = 20000 * ?DAY_MS,
    save_statuses([
        {Midnight - 20, up}, {Midnight - 10, down}, {Midnight, down}, {Midnight + 10, up}
    ]),
    ?assertEqual([{Midnight - 10, Midnight + 10, <<"down">>}], periods(Midnight + 50)).

downtime_next_day() ->
    Midnight = 20000 * ?DAY_MS,
    save_statuses([{Midnight - 10, down}, {Midnight + 5, up}, {Midnight + 10, down}]),
    ?assertEqual(
        [
            {Midnight - 10, Midnight + 5, <<"down">>},
            {Midnight + 10, Midnight + 50, <<"down">>}
        ],
        periods(Midnight + 50)
    ).

downtime_cap() ->
    Start = 20000 * ?DAY_MS,
    save_statuses([{Start + N, element(N rem 2 + 1, {up, down})} || N <- lists:seq(1, 500)]),
    ?assertMatch(
        [#daily_stats{checks = 500, down = 250}], leveilleur_daily_stats:rows(<<"api">>, 0)
    ),
    ?assertEqual(100, length(periods(Start + 1000))).

backfill() ->
    Start = 20000 * ?DAY_MS,
    Results = [result(Start + N * 3600000, up, N, <<>>) || N <- lists:seq(1, 40)],
    lists:foreach(fun(Result) -> ok = save(Result) end, Results),
    Rows = leveilleur_daily_stats:rows(<<"api">>, 0),
    ?assertEqual(2, length(Rows)),
    {atomic, ok} = mnesia:clear_table(daily_stats),
    ok = leveilleur_daily_stats:backfill(),
    ?assertEqual(Rows, leveilleur_daily_stats:rows(<<"api">>, 0)),
    ok = leveilleur_daily_stats:backfill(),
    ?assertEqual(Rows, leveilleur_daily_stats:rows(<<"api">>, 0)).

last_results() ->
    [Old, First, Last] = [result(Timestamp, up, 1, <<>>) || Timestamp <- [1, 2, 3]],
    Others = [Last#check_result{key = {Id, 3}} || Id <- [<<"aph">>, <<"api2">>, <<"web">>]],
    lists:foreach(fun(Result) -> ok = save(Result) end, [Old, First, Last | Others]),
    ?assertEqual([Last, First], leveilleur_history:history(<<"api">>, 10, 2)),
    ?assertEqual([Last], leveilleur_history:history(<<"api">>, 1, 0)),
    ?assertEqual([First, Last], leveilleur_history:range(<<"api">>, 2)).

details_refresh() ->
    Bindings = #{monitor_id => <<"api">>, details => kept, counts => old, trend => kept},
    Check = fun(Id) ->
        Info = {check_result, #monitor{id = Id}, ignored},
        {New, _, _} = leveilleur_monitor_details_view:handle_info(Info, Bindings),
        New
    end,
    Counts = #{down => 0, warn => 0, up => 0},
    ?assertEqual(Bindings#{counts => Counts}, Check(<<"web">>)),
    ?assertMatch(#{details := {error, not_found}, trend := #{checks := 0}}, Check(<<"api">>)).

expiry() ->
    Now = erlang:system_time(millisecond),
    ok = leveilleur_store:put_setting(history_retention_days, 10),
    Recent = result(Now - 3600000, up, 1, <<>>),
    [ok = save(result(Now - Days * ?DAY_MS - 1, up, 1, <<>>)) || Days <- [1, 10, 11]],
    ok = save(Recent),
    ok = leveilleur_cleaner:expire(Now),
    ?assertEqual([Recent], leveilleur_history:range(<<"api">>, 0)),
    Today = leveilleur_daily_stats:day(Now),
    Days = [Day || #daily_stats{key = {_, Day}} <- leveilleur_daily_stats:rows(<<"api">>, 0)],
    ?assertEqual(Today - 10, hd(Days)).

save(Result) ->
    leveilleur_store:transaction(fun() ->
        ok = mnesia:write(Result),
        leveilleur_daily_stats:record(Result)
    end).

save_statuses(Checks) ->
    lists:foreach(
        fun({Timestamp, Status}) ->
            ok = save(result(Timestamp, Status, 1, atom_to_binary(Status)))
        end,
        Checks
    ).

periods(Now) ->
    leveilleur_daily_stats:downtime(leveilleur_daily_stats:rows(<<"api">>, 0), Now).

result(Timestamp, Status, Latency, Reason) ->
    #check_result{
        key = {<<"api">>, Timestamp},
        status = Status,
        latency_ms = Latency,
        reason = Reason,
        metrics = #{}
    }.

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
    Tables = [
        {check_result, ordered_set, record_info(fields, check_result)},
        {daily_stats, ordered_set, record_info(fields, daily_stats)},
        {monitor, set, record_info(fields, monitor)},
        {settings, set, record_info(fields, settings)}
    ],
    lists:foreach(
        fun({Table, Type, Attributes}) ->
            {atomic, ok} = mnesia:create_table(Table, [
                {attributes, Attributes}, {ram_copies, [node()]}, {type, Type}
            ])
        end,
        Tables
    ),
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
