-module(leveilleur_alert_webhook).
-compile({no_auto_import, [send/2]}).
-behaviour(leveilleur_alert_channel).

-export([send/2]).

send(Config, Event) ->
    Url = binary_to_list(maps:get(url, Config)),
    Configured = [
        {binary_to_list(leveilleur_util:binary(K)), binary_to_list(leveilleur_util:binary(V))}
        || {K, V} <- maps:to_list(maps:get(headers, Config, #{}))
    ],
    HasUserAgent = lists:any(fun({K, _}) -> string:lowercase(K) =:= "user-agent" end, Configured),
    Headers = case HasUserAgent of
        true -> Configured;
        false -> [{"user-agent", binary_to_list(leveilleur_util:user_agent())} | Configured]
    end,
    Body = leveilleur_util:json_encode(Event),
    Request = {Url, Headers, "application/json", Body},
    HttpOptions = [{timeout, maps:get(timeout_ms, Config, 10000)}, {connect_timeout, 5000}, {ssl, leveilleur_probe:ssl_options()}],
    Options = [{body_format, binary}],
    case httpc:request(post, Request, HttpOptions, Options) of
        {ok, {{_, Status, _}, _, _}} when Status >= 200, Status < 300 -> ok;
        {ok, {{_, Status, _}, _, Response}} -> {error, {http_status, Status, Response}};
        {error, Reason} -> {error, Reason}
    end.
