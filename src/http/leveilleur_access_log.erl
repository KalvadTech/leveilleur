-module(leveilleur_access_log).
-behaviour(roadrunner_middleware).

-export([call/3]).

call(Req, Next, _State) ->
    Started = erlang:monotonic_time(microsecond),
    try Next(Req) of
        {Response, Req1} ->
            log_access(Req, status(Response), Started),
            {error_page(Response, Req), Req1}
    catch
        Class:Reason:Stacktrace ->
            log_access(Req, 500, Started),
            erlang:raise(Class, Reason, Stacktrace)
    end.

error_page({Status, Headers, Body}, Req) when is_integer(Status), Status >= 500 ->
    {Status, NewHeaders, NewBody} = leveilleur_error_page:response(
        Status, maps:from_list(Headers), Body, roadrunner_req:request_id(Req)
    ),
    {Status, maps:to_list(NewHeaders), NewBody};
error_page(Response, _Req) -> Response.

status({Status, _Headers, _Body}) when is_integer(Status) -> Status;
status(Response) when element(1, Response) =:= websocket -> 101;
status(Response) when is_integer(element(2, Response)) -> element(2, Response);
status(_Response) -> 200.

log_access(Req, Status, Started) ->
    Duration = (erlang:monotonic_time(microsecond) - Started) div 1000,
    RequestId = roadrunner_req:request_id(Req),
    Method = roadrunner_req:method(Req),
    Path = roadrunner_req:raw_path(Req),
    Peer = peer(roadrunner_req:peer(Req)),
    case Path of
        <<"/healthz">> ->
            logger:debug("http_request request_id=~s method=~s path=~s status=~b duration_ms=~b peer=~s", [RequestId, Method, Path, Status, Duration, Peer]);
        _ ->
            logger:info("http_request request_id=~s method=~s path=~s status=~b duration_ms=~b peer=~s", [RequestId, Method, Path, Status, Duration, Peer])
    end,
    case Status >= 500 of
        true ->
            leveilleur_sentry:capture_message(error, <<"HTTP server error">>, #{
                request_id => RequestId,
                method => Method,
                path => Path,
                status => Status,
                duration_ms => Duration,
                peer => Peer
            });
        false -> ok
    end.

peer({Address, _Port}) -> iolist_to_binary(inet:ntoa(Address));
peer(undefined) -> <<"unknown">>.
