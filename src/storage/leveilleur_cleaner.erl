-module(leveilleur_cleaner).
-behaviour(gen_server).

-export([start_link/0, expire/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-define(INTERVAL_MS, 300000).
-define(BATCH_SIZE, 5000).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

init([]) ->
    _ = erlang:send_after(?INTERVAL_MS, self(), expire),
    {ok, #{}}.

handle_call(_Request, _From, State) -> {reply, ok, State}.
handle_cast(_Request, State) -> {noreply, State}.

handle_info(expire, State) ->
    case expire(erlang:system_time(millisecond)) of
        ok -> ok;
        {error, Reason} -> logger:error("history cleanup failed: ~0tp", [Reason])
    end,
    _ = erlang:send_after(?INTERVAL_MS, self(), expire),
    {noreply, State};
handle_info(_Info, State) -> {noreply, State}.

expire(Now) ->
    OldestResult = Now - leveilleur_store:setting(retention_hours, 24) * 3600000,
    OldestDay = leveilleur_daily_stats:day(Now) - leveilleur_store:setting(history_retention_days, 365),
    case delete(check_result, expired_keys(check_result, OldestResult)) of
        ok -> delete(daily_stats, expired_keys(daily_stats, OldestDay));
        {error, Reason} -> {error, Reason}
    end.

expired_keys(Table, Oldest) ->
    Head = setelement(2, mnesia:table_info(Table, wild_pattern), {'$1', '$2'}),
    mnesia:dirty_select(Table, [{Head, [{'<', '$2', Oldest}], [{{'$1', '$2'}}]}]).

delete(_Table, []) -> ok;
delete(Table, Keys) ->
    {Batch, Rest} = lists:split(min(?BATCH_SIZE, length(Keys)), Keys),
    Result = leveilleur_store:transaction(fun() ->
        lists:foreach(fun(Key) -> ok = mnesia:delete(Table, Key, write) end, Batch)
    end),
    case Result of
        ok -> delete(Table, Rest);
        {error, Reason} -> {error, Reason}
    end.
