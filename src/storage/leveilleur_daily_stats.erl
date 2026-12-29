-module(leveilleur_daily_stats).

-include("leveilleur.hrl").

-export([day/1, record/1, backfill/0, rows/2, latency/1, downtime/2]).

-define(DAY_MS, 86400000).

%% Each latency bucket is 10% wider than the one before, so a percentile read
%% from its middle is within 5% of the exact value.
-define(BUCKET_GROWTH, 1.1).

%% Keeps the row of a flapping monitor small.
-define(MAX_PERIODS, 100).

day(Timestamp) -> Timestamp div ?DAY_MS.

%% Must run in the transaction that writes the result.
record(#check_result{key = {MonitorId, Timestamp}} = Result) ->
    Key = {MonitorId, day(Timestamp)},
    Row = case mnesia:read(daily_stats, Key, write) of
        [Existing] -> Existing;
        [] -> #daily_stats{key = Key}
    end,
    mnesia:write(add(Result, Row)).

%% Builds the rows from the stored results after an upgrade or the restore of
%% an older backup.
backfill() ->
    case mnesia:table_info(daily_stats, size) of
        0 ->
            Rows = mnesia:activity(async_dirty, fun() -> mnesia:foldl(fun backfill_result/2, #{}, check_result) end),
            leveilleur_mnesia:transaction(fun() -> lists:foreach(fun mnesia:write/1, maps:values(Rows)) end);
        _ -> ok
    end.

backfill_result(#check_result{key = {MonitorId, Timestamp}} = Result, Rows) ->
    Key = {MonitorId, day(Timestamp)},
    Rows#{Key => add(Result, maps:get(Key, Rows, #daily_stats{key = Key}))}.

%% Rows from FirstDay to now, oldest first.
rows(MonitorId, FirstDay) ->
    mnesia:dirty_select(daily_stats, [{
        #daily_stats{key = {MonitorId, '$1'}, _ = '_'},
        [{'>=', '$1', FirstDay}],
        ['$_']
    }]).

latency([]) -> #{};
latency(Rows) ->
    Checks = lists:sum([Row#daily_stats.checks || Row <- Rows]),
    Min = lists:min([Row#daily_stats.min_ms || Row <- Rows]),
    Max = lists:max([Row#daily_stats.max_ms || Row <- Rows]),
    Histogram = lists:foldl(fun(Row, Acc) ->
        maps:merge_with(fun(_Bucket, A, B) -> A + B end, Row#daily_stats.histogram, Acc)
    end, #{}, Rows),
    Buckets = lists:sort(maps:to_list(Histogram)),
    Percentile = fun(Ratio) ->
        Bucket = bucket_at(max(1, ceil(Checks * Ratio)), Buckets),
        min(Max, max(Min, bucket_value(Bucket)))
    end,
    #{
        min_ms => Min,
        max_ms => Max,
        avg_ms => round(lists:sum([Row#daily_stats.sum_ms || Row <- Rows]) / Checks),
        p50_ms => Percentile(0.50),
        p95_ms => Percentile(0.95),
        p99_ms => Percentile(0.99)
    }.

%% Joins the periods of rows sorted by day. A period still open at the end of a
%% row continues if the next row starts down, and else ends at its first check.
downtime(Rows, Now) ->
    {Periods, Open} = lists:foldl(fun join_day/2, {[], undefined}, Rows),
    Closed = case Open of
        undefined -> Periods;
        {Start, Reason} -> [{Start, Now, Reason} | Periods]
    end,
    lists:reverse(Closed).

join_day(#daily_stats{first_ms = First, downtime = Stored}, {Periods, Open}) ->
    lists:foldl(fun join_period/2, {Periods, undefined}, continue(Open, First, lists:reverse(Stored))).

continue(undefined, _First, Stored) -> Stored;
continue({Start, Reason}, First, [{First, End, _} | Rest]) -> [{Start, End, Reason} | Rest];
continue({Start, Reason}, First, Stored) -> [{Start, First, Reason} | Stored].

join_period({Start, undefined, Reason}, {Periods, _Open}) -> {Periods, {Start, Reason}};
join_period(Period, {Periods, Open}) -> {[Period | Periods], Open}.

add(#check_result{key = {_, Timestamp}, status = Status, latency_ms = Latency, reason = Reason}, Row) ->
    Bucket = bucket(Latency),
    Row#daily_stats{
        first_ms = min(Timestamp, Row#daily_stats.first_ms),
        checks = Row#daily_stats.checks + 1,
        down = Row#daily_stats.down + count(Status, down),
        warn = Row#daily_stats.warn + count(Status, warn),
        sum_ms = Row#daily_stats.sum_ms + Latency,
        min_ms = min(Latency, Row#daily_stats.min_ms),
        max_ms = max(Latency, Row#daily_stats.max_ms),
        histogram = maps:update_with(Bucket, fun(N) -> N + 1 end, 1, Row#daily_stats.histogram),
        downtime = add_downtime(Status, Timestamp, Reason, Row#daily_stats.downtime)
    }.

count(Status, Status) -> 1;
count(_, _) -> 0.

add_downtime(down, _Timestamp, _Reason, [{_, undefined, _} | _] = Periods) -> Periods;
add_downtime(down, _Timestamp, _Reason, Periods) when length(Periods) >= ?MAX_PERIODS -> Periods;
add_downtime(down, Timestamp, Reason, Periods) -> [{Timestamp, undefined, Reason} | Periods];
add_downtime(_Status, Timestamp, _Reason, [{Start, undefined, Reason} | Rest]) -> [{Start, Timestamp, Reason} | Rest];
add_downtime(_Status, _Timestamp, _Reason, Periods) -> Periods.

bucket(Latency) when Latency =< 0 -> -1;
bucket(Latency) -> ceil(math:log(Latency) / math:log(?BUCKET_GROWTH)).

bucket_value(-1) -> 0;
bucket_value(Bucket) -> round(2 * math:pow(?BUCKET_GROWTH, Bucket) / (?BUCKET_GROWTH + 1)).

bucket_at(Rank, [{Bucket, Count} | Rest]) when Rank =< Count; Rest =:= [] -> Bucket;
bucket_at(Rank, [{_, Count} | Rest]) -> bucket_at(Rank - Count, Rest).
