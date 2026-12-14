-module(leveilleur_backup_worker).
-behaviour(gen_server).

-export([start_link/0, reload/0, run_now/0, restore/1, test_connection/0, refresh_archives/0, status/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

reload() ->
    case whereis(?MODULE) of
        undefined -> ok;
        _ ->
            gen_server:cast(?MODULE, reload),
            ok
    end.

run_now() ->
    call(run_now).

restore(Key) ->
    call({restore, Key}).

test_connection() ->
    call(test_connection).

refresh_archives() ->
    call(refresh_archives).

status() ->
    persistent_term:get({?MODULE, status}, default_status()).

init([]) ->
    State0 = #{
        operation => idle,
        archives => [],
        archives_error => undefined,
        last_backup => leveilleur_store:setting(backup_last_backup, undefined),
        last_restore => leveilleur_store:setting(backup_last_restore, undefined),
        last_test => undefined,
        timer => undefined,
        timer_ref => undefined,
        next_run => undefined
    },
    State = schedule(State0),
    persist_status(State),
    case maps:get(endpoint, leveilleur_backup_config:current()) of
        <<>> -> ok;
        _ -> self() ! refresh_archives
    end,
    {ok, State}.

handle_call(run_now, _From, State) ->
    {Reply, Next} = accept(backup, run_backup, State),
    {reply, Reply, Next};
handle_call({restore, Key}, _From, State) ->
    {Reply, Next} = accept(restore, {run_restore, Key}, State),
    {reply, Reply, Next};
handle_call(test_connection, _From, State) ->
    {Reply, Next} = accept(test, run_test, State),
    {reply, Reply, Next};
handle_call(refresh_archives, _From, State) ->
    {Reply, Next} = accept(refresh, refresh_archives, State),
    {reply, Reply, Next};
handle_call(status, _From, State) ->
    {reply, public_state(State), State};
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_request}, State}.

handle_cast(reload, State) ->
    Next = schedule(State),
    case maps:get(endpoint, leveilleur_backup_config:current()) of
        <<>> ->
            Cleared = Next#{archives => [], archives_error => undefined},
            notify(Cleared),
            {noreply, Cleared};
        _ ->
            self() ! refresh_archives,
            {noreply, Next}
    end;
handle_cast(_Request, State) -> {noreply, State}.

handle_info(run_backup, State) ->
    StartedAt = erlang:system_time(millisecond),
    Result = leveilleur_backup_s3:create(),
    Last = operation_result(Result, StartedAt),
    ok = leveilleur_store:put_setting(backup_last_backup, Last),
    Next0 = State#{operation => idle, last_backup => Last},
    Next = load_archives(Next0),
    notify(Next),
    {noreply, schedule(Next)};
handle_info({run_restore, Key}, State) ->
    StartedAt = erlang:system_time(millisecond),
    Result = restore_archive(Key),
    Last = operation_result(Result, StartedAt),
    ok = leveilleur_store:put_setting(backup_last_restore, Last),
    Next0 = State#{operation => idle, last_restore => Last},
    Next = load_archives(Next0),
    notify(Next),
    {noreply, schedule(Next)};
handle_info(run_test, State) ->
    Result = leveilleur_backup_s3:test(),
    Last = case Result of
        ok -> #{status => ok, finished_at => now_iso()};
        {error, Reason} -> #{status => error, error => leveilleur_util:format_reason(Reason), finished_at => now_iso()}
    end,
    Next = State#{operation => idle, last_test => Last},
    notify(Next),
    {noreply, Next};
