-module(leveilleur_scheduler_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

scheduler_test_() ->
    {setup, fun setup/0, fun cleanup/1, fun(State) ->
        {timeout, 30,
            {"a slow manual check does not block the scheduler", fun() -> slow_check(State) end}}
    end}.

slow_check(#{silent_port := SilentPort}) ->
    {ok, #monitor{id = Id}} = leveilleur_service:create_monitor(#{
        <<"name">> => <<"Silent">>,
        <<"project_slug">> => <<"default">>,
        <<"type">> => <<"tcp">>,
        <<"config">> => #{
            <<"host">> => <<"127.0.0.1">>,
            <<"port">> => SilentPort,
            <<"banner_contains">> => <<"hello">>
        },
        <<"interval_ms">> => 60000,
        <<"timeout_ms">> => 3000,
        <<"enabled">> => true
    }),
    Parent = self(),
    _ = spawn_link(fun() -> Parent ! {checked, leveilleur_scheduler:check_now(Id)} end),
    timer:sleep(200),
    {Micros, _} = timer:tc(fun() -> sys:get_state(leveilleur_scheduler) end),
    ?assert(Micros < 500000),
    receive
        {checked, Result} -> ?assertMatch({ok, _}, Result)
    after 10000 -> error(check_timeout)
    end.

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-scheduler-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDataDir = os:getenv("DATA_DIR"),
    PreviousMnesiaDir = application:get_env(mnesia, dir),
    PreviousPort = os:getenv("PORT"),
    true = os:putenv("DATA_DIR", Dir),
    true = os:putenv("PORT", integer_to_list(free_port())),
    ok = filelib:ensure_path(Dir),
    {ok, Silent} = gen_tcp:listen(0, [{ip, {127, 0, 0, 1}}, {active, false}]),
    {ok, SilentPort} = inet:port(Silent),
    {ok, _} = application:ensure_all_started(leveilleur),
    #{
        silent => Silent,
        silent_port => SilentPort,
        data_dir => Dir,
        previous_data_dir => PreviousDataDir,
        previous_mnesia_dir => PreviousMnesiaDir,
        previous_port => PreviousPort
    }.

cleanup(State) ->
    _ = application:stop(leveilleur),
    _ = leveilleur_http:stop(),
    case whereis(leveilleur_backup_sup) of
        undefined -> ok;
        _ -> supervisor:stop(leveilleur_backup_sup)
    end,
    _ = application:stop(mnesia),
    ok = gen_tcp:close(maps:get(silent, State)),
    restore_env("DATA_DIR", maps:get(previous_data_dir, State)),
    restore_env("PORT", maps:get(previous_port, State)),
    case maps:get(previous_mnesia_dir, State) of
        undefined -> application:unset_env(mnesia, dir);
        {ok, MnesiaDir} -> application:set_env(mnesia, dir, MnesiaDir)
    end,
    _ = file:del_dir_r(maps:get(data_dir, State)),
    ok.

restore_env(Name, false) -> os:unsetenv(Name);
restore_env(Name, Value) -> os:putenv(Name, Value).

free_port() ->
    {ok, Socket} = gen_tcp:listen(0, [{ip, {127, 0, 0, 1}}]),
    {ok, Port} = inet:port(Socket),
    ok = gen_tcp:close(Socket),
    Port.
