-module(leveilleur_sup).
-behaviour(supervisor).

-export([start_link/0, init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    Children = [
        child(leveilleur_mnesia, worker),
        child(leveilleur_sentry, worker),
        child(leveilleur_probe_sup, supervisor),
        child(leveilleur_scheduler, worker),
        child(leveilleur_alerter, worker),
        child(leveilleur_flusher, worker),
        child(leveilleur_oidc_sup, supervisor),
        child(leveilleur_http, worker)
    ],
    {ok, {#{strategy => one_for_one, intensity => 10, period => 10}, Children}}.

child(Module, Type) ->
    #{
        id => Module,
        start => {Module, start_link, []},
        restart => permanent,
        shutdown => case Type of supervisor -> infinity; worker -> 10000 end,
        type => Type,
        modules => [Module]
    }.
