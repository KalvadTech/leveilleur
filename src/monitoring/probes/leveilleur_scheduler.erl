-module(leveilleur_scheduler).
-behaviour(gen_server).

-include("leveilleur.hrl").

-export([start_link/0, sync/0, check_now/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

sync() ->
    gen_server:cast(?MODULE, sync).

%% The probe runs in the caller, so a slow check does not block the scheduler.
check_now(MonitorId) ->
    case gen_server:call(?MODULE, {prober, MonitorId}) of
        {ok, Pid} ->
            try
                leveilleur_prober:check_now(Pid)
            catch
                exit:{Reason, _} when Reason =:= noproc; Reason =:= normal; Reason =:= shutdown ->
                    check_without_prober(MonitorId)
            end;
        undefined -> check_without_prober(MonitorId)
    end.

init([]) ->
    {ok, _} = mnesia:subscribe({table, monitor, detailed}),
    {ok, reconcile(#{})}.

handle_call({prober, MonitorId}, _From, State) ->
    Reply = case maps:get(MonitorId, State, undefined) of
        #{pid := Pid} -> {ok, Pid};
        undefined -> undefined
    end,
    {reply, Reply, State};
handle_call(_Request, _From, State) ->
    {reply, ok, State}.

handle_cast(sync, State) -> {noreply, reconcile(State)};
handle_cast(_Request, State) -> {noreply, State}.

handle_info({mnesia_table_event, _Event}, State) ->
    {noreply, reconcile(State)};
handle_info({'DOWN', Ref, process, _Pid, _Reason}, State) ->
    Next = maps:filter(fun(_Id, #{ref := MonitorRef}) -> MonitorRef =/= Ref end, State),
    {noreply, reconcile(Next)};
handle_info(_Info, State) ->
    {noreply, State}.

reconcile(State) ->
    Monitors = leveilleur_store:all(monitor),
    Desired = maps:from_list([{M#monitor.id, M} || M <- Monitors, M#monitor.enabled]),
    Kept = maps:filter(fun(Id, Entry) -> keep_entry(Id, Entry, Desired) end, State),
    maps:fold(fun(Id, Monitor, Acc) ->
        case maps:is_key(Id, Acc) of
            true -> Acc;
            false -> start_monitor(Id, Monitor, Acc)
        end
    end, Kept, Desired).

keep_entry(Id, #{pid := Pid, monitor := OldMonitor}, Desired) ->
    case maps:get(Id, Desired, undefined) of
        undefined ->
            stop_entry(Pid),
            false;
        OldMonitor -> true;
        _Changed ->
            stop_entry(Pid),
            false
    end.

stop_entry(Pid) ->
    _ = leveilleur_probe_sup:stop_prober(Pid),
    ok.

start_monitor(Id, Monitor, State) ->
    case leveilleur_probe_sup:start_prober(Monitor) of
        {ok, Pid} ->
            Ref = erlang:monitor(process, Pid),
            State#{Id => #{pid => Pid, monitor => Monitor, ref => Ref}};
        {error, Reason} ->
            logger:error("could not start monitor ~s: ~0tp", [Id, Reason]),
            State
    end.

check_without_prober(MonitorId) ->
    case leveilleur_store:read(monitor, MonitorId) of
        {ok, Monitor} ->
            {Status, Latency, Reason, Metrics} = leveilleur_probe:run(
                Monitor#monitor.type,
                Monitor#monitor.config,
                Monitor#monitor.timeout_ms
            ),
            leveilleur_store:save_result(Monitor, Status, Latency, Reason, Metrics);
        {error, not_found} -> {error, not_found}
    end.
