-module(leveilleur_app).
-behaviour(application).

-export([start/2, stop/1]).

start(_StartType, _StartArgs) ->
    ok = logger:set_primary_config(level, log_level()),
    DataDir = leveilleur_util:data_dir(),
    ok = filelib:ensure_path(DataDir),
    ok = application:set_env(mnesia, dir, filename:join(DataDir, "mnesia")),
    %% It only signs who is looking at a live page, so a new key costs each open
    %% page one reload after a restart. Nothing stored depends on it.
    ok = application:set_env(arizona, secret_key, crypto:strong_rand_bytes(32)),
    case leveilleur_sup:start_link() of
        {ok, _Pid} = Ok ->
            {ok, _} = leveilleur_backup_sup:ensure_started(),
            Ok;
        {error, _} = Error -> Error
    end.

stop(_State) ->
    ok = leveilleur_http:stop(),
    _ = application:stop(mnesia),
    ok.

log_level() ->
    case os:getenv("LOG_LEVEL", "info") of
        "debug" -> debug;
        "notice" -> notice;
        "warning" -> warning;
        "error" -> error;
        _ -> info
    end.
