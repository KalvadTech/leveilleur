-module(leveilleur_prober).
-behaviour(gen_server).

-include("leveilleur.hrl").

-export([start_link/1, check_now/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start_link(Monitor) ->
    gen_server:start_link(?MODULE, Monitor, []).

check_now(Pid) ->
    gen_server:call(Pid, check_now, 65000).

init(Monitor) ->
    Delay = rand:uniform(min(Monitor#monitor.interval_ms, 1000)),
    _ = erlang:send_after(Delay, self(), check),
    {ok, #{monitor => Monitor}}.

handle_call(check_now, _From, #{monitor := Monitor} = State) ->
    Result = perform_check(Monitor),
    {reply, {ok, Result}, State};
handle_call(_Request, _From, State) ->
    {reply, ok, State}.

handle_cast(_Request, State) -> {noreply, State}.

handle_info(check, #{monitor := Monitor} = State) ->
    _ = perform_check(Monitor),
    _ = erlang:send_after(Monitor#monitor.interval_ms, self(), check),
    {noreply, State};
handle_info(_Info, State) ->
    {noreply, State}.

perform_check(Monitor) ->
    {Status, Latency, Reason, Metrics} = leveilleur_probe:run(
        Monitor#monitor.type,
        Monitor#monitor.config,
        Monitor#monitor.timeout_ms
    ),
    {ok, Result} = leveilleur_store:save_result(Monitor, Status, Latency, Reason, Metrics),
    Result.
