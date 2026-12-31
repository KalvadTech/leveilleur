-module(leveilleur_admin_redirect_handler).

-behaviour(roadrunner_handler).

-export([handle/1]).

handle(Req) ->
    leveilleur_http_util:redirect(303, <<"/admin/monitors">>, Req).
