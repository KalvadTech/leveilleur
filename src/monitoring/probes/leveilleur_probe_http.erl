-module(leveilleur_probe_http).
-behaviour(leveilleur_probe).

-export([check/2]).

check(Config, TimeoutMs) ->
    Url = maps:get(url, Config),
    Method = maps:get(method, Config, get),
    Headers = request_headers(maps:get(headers, Config, #{})),
    HttpOptions = [
        {timeout, TimeoutMs},
        {connect_timeout, min(TimeoutMs, 10000)},
        {autoredirect, maps:get(follow_redirects, Config, false)},
        {ssl, leveilleur_probe:ssl_options()}
    ],
    Options = [{body_format, binary}],
    Request = request(Method, binary_to_list(Url), Headers, Config),
    case httpc:request(Method, Request, HttpOptions, Options) of
        {ok, {{_, StatusCode, _}, ResponseHeaders, Body}} ->
            Metrics = #{
                status_code => StatusCode,
                body_bytes => byte_size(Body),
                content_type => content_type(ResponseHeaders)
            },
            validate_response(StatusCode, Body, Metrics, Config);
        {error, Reason} ->
            {down, Reason, #{}}
    end.

request(Method, Url, Headers, Config) when Method =:= post; Method =:= put; Method =:= patch ->
    ContentType = binary_to_list(maps:get(content_type, Config, <<"application/octet-stream">>)),
    Body = maps:get(body, Config, <<>>),
    {Url, Headers, ContentType, Body};
request(_Method, Url, Headers, _Config) ->
    {Url, Headers}.

request_headers(Headers) ->
    Configured = [{binary_to_list(leveilleur_util:binary(K)), binary_to_list(leveilleur_util:binary(V))}
     || {K, V} <- maps:to_list(Headers)],
    HasUserAgent = lists:any(fun({K, _}) -> string:lowercase(K) =:= "user-agent" end, Configured),
    case HasUserAgent of
        true -> Configured;
        false -> [{"user-agent", binary_to_list(leveilleur_util:user_agent())} | Configured]
    end.

validate_response(StatusCode, Body, Metrics, Config) ->
    Expected = maps:get(expected_status, Config, 200),
    case status_matches(StatusCode, Expected) of
        false ->
            {down, iolist_to_binary(io_lib:format("expected HTTP ~s, got ~b", [expected_label(Expected), StatusCode])), Metrics};
        true ->
            case maps:get(body_contains, Config, <<>>) of
                <<>> -> {ok, Metrics};
                ExpectedBody ->
                    case binary:match(Body, ExpectedBody) of
                        nomatch -> {down, <<"response body does not contain expected text">>, Metrics};
                        _ -> {ok, Metrics}
                    end
            end
    end.

status_matches(Code, Expected) when is_integer(Expected) -> Code =:= Expected;
status_matches(Code, Expected) when is_list(Expected) -> lists:member(Code, Expected);
status_matches(_, _) -> false.

expected_label(Expected) when is_integer(Expected) -> integer_to_binary(Expected);
expected_label(Expected) when is_list(Expected) ->
    iolist_to_binary(lists:join(<<",">>, [integer_to_binary(Code) || Code <- Expected])).

content_type(Headers) ->
    case lists:keyfind("content-type", 1, Headers) of
        {_, Value} -> leveilleur_util:binary(Value);
        false -> undefined
    end.
