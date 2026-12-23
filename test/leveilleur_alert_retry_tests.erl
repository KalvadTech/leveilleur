-module(leveilleur_alert_retry_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

-export([init/2]).

alert_retry_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        fun(State) -> {"retries until the webhook accepts", fun() -> recovers(State) end} end,
        fun(State) -> {"stops after the last retry", fun() -> gives_up(State) end} end,
        fun(State) -> {"stops when the channel is deleted", fun() -> deleted(State) end} end
    ]}.

recovers(#{table := Table} = State) ->
    true = ets:insert(Table, {failures, 2}),
    Channel = channel(State),
    ok = leveilleur_alerter:deliver(Channel, event()),
    ?assertEqual(3, calls(Table)).

gives_up(#{table := Table} = State) ->
    true = ets:insert(Table, {failures, 10}),
    ok = leveilleur_alerter:deliver(channel(State), event()),
    ?assertEqual(3, calls(Table)).

deleted(#{table := Table} = State) ->
    true = ets:insert(Table, {failures, 10}),
    Channel = channel(State),
    ok = mnesia:dirty_delete(alert_channel, Channel#alert_channel.id),
    ok = leveilleur_alerter:deliver(Channel, event()),
    ?assertEqual(1, calls(Table)).

channel(#{port := Port}) ->
    Channel = #alert_channel{
        id = <<"hook">>,
        name = <<"Hook">>,
        medium = webhook,
        config = #{url => <<"http://127.0.0.1:", (integer_to_binary(Port))/binary, "/hook">>}
    },
    ok = mnesia:dirty_write(Channel),
    Channel.

event() ->
    #{
        kind => alert,
        monitor_id => <<"api">>,
        monitor_name => <<"API">>,
        status => down,
        reason => <<"down">>
    }.

calls(Table) ->
    case ets:lookup(Table, calls) of
        [{calls, Count}] -> Count;
        [] -> 0
    end.

init(Req0, Table) ->
    _ = ets:update_counter(Table, calls, 1, {calls, 0}),
    Status =
        case ets:update_counter(Table, failures, -1, {failures, 0}) of
            Left when Left >= 0 -> 500;
            _ -> 200
        end,
    {ok, cowboy_req:reply(Status, #{}, <<>>, Req0), Table}.

setup() ->
    {ok, _} = application:ensure_all_started(cowboy),
    {ok, _} = application:ensure_all_started(inets),
    ok = application:set_env(leveilleur, alert_retry_delays_ms, [10, 10]),
    Table = ets:new(?MODULE, [public, set]),
    Dispatch = cowboy_router:compile([{'_', [{"/hook", ?MODULE, Table}]}]),
    Listener = {?MODULE, erlang:unique_integer([positive])},
    {ok, _} = cowboy:start_clear(Listener, [{ip, {127, 0, 0, 1}}, {port, 0}], #{
        env => #{dispatch => Dispatch}
    }),
    Dir = filename:join(
        "/tmp", "leveilleur-alert-retry-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    {atomic, ok} = mnesia:create_table(alert_channel, [
        {attributes, record_info(fields, alert_channel)}, {ram_copies, [node()]}
    ]),
    {atomic, ok} = mnesia:create_table(settings, [
        {attributes, record_info(fields, settings)}, {ram_copies, [node()]}
    ]),
    ok = mnesia:wait_for_tables([alert_channel, settings], 5000),
    #{
        port => ranch:get_port(Listener),
        listener => Listener,
        table => Table,
        dir => Dir,
        previous_dir => PreviousDir
    }.

cleanup(#{listener := Listener, table := Table, dir := Dir, previous_dir := PreviousDir}) ->
    ok = application:unset_env(leveilleur, alert_retry_delays_ms),
    ok = cowboy:stop_listener(Listener),
    ets:delete(Table),
    _ = application:stop(mnesia),
    _ = mnesia:delete_schema([node()]),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    _ = file:del_dir_r(Dir),
    ok.
