-module(leveilleur_alert_ntfy).
-compile({no_auto_import, [send/2]}).
-behaviour(leveilleur_alert_channel).

-export([send/2]).

send(Config, Event) ->
    Url = binary_to_list(maps:get(url, Config)),
    Title = leveilleur_alert_template:title(Event),
    Body = leveilleur_alert_template:markdown(Event),
    Headers0 = [
        {"user-agent", binary_to_list(leveilleur_util:user_agent())},
        {"Title", binary_to_list(Title)},
        {"Priority", binary_to_list(leveilleur_util:binary(maps:get(priority, Config, <<"default">>)))},
        {"Tags", binary_to_list(maps:get(tags, Config, <<"chart_with_upwards_trend">>))}
    ],
    Headers = case maps:get(token, Config, <<>>) of
        <<>> -> Headers0;
        Token -> [{"Authorization", "Bearer " ++ binary_to_list(Token)} | Headers0]
    end,
    Request = {Url, Headers, "text/markdown; charset=utf-8", Body},
    HttpOptions = [{timeout, maps:get(timeout_ms, Config, 10000)}, {connect_timeout, 5000}, {ssl, leveilleur_probe:ssl_options()}],
    Options = [{body_format, binary}],
    case httpc:request(post, Request, HttpOptions, Options) of
        {ok, {{_, Status, _}, _, _}} when Status >= 200, Status < 300 -> ok;
        {ok, {{_, Status, _}, _, Response}} -> {error, {http_status, Status, Response}};
        {error, Reason} -> {error, Reason}
    end.
