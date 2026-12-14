-module(leveilleur_backup_sup).
-behaviour(supervisor).

-export([ensure_started/0, start_link/0, init/1]).

ensure_started() ->
    case whereis(?MODULE) of
        undefined ->
            case start_link() of
                {ok, Pid} = Ok ->
                    detach(Pid),
                    Ok;
                {error, {already_started, Pid}} ->
                    detach(Pid),
                    {ok, Pid};
                {error, _} = Error -> Error
            end;
        Pid ->
            detach(Pid),
            {ok, Pid}
    end.

detach(Pid) ->
    %% The application master kills its whole process group during restore.
    unlink(Pid),
    true = group_leader(whereis(init), Pid),
    case whereis(leveilleur_backup_worker) of
        undefined -> ok;
        Worker -> true = group_leader(whereis(init), Worker)
    end.

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    Child = #{
        id => leveilleur_backup_worker,
        start => {leveilleur_backup_worker, start_link, []},
        restart => permanent,
        shutdown => 60000,
        type => worker,
        modules => [leveilleur_backup_worker]
    },
    {ok, {#{strategy => one_for_one, intensity => 5, period => 10}, [Child]}}.