handle_info(refresh_archives, State) ->
    Next = load_archives(State#{operation => idle}),
    notify(Next),
    {noreply, Next};
handle_info({scheduled, Ref}, #{timer_ref := Ref} = State) ->
    case whereis(leveilleur_sup) of
        undefined -> {noreply, schedule(State#{operation => idle})};
        _ ->
            Next = State#{operation => backup, timer => undefined, timer_ref => undefined, next_run => undefined},
            notify(Next),
            self() ! run_backup,
            {noreply, Next}
    end;
handle_info({scheduled, _Ref}, State) -> {noreply, State};
handle_info(_Info, State) -> {noreply, State}.

terminate(_Reason, State) ->
    cancel_timer(maps:get(timer, State)),
    ok.

accept(_Operation, _Message, #{operation := Operation} = State) when Operation =/= idle ->
    {{error, {busy, Operation}}, State};
accept(Operation, Message, State) ->
    self() ! Message,
    Next = State#{operation => Operation},
    notify(Next),
    {{ok, accepted}, Next}.

restore_archive(Key) ->
    case leveilleur_backup_s3:download(Key) of
        {ok, #{path := Path}} ->
            try leveilleur_backup:restore(Path, #{preserve_settings => [backup]})
            after file:delete(Path)
            end;
        {error, _} = Error -> Error
    end.

load_archives(State) ->
    case leveilleur_backup_s3:list() of
        {ok, Archives} -> State#{archives => Archives, archives_error => undefined};
        {error, Reason} -> State#{archives => [], archives_error => leveilleur_util:format_reason(Reason)}
    end.

schedule(State) ->
    Next = do_schedule(State),
    persist_status(Next),
    Next.

do_schedule(State) ->
    cancel_timer(maps:get(timer, State)),
    Config = leveilleur_backup_config:current(),
    case maps:get(schedule_enabled, Config) andalso whereis(leveilleur_sup) =/= undefined of
        false -> State#{timer => undefined, timer_ref => undefined, next_run => undefined};
        true ->
            case leveilleur_cron:next(maps:get(cron, Config), erlang:system_time(millisecond)) of
                {ok, NextRun} ->
                    Ref = make_ref(),
                    Delay = max(1000, NextRun - erlang:system_time(millisecond)),
                    Timer = erlang:send_after(Delay, self(), {scheduled, Ref}),
                    State#{timer => Timer, timer_ref => Ref, next_run => NextRun};
                {error, Reason} ->
                    logger:error("Invalid backup cron: ~ts", [Reason]),
                    State#{timer => undefined, timer_ref => undefined, next_run => undefined}
            end
    end.

public_state(State) ->
    #{
        operation => maps:get(operation, State),
        archives => maps:get(archives, State),
        archives_error => maps:get(archives_error, State),
        last_backup => maps:get(last_backup, State),
        last_restore => maps:get(last_restore, State),
        last_test => maps:get(last_test, State),
        next_run => maps:get(next_run, State),
        next_run_at => case maps:get(next_run, State) of
            undefined -> undefined;
            NextRun -> leveilleur_util:iso8601(NextRun)
        end
    }.

operation_result({ok, Remote}, StartedAt) when is_map(Remote) ->
    #{status => ok, remote => Remote, started_at => leveilleur_util:iso8601(StartedAt), finished_at => now_iso()};
operation_result({ok, Safety}, StartedAt) ->
    #{status => ok, safety => leveilleur_util:binary(Safety), started_at => leveilleur_util:iso8601(StartedAt), finished_at => now_iso()};
operation_result({error, Reason}, StartedAt) ->
    #{status => error, error => leveilleur_util:format_reason(Reason), started_at => leveilleur_util:iso8601(StartedAt), finished_at => now_iso()}.

notify(State) ->
    persist_status(State),
    arizona_pubsub:broadcast(leveilleur_config, backup_changed),
    ok.

persist_status(State) ->
    persistent_term:put({?MODULE, status}, public_state(State)),
    ok.

default_status() ->
    #{
        operation => idle,
        archives => [],
        archives_error => undefined,
        last_backup => undefined,
        last_restore => undefined,
        last_test => undefined,
        next_run => undefined,
        next_run_at => undefined
    }.

cancel_timer(undefined) -> ok;
cancel_timer(Timer) ->
    _ = erlang:cancel_timer(Timer),
    ok.

now_iso() -> leveilleur_util:iso8601(erlang:system_time(millisecond)).

call(Request) ->
    case whereis(?MODULE) of
        undefined -> {error, backup_unavailable};
        _ ->
            try gen_server:call(?MODULE, Request, 1000)
            catch exit:_ -> {error, busy}
            end
    end.
