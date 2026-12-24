-module(leveilleur_redirect_uri_tests).

-include_lib("eunit/include/eunit.hrl").
-include("leveilleur.hrl").

-export([init/2]).

init(Req, State) ->
    Uri = leveilleur_http_util:redirect_uri(Req),
    {ok, cowboy_req:reply(200, #{}, Uri, Req), State}.

redirect_uri_test_() ->
    {setup, fun setup/0, fun cleanup/1, fun(#{port := Port}) ->
        {inorder, [
            {"a proxied https request without a port gets no port", fun() ->
                ?assertEqual(
                    <<"https://watch.example.com/auth/oidc/callback">>,
                    get(Port, <<"watch.example.com">>, [{<<"x-forwarded-proto">>, <<"https">>}])
                )
            end},
            {"an explicit port is kept", fun() ->
                ?assertEqual(
                    <<"https://watch.example.com:80/auth/oidc/callback">>,
                    get(Port, <<"watch.example.com:80">>, [{<<"x-forwarded-proto">>, <<"https">>}])
                ),
                ?assertEqual(
                    <<"http://localhost:8080/auth/oidc/callback">>,
                    get(Port, <<"localhost:8080">>, [])
                )
            end},
            {"the public URL wins over the request", fun() ->
                with_setting(public_url, <<"https://status.example.com">>, fun() ->
                    ?assertEqual(
                        <<"https://status.example.com/auth/oidc/callback">>,
                        get(Port, <<"other.example.com:8080">>, [])
                    )
                end)
            end},
            {"the OIDC redirect URI wins over the public URL", fun() ->
                with_setting(public_url, <<"https://status.example.com">>, fun() ->
                    with_setting(
                        oidc,
                        #{redirect_uri => <<"https://sso.example.com/callback">>},
                        fun() ->
                            ?assertEqual(
                                <<"https://sso.example.com/callback">>,
                                get(Port, <<"other.example.com">>, [])
                            )
                        end
                    )
                end)
            end}
        ]}
    end}.

get(Port, Host, Headers) ->
    {ok, Socket} = gen_tcp:connect({127, 0, 0, 1}, Port, [binary, {active, false}]),
    ok = gen_tcp:send(Socket, [
        <<"GET / HTTP/1.1\r\nHost: ">>,
        Host,
        <<"\r\nConnection: close\r\n">>,
        [[Name, <<": ">>, Value, <<"\r\n">>] || {Name, Value} <- Headers],
        <<"\r\n">>
    ]),
    Response = recv_all(Socket, <<>>),
    ok = gen_tcp:close(Socket),
    [Head, Body] = binary:split(Response, <<"\r\n\r\n">>),
    ?assertMatch(<<"HTTP/1.1 200", _/binary>>, Head),
    Body.

recv_all(Socket, Acc) ->
    case gen_tcp:recv(Socket, 0, 5000) of
        {ok, Data} -> recv_all(Socket, <<Acc/binary, Data/binary>>);
        {error, closed} -> Acc
    end.

with_setting(Key, Value, Fun) ->
    ok = mnesia:dirty_write(#settings{key = Key, value = Value}),
    try
        Fun()
    after
        ok = mnesia:dirty_delete(settings, Key)
    end.

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-redirect-uri-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    {atomic, ok} = mnesia:create_table(settings, [
        {attributes, record_info(fields, settings)}, {ram_copies, [node()]}
    ]),
    ok = mnesia:wait_for_tables([settings], 5000),
    {ok, _} = application:ensure_all_started(cowboy),
    Dispatch = cowboy_router:compile([{'_', [{"/", ?MODULE, []}]}]),
    {ok, _} = cowboy:start_clear(?MODULE, [{port, 0}], #{env => #{dispatch => Dispatch}}),
    #{port => ranch:get_port(?MODULE), dir => Dir, previous_dir => PreviousDir}.

cleanup(#{dir := Dir, previous_dir := PreviousDir}) ->
    ok = cowboy:stop_listener(?MODULE),
    _ = application:stop(mnesia),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    _ = file:del_dir_r(Dir),
    ok.
