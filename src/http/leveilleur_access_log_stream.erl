-module(leveilleur_access_log_stream).
-behaviour(cowboy_stream).

-export([init/3, data/4, info/3, terminate/3, early_error/5]).

%% arizona_cowboy keeps an ID already set under arizona_request_id, so its
%% crash logs and error page show the same ID as this log. The key is not public
%% API: leveilleur_request_id_tests fails if it stops working.
init(StreamID, Req, Opts) ->
    RequestId = leveilleur_util:token(6),
    {Commands, Next} = cowboy_stream:init(StreamID, Req#{arizona_request_id => RequestId}, Opts),
    {Peer, _Port} = cowboy_req:peer(Req),
    State = #{
        next => Next,
        started => erlang:monotonic_time(microsecond),
        request_id => RequestId,
        method => cowboy_req:method(Req),
        path => cowboy_req:path(Req),
        peer => iolist_to_binary(inet:ntoa(Peer)),
        status => undefined
    },
    {Commands, State}.

data(StreamID, IsFin, Data, #{next := Next0} = State) ->
    {Commands, Next} = cowboy_stream:data(StreamID, IsFin, Data, Next0),
    {Commands, State#{next => Next}}.

info(StreamID, {response, Status, Headers, Body}, #{next := Next0} = State) ->
    {NewStatus, NewHeaders, NewBody} = leveilleur_error_page:response(Status, Headers, Body, maps:get(request_id, State)),
    {Commands, Next} = cowboy_stream:info(StreamID, {response, NewStatus, NewHeaders, NewBody}, Next0),
    {Commands, State#{next => Next, status => status_integer(Status)}};
info(StreamID, {headers, Status, _} = Info, #{next := Next0} = State) ->
    {Commands, Next} = cowboy_stream:info(StreamID, Info, Next0),
    {Commands, State#{next => Next, status => status_integer(Status)}};
info(StreamID, {switch_protocol, _, _, _} = Info, #{next := Next0} = State) ->
    {Commands, Next} = cowboy_stream:info(StreamID, Info, Next0),
    {Commands, State#{next => Next, status => 101}};
info(StreamID, {'EXIT', _Pid, Reason} = Info, #{next := Next0} = State) ->
    {Commands, Next} = cowboy_stream:info(StreamID, Info, Next0),
    Status = case Reason of
        normal -> maps:get(status, State);
        shutdown -> maps:get(status, State);
        {shutdown, _} -> maps:get(status, State);
        _ -> 500
    end,
    {Commands, State#{next => Next, status => Status}};
info(StreamID, Info, #{next := Next0} = State) ->
    {Commands, Next} = cowboy_stream:info(StreamID, Info, Next0),
    {Commands, State#{next => Next}}.

terminate(StreamID, Reason, #{next := Next} = State) ->
    _ = cowboy_stream:terminate(StreamID, Reason, Next),
    log_access(State),
    ok.

early_error(StreamID, Reason, PartialReq, {response, Status, Headers, Body}, Opts) ->
    {NewStatus, NewHeaders, NewBody} = leveilleur_error_page:response(Status, Headers, Body, leveilleur_util:token(6)),
    cowboy_stream:early_error(StreamID, Reason, PartialReq, {response, NewStatus, NewHeaders, NewBody}, Opts);
early_error(StreamID, Reason, PartialReq, Resp, Opts) ->
    cowboy_stream:early_error(StreamID, Reason, PartialReq, Resp, Opts).

log_access(State) ->
    Status = case maps:get(status, State) of undefined -> 500; Value -> Value end,
    Duration = (erlang:monotonic_time(microsecond) - maps:get(started, State)) div 1000,
    RequestId = maps:get(request_id, State),
    Method = maps:get(method, State),
    Path = maps:get(path, State),
    Peer = maps:get(peer, State),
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

status_integer(Status) when is_integer(Status) -> Status;
status_integer(Status) when is_binary(Status) ->
    try binary_to_integer(binary:part(Status, 0, 3)) catch _:_ -> 500 end;
status_integer(_) -> 500.
