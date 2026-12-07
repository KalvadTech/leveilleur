-module(leveilleur_oidc_sup).
-behaviour(supervisor).

-export([start_link/0, init/1]).

start_link() -> supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    Child = #{
        id => oidcc_provider_configuration_worker,
        start => {oidcc_provider_configuration_worker, start_link, []},
        restart => temporary,
        shutdown => 5000,
        type => worker,
        modules => [oidcc_provider_configuration_worker]
    },
    {ok, {#{strategy => simple_one_for_one, intensity => 5, period => 10}, [Child]}}.
