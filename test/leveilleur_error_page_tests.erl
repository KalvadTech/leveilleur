-module(leveilleur_error_page_tests).

-include_lib("eunit/include/eunit.hrl").

error_page_test_() ->
    [
        {"HTML 500 becomes a visible error page", fun html_error/0},
        {"JSON errors stay unchanged", fun json_error/0},
        {"successful responses stay unchanged", fun success_response/0},
        {"LiveView failures have visible hooks", fun live_hooks/0},
        {"the access log keeps other responses as they are", fun logged_response/0},
        {"the access log puts the error page on an HTML 502", fun logged_error/0},
        {"the access log passes a crash on to the server", fun logged_crash/0}
    ].

html_error() ->
    {500, Headers, Html} = leveilleur_error_page:response(
        500,
        #{<<"content-type">> => <<"text/html; charset=utf-8">>},
        <<"<h1>Internal Server Error</h1>">>,
        <<"request-123">>
    ),
    ?assertEqual(integer_to_binary(byte_size(Html)), maps:get(<<"content-length">>, Headers)),
    ?assertEqual(<<"no-store">>, maps:get(<<"cache-control">>, Headers)),
    Visible = iolist_to_binary(re:replace(Html, <<"<!--(?:az:[^>]*|/az)-->">>, <<>>, [global])),
    assert_contains(Visible, [
        <<"HTTP 500">>,
        <<"Request failed">>,
        <<"request-123">>,
        <<"The error has been logged.">>,
        leveilleur_util:static_path(<<"app.css">>),
        <<"Retry">>
    ]),
    ?assertEqual(nomatch, binary:match(Html, <<"<h1>Internal Server Error</h1>">>)).

json_error() ->
    Headers = #{<<"content-type">> => <<"application/json; charset=utf-8">>},
    Body = <<"{\"error\":true}">>,
    ?assertEqual(
        {500, Headers, Body},
        leveilleur_error_page:response(500, Headers, Body, <<"request-123">>)
    ).

success_response() ->
    Headers = #{<<"content-type">> => <<"text/html; charset=utf-8">>},
    Body = <<"ok">>,
    ?assertEqual(
        {200, Headers, Body},
        leveilleur_error_page:response(200, Headers, Body, <<"request-123">>)
    ).

logged_response() ->
    Req = request(),
    lists:foreach(
        fun(Response) ->
            ?assertEqual(
                {Response, Req},
                leveilleur_access_log:call(Req, fun(R) -> {Response, R} end, #{})
            )
        end,
        [
            {200, [{<<"set-cookie">>, <<"a=1">>}, {<<"set-cookie">>, <<"b=2">>}], <<"ok">>},
            {502, [{<<"content-type">>, <<"application/json">>}], <<"{}">>},
            {websocket, ?MODULE, #{}}
        ]
    ).

logged_error() ->
    Response = {502, [{<<"content-type">>, <<"text/html; charset=utf-8">>}], <<"bare">>},
    {{502, _Headers, Html}, _Req} = leveilleur_access_log:call(
        request(), fun(R) -> {Response, R} end, #{}
    ),
    assert_contains(Html, [<<"Request failed">>, <<"request-123">>]).

logged_crash() ->
    ?assertError(boom, leveilleur_access_log:call(request(), fun(_) -> error(boom) end, #{})).

request() ->
    #{
        peer => {{127, 0, 0, 1}, 12345},
        method => <<"GET">>,
        target => <<"/healthz">>,
        path => <<"/healthz">>,
        headers => [],
        version => {1, 1},
        request_id => <<"request-123">>
    }.

live_hooks() ->
    {ok, Source} = file:read_file(filename:join(["priv", "static", "live.js"])),
    assert_contains(Source, [
        <<"arizona:disconnected">>,
        <<"code === 4500">>,
        <<"code === 4501">>,
        <<"Arizona error">>,
        <<"unhandledrejection">>,
        <<"role', 'alert'">>,
        <<"location.reload()">>,
        <<"Dismiss">>
    ]).

assert_contains(Html, Needles) ->
    lists:foreach(
        fun(Needle) ->
            case binary:match(Html, Needle) of
                nomatch -> erlang:error({missing, Needle});
                _ -> ok
            end
        end,
        Needles
    ).
