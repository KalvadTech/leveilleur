-module(leveilleur_live_access_tests).

-include_lib("eunit/include/eunit.hrl").
-include("leveilleur.hrl").

-export([log/2]).

-define(ADMIN_MARKER, <<"CONTROL PLANE">>).

live_access_test_() ->
    {setup, fun setup/0, fun cleanup/1, fun(State) ->
        {inorder, [
            {"anonymous HTTP to an admin page redirects", fun() -> anonymous_http(State) end},
            {"anonymous HTTP with an empty segment redirects", fun() ->
                anonymous_empty_segment(State)
            end},
            {"anonymous HTTP with an encoded segment redirects", fun() ->
                anonymous_encoded_segment(State)
            end},
            {"other spellings of a page redirect to its path", fun() -> one_url(State) end},
            {"a refused WebSocket upgrade closes with 4502", fun() -> refused_upgrade(State) end},
            {"anonymous WebSocket navigate to admin is refused", fun() ->
                anonymous_navigate(State)
            end},
            {"anonymous WebSocket navigate to the wallboard is refused", fun() ->
                anonymous_wallboard(State)
            end},
            {"read-only WebSocket navigate to admin is refused", fun() ->
                reader_navigate(State)
            end},
            {"admin WebSocket navigate to admin works", fun() -> admin_navigate(State) end},
            {"OIDC keeps the login choice", fun() -> oidc_login_choice(State) end},
            {"OIDC only skips the login choice", fun() -> oidc_only_login(State) end},
            {"OIDC button shows the provider name", fun() -> oidc_button_name(State) end},
            {"static files under the build version are cached for good", fun() ->
                static_current_version(State)
            end},
            {"static files under another version are revalidated", fun() ->
                static_other_version(State)
            end},
            {"a missing static file is not cached", fun() -> static_missing(State) end},
            {"Arizona assets are revalidated", fun() -> arizona_assets(State) end},
            {"the session cookie is SameSite=Lax", fun() -> session_cookie_lax(State) end},
            {"logout clears the session cookie", fun() -> logout_cookie(State) end},
            {"logout ends the open pages of the session", fun() -> logout_ends_pages(State) end},
            {"an expired session ends its open pages", fun() -> expiry_ends_pages(State) end},
            {"a page of a signed-in user is not stored", fun() -> page_no_store(State) end},
            {"HEAD has the headers of GET and no body", fun() -> head_request(State) end},
            {"a login form over the limit is refused", fun() -> form_limit(State) end},
            {"an API body over the limit gets a 413", fun() -> json_limit(State) end},
            {"a request without a route is logged", fun() -> unknown_logged(State) end}
        ]}
    end}.

