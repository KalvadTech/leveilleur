-module(leveilleur_flusher).
-behaviour(gen_server).

-include("leveilleur.hrl").

-export([start_link/0, run_now/0, flush/0, maintain/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-define(BATCH_SIZE, 5000).
-define(DAY_MS, 86400000).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

run_now() ->
    gen_server:call(?MODULE, run_now, 120000).

flush() ->
    RetentionHours = leveilleur_store:setting(retention_hours, 24),
    Cutoff = erlang:system_time(millisecond) - RetentionHours * 60 * 60 * 1000,
    flush_batch(Cutoff, 0).

init([]) ->
    _ = erlang:send_after(300000, self(), flush),
    {ok, #{}}.

handle_call(run_now, _From, State) -> {reply, flush(), State};
handle_call(_Request, _From, State) -> {reply, ok, State}.
handle_cast(_Request, State) -> {noreply, State}.

handle_info(flush, State) ->
    case flush() of
        {ok, Count} when Count > 0 -> logger:info("flushed ~b check results to Parquet", [Count]);
        {ok, 0} -> ok;
        {error, Reason} -> logger:error("Parquet flush failed: ~0tp", [Reason])
    end,
    try maintain(erlang:system_time(millisecond)) of
        ok -> ok
    catch
        Class:Error:Stack -> logger:error("Parquet maintenance failed: ~0tp", [{Class, Error, Stack}])
    end,
    _ = erlang:send_after(300000, self(), flush),
    {noreply, State};
handle_info(_Info, State) -> {noreply, State}.

flush_batch(Cutoff, Total) ->
    case aged_results(Cutoff, ?BATCH_SIZE) of
        [] -> {ok, Total};
        Rows ->
            Groups = maps:groups_from_list(fun partition_date/1, Rows),
            case write_groups(maps:to_list(Groups)) of
                ok ->
                    Keys = [R#check_result.key || R <- Rows],
                    ok = leveilleur_store:transaction(fun() ->
                        lists:foreach(fun(Key) -> ok = mnesia:delete(check_result, Key, write) end, Keys)
                    end),
                    flush_batch(Cutoff, Total + length(Rows));
                {error, Reason} -> {error, Reason}
            end
    end.

aged_results(Cutoff, Limit) ->
    MatchSpec = [{
        {check_result, {'$1', '$2'}, '_', '_', '_', '_'},
        [{'<', '$2', Cutoff}],
        ['$_']
    }],
    case mnesia:transaction(fun() -> mnesia:select(check_result, MatchSpec, Limit, read) end) of
        {atomic, {Rows, _Continuation}} -> Rows;
        {atomic, '$end_of_table'} -> [];
        {aborted, Reason} -> erlang:error({mnesia_select, Reason})
    end.

write_groups([]) -> ok;
write_groups([{Date, Rows} | Rest]) ->
    case write_partition(Date, Rows) of
        ok -> write_groups(Rest);
        {error, Reason} -> {error, Reason}
    end.

write_partition(Date, Rows) ->
    Directory = filename:join([leveilleur_util:data_dir(), "history", "date=" ++ Date]),
    ok = filelib:ensure_path(Directory),
    write_file(Directory, Rows).

%% A day is compacted once the flusher can no longer add rows to it: its last
%% row is older than the Mnesia retention. Days older than
%% history_retention_days are removed. Zero keeps them forever.
maintain(Now) ->
    RetentionMs = leveilleur_store:setting(retention_hours, 24) * 3600000,
    KeepDays = leveilleur_store:setting(history_retention_days, 0),
    leveilleur_history_archive:lock(fun() ->
        lists:foreach(fun({Start, Dir}) ->
            End = Start + ?DAY_MS,
            Expired = KeepDays > 0 andalso End =< Now - KeepDays * ?DAY_MS,
            Complete = End + RetentionMs =< Now,
            case {Expired, Complete} of
                {true, _} -> remove_partition(Dir);
                {false, true} -> compact(Dir);
                {false, false} -> ok
            end
        end, leveilleur_history_archive:partitions())
    end).

remove_partition(Dir) ->
    case file:del_dir_r(Dir) of
        ok -> logger:info("removed expired history partition ~s", [Dir]);
        {error, Reason} -> logger:error("could not remove history partition ~s: ~0tp", [Dir, Reason])
    end.

compact(Dir) ->
    case leveilleur_history_archive:files(Dir) of
        [_, _ | _] = Files -> compact(Dir, Files);
        _ -> ok
    end.

compact(Dir, Files) ->
    Read = [leveilleur_parquet_reader:read_file(File) || File <- Files],
    case [Reason || {error, Reason} <- Read] of
        [] ->
            Rows = maps:values(maps:from_list([
                {Row#check_result.key, Row} || {ok, Results} <- Read, Row <- Results
            ])),
            case write_file(Dir, lists:sort(Rows)) of
                ok ->
                    lists:foreach(fun(File) -> ok = file:delete(File) end, Files),
                    logger:info("compacted ~b history files in ~s", [length(Files), Dir]);
                {error, Reason} ->
                    logger:error("history compaction failed in ~s: ~0tp", [Dir, Reason])
            end;
        Errors ->
            logger:error("history compaction skipped ~s: ~0tp", [Dir, Errors])
    end.

write_file(Directory, Rows) ->
    Name = io_lib:format("checks-~b-~s.parquet", [erlang:system_time(millisecond), leveilleur_util:token(6)]),
    Path = filename:join(Directory, lists:flatten(Name)),
    TempPath = Path ++ ".tmp",
    Writer0 = parquer_writer:new(schema(), #{default_compression => {zstd, #{}}}),
    Records = [parquet_row(Row) || Row <- Rows],
    {IOData1, Writer1} = parquer_writer:write_many(Writer0, Records),
    {IOData2, _Metadata} = parquer_writer:close(Writer1),
    case file:open(TempPath, [write, exclusive, binary]) of
        {ok, Io} ->
            case file:write(Io, [IOData1, IOData2]) of
                ok ->
                    case file:sync(Io) of
                        ok ->
                            ok = file:close(Io),
                            case file:rename(TempPath, Path) of
                                ok -> ok;
                                {error, Reason} -> {error, {rename, Reason}}
                            end;
                        {error, Reason} ->
                            _ = file:close(Io),
                            {error, {sync, Reason}}
                    end;
                {error, Reason} ->
                    _ = file:close(Io),
                    {error, {write, Reason}}
            end;
        {error, Reason} -> {error, {open, Reason}}
    end.

schema() ->
    parquer_schema:root(<<"check_result">>, [
        parquer_schema:string(<<"monitor_id">>, required),
        parquer_schema:int64(<<"timestamp_ms">>, required),
        parquer_schema:string(<<"status">>, required),
        parquer_schema:int64(<<"latency_ms">>, required),
        parquer_schema:string(<<"reason">>, required),
        parquer_schema:string(<<"metrics_json">>, required)
    ]).

parquet_row(#check_result{key = {MonitorId, Timestamp}, status = Status, latency_ms = Latency, reason = Reason, metrics = Metrics}) ->
    #{
        <<"monitor_id">> => MonitorId,
        <<"timestamp_ms">> => Timestamp,
        <<"status">> => leveilleur_util:binary(Status),
        <<"latency_ms">> => Latency,
        <<"reason">> => Reason,
        <<"metrics_json">> => leveilleur_util:json_encode(Metrics)
    }.

partition_date(#check_result{key = {_, Timestamp}}) ->
    {{Year, Month, Day}, _} = calendar:system_time_to_universal_time(Timestamp, millisecond),
    lists:flatten(io_lib:format("~4..0B-~2..0B-~2..0B", [Year, Month, Day])).
