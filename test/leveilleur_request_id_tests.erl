-module(leveilleur_request_id_tests).
-include_lib("arizona/include/arizona_stateful.hrl").
-include_lib("eunit/include/eunit.hrl").

-define(LISTENER, leveilleur_request_id_listener).

-export([mount/1, render/1, capture/2]).

mount(_Bindings) -> error(test_crash).

render(Bindings) -> ?html({'div', [{id, ?get(id)}], [<<"never rendered">>]}).

capture(Req, Bindings) ->
    case whereis(?MODULE) of
        undefined -> ok;
        Pid -> Pid ! {arizona_request_id, arizona_req:request_id(Req)}
    end,
    {cont, Req, Bindings}.

request_id_test_() ->
    {setup, fun setup/0, fun cleanup/1, fun(Port) ->
        {"a live page crash shows the branded page with the access log ID", fun() ->
            true = register(?MODULE, self()),
            try
                {Status, Headers, Body} = get(Port, <<"/crash">>),
                ArizonaId =
                    receive
                        {arizona_request_id, Id} -> Id
                    after 5000 -> error(no_request_id)
                    end,
                ?assertEqual(500, Status),
                ?assertMatch(<<"text/html", _/binary>>, maps:get(<<"content-type">>, Headers)),
                ?assertNotEqual(nomatch, binary:match(Body, <<"Request failed">>)),
                ?assertMatch(
                    {match, _}, re:run(Body, <<"Error ID: (<!--[^>]*-->)?", ArizonaId/binary>>)
                )
            after
                unregister(?MODULE)
            end
        end}
    end}.

get(Port, Path) ->
    {ok, Socket} = gen_tcp:connect({127, 0, 0, 1}, Port, [binary, {active, false}]),
    ok = gen_tcp:send(Socket, [
        <<"GET ">>, Path, <<" HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n">>
    ]),
    Response = recv_all(Socket, <<>>),
    ok = gen_tcp:close(Socket),
    [Head, Body] = binary:split(Response, <<"\r\n\r\n">>),
    [StatusLine | HeaderLines] = binary:split(Head, <<"\r\n">>, [global]),
    [_, Code | _] = binary:split(StatusLine, <<" ">>, [global]),
    Headers = maps:from_list([header(Line) || Line <- HeaderLines]),
    {binary_to_integer(Code), Headers, Body}.

header(Line) ->
    [Name, Value] = binary:split(Line, <<": ">>),
    {string:lowercase(Name), Value}.

recv_all(Socket, Acc) ->
    case gen_tcp:recv(Socket, 0, 5000) of
        {ok, Data} -> recv_all(Socket, <<Acc/binary, Data/binary>>);
        {error, closed} -> Acc
    end.

setup() ->
    {ok, _} = application:ensure_all_started([arizona, roadrunner]),
    Route =
        {live, <<"/crash">>, ?MODULE, #{
            bindings => #{id => <<"crash">>}, middlewares => [{?MODULE, capture}]
        }},
    {ok, _} = leveilleur_http:start_listener(?LISTENER, 0, [], [Route]),
    roadrunner_listener:port(?LISTENER).

cleanup(_Port) ->
    ok = leveilleur_http:stop_listener(?LISTENER).
