-module(leveilleur_probe_node).
-behaviour(leveilleur_probe).

-export([check/2]).

check(Config, TimeoutMs) ->
    BaseUrl = maps:get(url, Config),
    Url = binary_to_list(<<BaseUrl/binary, "/api/v1/status">>),
    Token = maps:get(api_key, Config),
    Headers = [
        {"authorization", "Bearer " ++ binary_to_list(Token)},
        {"accept", "application/json"},
        {"user-agent", binary_to_list(leveilleur_util:user_agent())}
    ],
    HttpOptions = [{timeout, TimeoutMs}, {connect_timeout, min(TimeoutMs, 10000)}, {ssl, leveilleur_probe:ssl_options()}],
    Options = [{body_format, binary}],
    case httpc:request(get, {Url, Headers}, HttpOptions, Options) of
        {ok, {{_, 200, _}, _, Body}} -> remote_status(Body);
        {ok, {{_, Status, _}, _, _}} -> {down, {remote_http_status, Status}, #{}};
        {error, Reason} -> {down, Reason, #{}}
    end.

remote_status(Body) ->
    case leveilleur_util:json_decode(Body) of
        {ok, #{<<"data">> := #{<<"status">> := Status, <<"counts">> := Counts}}} ->
            Metrics = #{
                remote_status => Status,
                remote_down => maps:get(<<"down">>, Counts, 0),
                remote_warn => maps:get(<<"warn">>, Counts, 0),
                remote_up => maps:get(<<"up">>, Counts, 0)
            },
            case Status of
                <<"up">> -> {ok, Metrics};
                <<"warn">> -> {warn, <<"remote Le Veilleur reports degraded health">>, Metrics};
                <<"down">> -> {down, <<"remote Le Veilleur reports an outage">>, Metrics};
                _ -> {down, <<"remote Le Veilleur returned an unknown status">>, Metrics}
            end;
        _ -> {down, <<"invalid remote Le Veilleur response">>, #{}}
    end.
