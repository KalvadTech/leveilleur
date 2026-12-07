-module(leveilleur_alert_ntfy).
-compile({no_auto_import, [send/2]}).
-behaviour(leveilleur_alert_channel).

-export([send/2]).

send(Config, Event) ->
    Url = binary_to_list(maps:get(url, Config)),
    Title = title(Event),
    Body = iolist_to_binary([
        maps:get(reason, Event, <<"test notification">>),
        <<"\nMonitor: ">>, maps:get(monitor_name, Event, <<"Le Veilleur test">>)
    ]),
    Headers0 = [
        {"Title", binary_to_list(Title)},
        {"Priority", binary_to_list(leveilleur_util:binary(maps:get(priority, Config, <<"default">>)))},
        {"Tags", binary_to_list(maps:get(tags, Config, <<"chart_with_upwards_trend">>))}
    ],
    Headers = case maps:get(token, Config, <<>>) of
        <<>> -> Headers0;
        Token -> [{"Authorization", "Bearer " ++ binary_to_list(Token)} | Headers0]
    end,
    Request = {Url, Headers, "text/plain; charset=utf-8", Body},
    HttpOptions = [{timeout, maps:get(timeout_ms, Config, 10000)}, {connect_timeout, 5000}, {ssl, leveilleur_probe:ssl_options()}],
    Options = [{body_format, binary}],
    case httpc:request(post, Request, HttpOptions, Options) of
        {ok, {{_, Status, _}, _, _}} when Status >= 200, Status < 300 -> ok;
        {ok, {{_, Status, _}, _, Response}} -> {error, {http_status, Status, Response}};
        {error, Reason} -> {error, Reason}
    end.

title(#{kind := alert, monitor_name := Name, status := Status}) ->
    <<Name/binary, " is ", (leveilleur_util:binary(Status))/binary>>;
title(#{kind := recovery, monitor_name := Name}) ->
    <<Name/binary, " recovered">>;
title(_) ->
    <<"Le Veilleur test">>.
