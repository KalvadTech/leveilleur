-module(leveilleur_sentry_logger).
-behaviour(logger_handler).

-export([log/2]).

log(#{level := Level} = Event, _Config) when Level =:= error; Level =:= critical; Level =:= alert; Level =:= emergency ->
    leveilleur_sentry:capture(Event),
    ok;
log(_Event, _Config) -> ok.
