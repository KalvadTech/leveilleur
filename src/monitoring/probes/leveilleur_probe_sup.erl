-module(leveilleur_probe_sup).
-behaviour(supervisor).

-export([start_link/0, start_prober/1, stop_prober/1, init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

start_prober(Monitor) ->
    supervisor:start_child(?MODULE, [Monitor]).

stop_prober(Pid) ->
    supervisor:terminate_child(?MODULE, Pid).

init([]) ->
    Child = #{
        id => leveilleur_prober,
        start => {leveilleur_prober, start_link, []},
        restart => temporary,
        shutdown => 5000,
        type => worker,
        modules => [leveilleur_prober]
    },
    {ok, {#{strategy => simple_one_for_one, intensity => 20, period => 10}, [Child]}}.
