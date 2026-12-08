-module(leveilleur_probe_tcp).
-behaviour(leveilleur_probe).

-export([check/2]).

check(Config, TimeoutMs) ->
    Host = binary_to_list(maps:get(host, Config)),
    Port = maps:get(port, Config),
    Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
    Options = [binary, {packet, raw}, {active, false}, {nodelay, true}],
    case gen_tcp:connect(Host, Port, Options, TimeoutMs) of
        {ok, Socket} ->
            Result = check_banner(Socket, maps:get(banner_contains, Config, <<>>), remaining(Deadline)),
            ok = gen_tcp:close(Socket),
            Result;
        {error, Reason} ->
            {down, Reason, #{connected => false}}
    end.

check_banner(_Socket, <<>>, _TimeoutMs) ->
    {ok, #{connected => true, banner_bytes => 0}};
check_banner(Socket, Expected, TimeoutMs) ->
    case gen_tcp:recv(Socket, 0, TimeoutMs) of
        {ok, Banner} ->
            Metrics = #{connected => true, banner_bytes => byte_size(Banner)},
            case binary:match(Banner, Expected) of
                nomatch -> {down, <<"TCP banner does not contain expected text">>, Metrics};
                _ -> {ok, Metrics}
            end;
        {error, Reason} ->
            {down, Reason, #{connected => true, banner_bytes => 0}}
    end.

remaining(Deadline) ->
    max(1, Deadline - erlang:monotonic_time(millisecond)).