anonymous_http(#{port := Port}) ->
    {Status, Headers, Body} = http_get(Port, <<"/admin/settings">>, undefined),
    ?assertEqual(302, Status),
    ?assertMatch(<<"/login?next=", _/binary>>, maps:get(<<"location">>, Headers)),
    ?assertEqual(nomatch, binary:match(Body, ?ADMIN_MARKER)).

anonymous_empty_segment(#{port := Port}) ->
    {Status, _Headers, Body} = http_get(Port, <<"//admin/settings">>, undefined),
    ?assertNotEqual(200, Status),
    ?assertEqual(nomatch, binary:match(Body, ?ADMIN_MARKER)).

anonymous_encoded_segment(#{port := Port}) ->
    {Status, _Headers, Body} = http_get(Port, <<"/%61dmin/settings">>, undefined),
    ?assertNotEqual(200, Status),
    ?assertEqual(nomatch, binary:match(Body, ?ADMIN_MARKER)).

one_url(#{port := Port}) ->
    lists:foreach(
        fun(Path) ->
            {Status, Headers, _} = http_get(Port, <<Path/binary, "?tab=1">>, undefined),
            ?assertEqual({Path, 308}, {Path, Status}),
            ?assertEqual(<<"/admin/settings?tab=1">>, maps:get(<<"location">>, Headers))
        end,
        [<<"//admin/settings">>, <<"/admin//settings">>, <<"/admin/settings/">>]
    ).

refused_upgrade(#{port := Port, reader := Reader}) ->
    Params = [{<<"_az_path">>, <<"/admin/settings">>}, {<<"_az_refusal">>, <<"1">>}],
    lists:foreach(
        fun({Endpoint, Cookie}) ->
            Socket = ws_connect(Port, Cookie, Endpoint, Params),
            ?assertMatch(<<16#88, _, 4502:16, _/binary>>, drain(Socket, 500)),
            ok = gen_tcp:close(Socket)
        end,
        [{E, C} || E <- [<<"/ws">>, <<"//ws">>, <<"/ws/">>], C <- [undefined, Reader]]
    ).

anonymous_navigate(#{port := Port}) ->
    Frames = navigate(Port, undefined, <<"/status/missing">>, <<"/admin/settings">>),
    ?assertEqual(nomatch, binary:match(Frames, ?ADMIN_MARKER)),
    ?assertNotEqual(nomatch, binary:match(Frames, <<"/login?next=">>)).

anonymous_wallboard(#{port := Port}) ->
    Frames = navigate(Port, undefined, <<"/status/missing">>, <<"/">>),
    ?assertNotEqual(nomatch, binary:match(Frames, <<"/login?next=">>)).

reader_navigate(#{port := Port, reader := Cookie}) ->
    Frames = navigate(Port, Cookie, <<"/">>, <<"/admin/settings">>),
    ?assertEqual(nomatch, binary:match(Frames, ?ADMIN_MARKER)).

admin_navigate(#{port := Port, admin := Cookie}) ->
    Frames = navigate(Port, Cookie, <<"/">>, <<"/admin/settings">>),
    ?assertNotEqual(nomatch, binary:match(Frames, ?ADMIN_MARKER)).

oidc_login_choice(#{port := Port}) ->
    with_oidc(fun() ->
        {302, Headers, _} = http_get(Port, <<"/admin/settings">>, undefined),
        Location = maps:get(<<"location">>, Headers),
        ?assertMatch(<<"/login?next=", _/binary>>, Location),
        {Status, _, Body} = http_get(Port, Location, undefined),
        ?assertEqual(200, Status),
        ?assertNotEqual(nomatch, binary:match(Body, <<"name=\"password\"">>)),
        ?assertNotEqual(
            nomatch, binary:match(Body, <<"/auth/oidc/login?next=%2Fadmin%2Fsettings">>)
        )
    end).

oidc_button_name(#{port := Port}) ->
    with_oidc(fun() ->
        {200, _, Default} = http_get(Port, <<"/login">>, undefined),
        ?assertNotEqual(nomatch, binary:match(Default, <<">Continue with single sign-on</a>">>)),
        {ok, _} = leveilleur_service:update_setting(oidc, #{name => <<"  Acme <ID>  ">>}),
        {200, _, Named} = http_get(Port, <<"/login">>, undefined),
        ?assertNotEqual(nomatch, binary:match(Named, <<">Continue with Acme &lt;ID&gt;</a>">>))
    end).

static_current_version(#{port := Port}) ->
    with_version("abc123", fun() ->
        {200, _, Login} = http_get(Port, <<"/login">>, undefined),
        ?assertNotEqual(nomatch, binary:match(Login, <<"href=\"/static/abc123/app.css\"">>)),
        {Status, Headers, _} = http_get(Port, <<"/static/abc123/app.css">>, undefined),
        ?assertEqual(200, Status),
        ?assertEqual(
            <<"public, max-age=31536000, immutable">>, maps:get(<<"cache-control">>, Headers)
        )
    end).

static_other_version(#{port := Port}) ->
    with_version("abc123", fun() ->
        {200, Headers, _} = http_get(Port, <<"/static/old456/app.css">>, undefined),
        ?assertEqual(<<"no-cache">>, maps:get(<<"cache-control">>, Headers))
    end),
    with_version(false, fun() ->
        ?assertEqual(<<"/static/dev/app.css">>, leveilleur_util:static_path(<<"app.css">>)),
        {200, Headers, _} = http_get(Port, <<"/static/dev/app.css">>, undefined),
        ?assertEqual(<<"no-cache">>, maps:get(<<"cache-control">>, Headers))
    end),
    with_version("a/../b", fun() ->
        ?assertEqual(<<"/static/dev/app.css">>, leveilleur_util:static_path(<<"app.css">>))
    end).

static_missing(#{port := Port}) ->
    with_version("abc123", fun() ->
        {Status, Headers, _} = http_get(Port, <<"/static/abc123/missing.css">>, undefined),
        ?assertEqual(404, Status),
        ?assertNotEqual(
            <<"public, max-age=31536000, immutable">>, maps:get(<<"cache-control">>, Headers, none)
        )
    end).

session_cookie_lax(#{port := Port}) ->
    Body = uri_string:compose_query([
        {<<"method">>, <<"local">>},
        {<<"username">>, <<"admin">>},
        {<<"password">>, <<"correct horse battery">>},
        {<<"next">>, <<"/">>}
    ]),
    {303, Headers, _} = http_post(Port, <<"/login">>, Body),
    Cookie = maps:get(<<"set-cookie">>, Headers),
    ?assertMatch(<<"lv_session=", _/binary>>, Cookie),
    ?assertNotEqual(nomatch, binary:match(Cookie, <<"SameSite=Lax">>)).

logout_cookie(#{port := Port}) ->
    {ok, Token, Csrf, _ExpiresAt} = leveilleur_sessions:create_session(#{
        <<"sub">> => <<"local:admin">>
    }),
    Body = uri_string:compose_query([{<<"csrf">>, Csrf}]),
    {303, Headers, _} = http_post(Port, <<"/logout">>, Body, Token),
    Cookie = maps:get(<<"set-cookie">>, Headers),
    ?assertMatch(<<"lv_session=;", _/binary>>, Cookie),
    ?assertNotEqual(nomatch, binary:match(Cookie, <<"Max-Age=0">>)),
    ?assertEqual({error, unauthorized}, leveilleur_store:session(Token)).

logout_ends_pages(#{port := Port, admin := Other}) ->
    {ok, Token, Csrf, _ExpiresAt} = leveilleur_sessions:create_session(#{
        <<"sub">> => <<"local:admin">>
    }),
    Sockets = [{Path, ws_connect(Port, Token, Path)} || Path <- live_paths()],
    Kept = ws_connect(Port, Other, <<"/admin/settings">>),
    [?assertEqual(none, close_code(drain(S, 200))) || S <- [Kept | [S || {_, S} <- Sockets]]],
    Reload = arizona_effect:encode_json(arizona_js:reload()),
    Body = uri_string:compose_query([{<<"csrf">>, Csrf}]),
    {303, _, _} = http_post(Port, <<"/logout">>, Body, Token),
    lists:foreach(
        fun({Path, Socket}) ->
            Frames = drain(Socket, 1000),
            ?assertNotEqual({Path, nomatch}, {Path, binary:match(Frames, Reload)}),
            ?assertEqual({Path, 1000}, {Path, close_code(Frames)}),
            ok = gen_tcp:close(Socket)
        end,
        Sockets
    ),
    ?assertEqual(none, close_code(drain(Kept, 300))),
    ok = gen_tcp:close(Kept).

expiry_ends_pages(#{port := Port}) ->
    Token = session(<<"local:admin">>),
    {ok, Session} = leveilleur_store:session(Token),
    ok = mnesia:dirty_write(Session#session{
        expires_at = erlang:system_time(millisecond) + 1500
    }),
    Sockets = [{Path, ws_connect(Port, Token, Path)} || Path <- live_paths()],
    [?assertEqual({Path, none}, {Path, close_code(drain(S, 100))}) || {Path, S} <- Sockets],
    lists:foreach(
        fun({Path, Socket}) ->
            ?assertEqual({Path, 1000}, {Path, close_code(drain(Socket, 2000))}),
            ok = gen_tcp:close(Socket)
        end,
        Sockets
    ).

page_no_store(#{port := Port, admin := Admin}) ->
    lists:foreach(
        fun(Path) ->
            {200, Headers, _} = http_get(Port, Path, Admin),
            ?assertEqual(
                {Path, <<"no-store">>}, {Path, maps:get(<<"cache-control">>, Headers, none)}
            )
        end,
        live_paths()
    ),
    {_, Anonymous, _} = http_get(Port, <<"/status/missing">>, undefined),
    ?assertEqual(none, maps:get(<<"cache-control">>, Anonymous, none)).

live_paths() ->
    [
        <<"/">>,
        <<"/status/missing">>,
        <<"/admin/settings">>,
        <<"/admin/monitors/new">>,
        <<"/monitors/missing">>
    ].

close_code(Frames) ->
    case byte_size(Frames) - 4 of
        Skip when Skip >= 0 ->
            case Frames of
                <<_:Skip/binary, 16#88, 2, Code:16>> -> Code;
                _ -> none
            end;
        _ ->
            none
    end.

head_request(#{port := Port}) ->
    lists:foreach(
        fun(Path) ->
            {200, Get, Body} = http_get(Port, Path, undefined),
            {200, Head, <<>>} = http_request(Port, [
                <<"HEAD ">>,
                Path,
                <<" HTTP/1.1\r\nHost: ">>,
                host(Port),
                <<"\r\nConnection: close\r\n\r\n">>
            ]),
            Length = integer_to_binary(byte_size(Body)),
            ?assertEqual({Path, Length}, {Path, maps:get(<<"content-length">>, Get)}),
            ?assertEqual({Path, Length}, {Path, maps:get(<<"content-length">>, Head)})
        end,
        [<<"/healthz">>, <<"/static/abc123/app.css">>]
    ).

form_limit(#{port := Port}) ->
    Fits = binary:copy(<<"a">>, 16384),
    {401, _, _} = http_post(Port, <<"/login">>, Fits),
    {400, _, _} = http_post(Port, <<"/login">>, <<Fits/binary, "a">>).

json_limit(#{port := Port}) ->
    {ok, _Key, Token} = leveilleur_service:create_api_key(<<"limit">>, [<<"write">>]),
    Fits = binary:copy(<<" ">>, 1048576),
    Post = fun(Body) ->
        {Status, _, _} = http_request(Port, [
            <<"POST /api/v1/projects HTTP/1.1\r\nHost: ">>,
            host(Port),
            <<"\r\nConnection: close\r\nX-Api-Key: ">>,
            Token,
            <<"\r\nContent-Length: ">>,
            integer_to_binary(byte_size(Body)),
            <<"\r\n\r\n">>,
            Body
        ]),
        Status
    end,
    ?assertEqual(400, Post(Fits)),
    ?assertEqual(413, Post(<<Fits/binary, " ">>)).

unknown_logged(#{port := Port}) ->
    ok = logger:add_handler(?MODULE, ?MODULE, #{config => self()}),
    try
        {404, _, _} = http_get(Port, <<"/nowhere">>, undefined),
        ?assertEqual(404, logged(<<"/nowhere">>)),
        {405, Headers, _} = http_post(Port, <<"/admin/settings">>, <<>>),
        ?assertEqual(<<"GET, HEAD">>, maps:get(<<"allow">>, Headers)),
        ?assertEqual(405, logged(<<"/admin/settings">>))
    after
        ok = logger:remove_handler(?MODULE)
    end.

log(#{msg := {"http_request" ++ _, [_Id, _Method, Path, Status | _]}}, #{config := Pid}) ->
    Pid ! {logged, Path, Status},
    ok;
log(_Event, _Config) ->
    ok.

logged(Path) ->
    receive
        {logged, Path, Status} -> Status
    after 5000 -> error({not_logged, Path})
    end.

arizona_assets(#{port := Port}) ->
    {200, Headers, _} = http_get(Port, <<"/assets/arizona.min.js">>, undefined),
    ?assertEqual(<<"no-cache">>, maps:get(<<"cache-control">>, Headers)).

with_version(Version, Fun) ->
    Previous = os:getenv("VERSION"),
    case Version of
        false -> os:unsetenv("VERSION");
        _ -> os:putenv("VERSION", Version)
    end,
    try
        Fun()
    after
        restore_env("VERSION", Previous)
    end.

oidc_only_login(#{port := Port}) ->
    Users = [U || K <- mnesia:dirty_all_keys(local_user), U <- mnesia:dirty_read(local_user, K)],
    {atomic, ok} = mnesia:clear_table(local_user),
    try
        with_oidc(fun() ->
            {Status, Headers, _} = http_get(Port, <<"/login?next=%2Fadmin%2Fsettings">>, undefined),
            ?assertEqual(302, Status),
            ?assertEqual(
                <<"/auth/oidc/login?next=%2Fadmin%2Fsettings">>, maps:get(<<"location">>, Headers)
            )
        end)
    after
        [ok = mnesia:dirty_write(U) || #local_user{} = U <- Users]
    end.

with_oidc(Fun) ->
    ok = leveilleur_store:put_setting(oidc, #{
        issuer => <<"https://idp.invalid">>, client_id => <<"leveilleur">>
    }),
    try
        Fun()
    after
        ok = leveilleur_store:put_setting(oidc, #{})
    end.

navigate(Port, Cookie, From, To) ->
    Socket = ws_connect(Port, Cookie, From),
    _ = drain(Socket, 500),
    Frame = iolist_to_binary(json:encode([<<"navigate">>, #{<<"path">> => To, <<"qs">> => <<>>}])),
    ok = gen_tcp:send(Socket, ws_frame(Frame)),
    Frames = drain(Socket, 1500),
    ok = gen_tcp:close(Socket),
    Frames.

http_get(Port, Path, Cookie) ->
    http_request(Port, [
        <<"GET ">>,
        Path,
        <<" HTTP/1.1\r\nHost: ">>,
        host(Port),
        <<"\r\nConnection: close\r\n">>,
        cookie_header(Cookie),
        <<"\r\n">>
    ]).

http_post(Port, Path, Body) ->
    http_post(Port, Path, Body, undefined).

http_post(Port, Path, Body, Cookie) ->
    http_request(Port, [
        <<"POST ">>,
        Path,
        <<" HTTP/1.1\r\nHost: ">>,
        host(Port),
        <<"\r\nConnection: close\r\nContent-Type: application/x-www-form-urlencoded\r\n">>,
        cookie_header(Cookie),
        <<"Content-Length: ">>,
        integer_to_binary(byte_size(Body)),
        <<"\r\n\r\n">>,
        Body
    ]).

http_request(Port, Request) ->
    {ok, Socket} = gen_tcp:connect({127, 0, 0, 1}, Port, [binary, {active, false}]),
    ok = gen_tcp:send(Socket, Request),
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

ws_connect(Port, Cookie, AzPath) ->
    ws_connect(Port, Cookie, <<"/ws">>, [{<<"_az_path">>, AzPath}]).

ws_connect(Port, Cookie, Endpoint, Params) ->
    {ok, Socket} = gen_tcp:connect({127, 0, 0, 1}, Port, [binary, {active, false}]),
    Key = base64:encode(crypto:strong_rand_bytes(16)),
    Qs = uri_string:compose_query(Params),
    ok = gen_tcp:send(Socket, [
        <<"GET ">>,
        Endpoint,
        <<"?">>,
        Qs,
        <<" HTTP/1.1\r\nHost: ">>,
        host(Port),
        <<"\r\nOrigin: http://">>,
        host(Port),
        <<"\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\n">>,
        <<"Sec-WebSocket-Key: ">>,
        Key,
        <<"\r\n">>,
        cookie_header(Cookie),
        <<"\r\n">>
    ]),
    {ok, Head, Rest} = recv_head(Socket, <<>>),
    ?assertMatch(<<"HTTP/1.1 101", _/binary>>, Head),
    ok = gen_tcp:unrecv(Socket, Rest),
    Socket.

recv_head(Socket, Acc) ->
    case binary:match(Acc, <<"\r\n\r\n">>) of
        {Pos, 4} ->
            <<Head:Pos/binary, _:4/binary, Rest/binary>> = Acc,
            {ok, Head, Rest};
        nomatch ->
            {ok, Data} = gen_tcp:recv(Socket, 0, 5000),
            recv_head(Socket, <<Acc/binary, Data/binary>>)
    end.

drain(Socket, Timeout) ->
    drain(Socket, Timeout, <<>>).

drain(Socket, Timeout, Acc) ->
    case gen_tcp:recv(Socket, 0, Timeout) of
        {ok, Data} -> drain(Socket, Timeout, <<Acc/binary, Data/binary>>);
        {error, _} -> Acc
    end.

ws_frame(Payload) ->
    Mask = crypto:strong_rand_bytes(4),
    Size = byte_size(Payload),
    Length =
        case Size of
            _ when Size < 126 -> <<1:1, Size:7>>;
            _ when Size < 65536 -> <<1:1, 126:7, Size:16>>;
            _ -> <<1:1, 127:7, Size:64>>
        end,
    <<1:1, 0:3, 1:4, Length/binary, Mask/binary, (mask(Payload, Mask))/binary>>.

mask(Payload, <<M1, M2, M3, M4>>) ->
    Keys = {M1, M2, M3, M4},
    {Masked, _} = lists:mapfoldl(
        fun(Byte, I) -> {Byte bxor element((I rem 4) + 1, Keys), I + 1} end,
        0,
        binary_to_list(Payload)
    ),
    list_to_binary(Masked).

host(Port) -> <<"127.0.0.1:", (integer_to_binary(Port))/binary>>.

cookie_header(undefined) -> <<>>;
cookie_header(Token) -> [<<"Cookie: lv_session=">>, Token, <<"\r\n">>].

session(Sub) ->
    {ok, Token, _Csrf, _ExpiresAt} = leveilleur_sessions:create_session(#{<<"sub">> => Sub}),
    Token.

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-live-access-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDataDir = os:getenv("DATA_DIR"),
    PreviousMnesiaDir = application:get_env(mnesia, dir),
    PreviousPort = os:getenv("PORT"),
    PreviousVersion = os:getenv("VERSION"),
    Port = free_port(),
    true = os:putenv("VERSION", "abc123"),
    true = os:putenv("DATA_DIR", Dir),
    true = os:putenv("PORT", integer_to_list(Port)),
    ok = filelib:ensure_path(Dir),
    {ok, _} = application:ensure_all_started(leveilleur),
    {ok, _} = leveilleur_local_auth:create(<<"admin">>, <<"correct horse battery">>),
    {ok, _} = leveilleur_local_auth:create(<<"reader">>, <<"correct horse battery">>),
    #{
        port => Port,
        data_dir => Dir,
        admin => session(<<"local:admin">>),
        reader => session(<<"local:reader">>),
        previous_data_dir => PreviousDataDir,
        previous_mnesia_dir => PreviousMnesiaDir,
        previous_port => PreviousPort,
        previous_version => PreviousVersion
    }.

cleanup(State) ->
    _ = application:stop(leveilleur),
    _ = leveilleur_http:stop(),
    case whereis(leveilleur_backup_sup) of
        undefined -> ok;
        _ -> supervisor:stop(leveilleur_backup_sup)
    end,
    _ = application:stop(mnesia),
    restore_env("DATA_DIR", maps:get(previous_data_dir, State)),
    restore_env("PORT", maps:get(previous_port, State)),
    restore_env("VERSION", maps:get(previous_version, State)),
    case maps:get(previous_mnesia_dir, State) of
        undefined -> application:unset_env(mnesia, dir);
        {ok, MnesiaDir} -> application:set_env(mnesia, dir, MnesiaDir)
    end,
    _ = file:del_dir_r(maps:get(data_dir, State)),
    ok.

restore_env(Name, false) -> os:unsetenv(Name);
restore_env(Name, Value) -> os:putenv(Name, Value).

free_port() ->
    {ok, Socket} = gen_tcp:listen(0, [{ip, {127, 0, 0, 1}}]),
    {ok, Port} = inet:port(Socket),
    ok = gen_tcp:close(Socket),
    Port.
