-module(leveilleur_admin_redirect_handler).

-export([init/2]).

init(Req0, State) ->
    Req = leveilleur_http_util:redirect(303, <<"/admin/monitors">>, Req0),
    {ok, Req, State}.
