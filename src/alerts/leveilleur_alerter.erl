-module(leveilleur_alerter).
-behaviour(gen_server).

-include("leveilleur.hrl").

-export([start_link/0, test_channel/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

test_channel(ChannelId) ->
    case leveilleur_store:read(alert_channel, ChannelId) of
        {ok, Channel} ->
            Event = #{
                kind => test,
                monitor_name => <<"Le Veilleur test">>,
                status => up,
                reason => <<"test notification">>,
                checked_at => erlang:system_time(millisecond)
            },
            leveilleur_alert_channel:test(Channel, Event);
        {error, not_found} -> {error, not_found}
    end.

init([]) -> {ok, #{}}.

handle_call(_Request, _From, State) -> {reply, ok, State}.

handle_cast({check_result, Monitor, Result}, State) ->
    Rules = mnesia:dirty_index_read(alert_rule, Monitor#monitor.id, #alert_rule.monitor_id),
    lists:foreach(fun(Rule) -> evaluate(Monitor, Result, Rule) end, Rules),
    {noreply, State};
handle_cast(_Request, State) -> {noreply, State}.

handle_info(_Info, State) -> {noreply, State}.

evaluate(Monitor, Result, Rule) ->
    Now = erlang:system_time(millisecond),
    case transition(Rule, Result#check_result.status, Now) of
        {ok, none} -> ok;
        {ok, Action} ->
            case leveilleur_store:read(alert_channel, Rule#alert_rule.channel_id) of
                {ok, Channel} -> dispatch(Channel, Monitor, Result, Rule, Action);
                {error, not_found} -> logger:warning("alert channel ~s no longer exists", [Rule#alert_rule.channel_id])
            end;
        {error, Reason} -> logger:error("alert transition failed: ~0tp", [Reason])
    end.

transition(Rule, Status, Now) ->
    leveilleur_store:transaction(fun() ->
        Previous = case mnesia:read(alert_state, Rule#alert_rule.id, write) of
            [State] -> State;
            [] -> #alert_state{rule_id = Rule#alert_rule.id}
        end,
        Triggered = lists:member(Status, Rule#alert_rule.trigger_on),
        {Next, Action} = next_state(Rule, Previous, Status, Triggered, Now),
        ok = mnesia:write(Next),
        Action
    end).

next_state(Rule, Previous, Status, true, Now) ->
    Count = case Previous#alert_state.status of
        pending -> 1;
        _ -> Previous#alert_state.failure_count + 1
    end,
    ThresholdReached = Count >= Rule#alert_rule.failure_threshold,
    RepeatDue = Rule#alert_rule.repeat_every_ms > 0 andalso
        Now - Previous#alert_state.last_notification_ms >= Rule#alert_rule.repeat_every_ms,
    Notify = ThresholdReached andalso (not Previous#alert_state.active orelse RepeatDue),
    Action = case Notify of true -> alert; false -> none end,
    LastNotification = case Notify of true -> Now; false -> Previous#alert_state.last_notification_ms end,
    Active = Previous#alert_state.active orelse Notify,
    Next = Previous#alert_state{
        status = Status,
        failure_count = Count,
        active = Active,
        last_notification_ms = LastNotification
    },
    {Next, Action};
next_state(_Rule, Previous, Status, false, _Now) ->
    Action = case Previous#alert_state.active of
        true -> recovery;
        false -> none
    end,
    {Previous#alert_state{status = Status, failure_count = 0, active = false}, Action}.

dispatch(Channel, Monitor, Result, Rule, Action) ->
    Skip = (Action =:= recovery andalso not Rule#alert_rule.notify_recovery) orelse
        leveilleur_maintenance:active(Monitor, element(2, Result#check_result.key)),
    case Skip of
        true -> ok;
        false ->
            Event = #{
                kind => Action,
                monitor_id => Monitor#monitor.id,
                monitor_name => Monitor#monitor.name,
                project_slug => Monitor#monitor.project_slug,
                status => Result#check_result.status,
                reason => Result#check_result.reason,
                latency_ms => Result#check_result.latency_ms,
                checked_at => element(2, Result#check_result.key)
            },
            _ = spawn(fun() ->
                case leveilleur_alert_channel:test(Channel, Event) of
                    ok -> ok;
                    {error, Reason} -> logger:error("alert delivery failed for ~s: ~0tp", [Channel#alert_channel.name, Reason])
                end
            end),
            ok
    end.
