-module(leveilleur_auth_handler).

-include("leveilleur.hrl").

-export([init/2]).

-ifdef(TEST).
-export([safe_next/1]).
-endif.

init(Req0, State) ->
    Path = cowboy_req:path(Req0),
    Method = cowboy_req:method(Req0),
    Req = handle(Path, Method, Req0),
    {ok, Req, State}.

handle(<<"/welcome">>, <<"GET">>, Req) ->
    case leveilleur_store:user_count() of
        0 -> leveilleur_http_util:html(200, welcome_page(undefined), Req);
        _ -> leveilleur_http_util:redirect(302, <<"/">>, Req)
    end;
handle(<<"/setup">>, <<"POST">>, Req0) ->
    case leveilleur_store:user_count() of
        0 ->
            case read_form(Req0, 32768) of
                {ok, Body, Req1} ->
                    Input = maps:from_list(Body),
                    Token = maps:get(<<"token">>, Input, <<>>),
                    case leveilleur_service:bootstrap_oidc(Token, Input) of
                        {ok, _Config} -> leveilleur_http_util:redirect(303, <<"/auth/oidc/login">>, Req1);
                        {error, Reason} -> leveilleur_http_util:html(422, welcome_page(setup_error(Reason)), Req1)
                    end;
                {error, Req1} -> leveilleur_http_util:html(400, welcome_page(<<"Invalid setup request">>), Req1)
            end;
        _ -> leveilleur_http_util:text(403, <<"text/plain; charset=utf-8">>, <<"Setup is complete">>, Req0)
    end;
handle(<<"/setup/local">>, <<"POST">>, Req0) ->
    case leveilleur_store:user_count() of
        0 ->
            case read_form(Req0, 16384) of
                {ok, Body, Req1} -> register_local(maps:from_list(Body), Req1);
                {error, Req1} -> leveilleur_http_util:html(400, welcome_page(<<"Invalid registration request">>), Req1)
            end;
        _ -> leveilleur_http_util:text(403, <<"text/plain; charset=utf-8">>, <<"Setup is complete">>, Req0)
    end;
handle(<<"/login">>, <<"GET">>, Req) ->
    case leveilleur_auth:session_from_req(Req) of
        {ok, _} -> leveilleur_http_util:redirect(302, <<"/">>, Req);
        {error, unauthorized} -> login_form(Req)
    end;
handle(<<"/login">>, <<"POST">>, Req0) ->
    case read_form(Req0, 16384) of
        {ok, Body, Req1} ->
            case proplists:get_value(<<"method">>, Body, <<"bootstrap">>) of
                <<"local">> -> local_login(Body, Req0, Req1);
                _ -> bootstrap_login(Body, Req1)
            end;
        {error, Req1} -> leveilleur_http_util:html(400, login_page(<<"Invalid request">>, <<"/">>), Req1)
    end;
handle(<<"/auth/oidc/login">>, <<"GET">>, Req) ->
    Next = next(Req),
    case leveilleur_oidc:authorization_url(Next, leveilleur_http_util:redirect_uri(Req)) of
        {ok, Url} -> leveilleur_http_util:redirect(302, Url, Req);
        {error, oidc_not_configured} -> leveilleur_http_util:redirect(302, <<"/login">>, Req);
        {error, _Reason} -> leveilleur_http_util:html(502, login_page(<<"OIDC provider is unavailable">>, Next), Req)
    end;
handle(<<"/auth/oidc/callback">>, <<"GET">>, Req) ->
    Params = cowboy_req:parse_qs(Req),
    Code = proplists:get_value(<<"code">>, Params, <<>>),
    State = proplists:get_value(<<"state">>, Params, <<>>),
    case leveilleur_oidc:callback(Code, State, leveilleur_http_util:redirect_uri(Req)) of
        {ok, #{claims := Claims, next := Next}} -> create_session(Claims, Next, Req);
        {error, _Reason} -> leveilleur_http_util:html(401, login_page(<<"OIDC authentication failed or expired">>, <<"/">>), Req)
    end;
handle(<<"/logout">>, <<"POST">>, Req0) ->
    case read_form(Req0, 16384) of
        {ok, Body, Req1} ->
            case leveilleur_auth:session_from_req(Req1) of
                {ok, Session} ->
                    HeaderToken = cowboy_req:header(<<"x-csrf-token">>, Req1, <<>>),
                    Csrf = case HeaderToken of
                        <<>> -> proplists:get_value(<<"csrf">>, Body, <<>>);
                        _ -> HeaderToken
                    end,
                    case leveilleur_util:constant_time_equal(Csrf, Session#session.csrf) of
                        true ->
                            case leveilleur_auth:cookie_token(Req1) of
                                undefined -> ok;
                                Token ->
                                    _ = leveilleur_store:delete_session(Token),
                                    arizona_pubsub:broadcast(leveilleur_auth, {session_revoked, Session#session.id}),
                                    ok
                            end,
                            Req2 = leveilleur_http_util:clear_session_cookie(Req1),
                            leveilleur_http_util:redirect(303, <<"/">>, Req2);
                        false -> leveilleur_http_util:json(403, error_body(forbidden), Req1)
                    end;
                {error, unauthorized} -> leveilleur_http_util:json(401, error_body(unauthorized), Req1)
            end;
        {error, Req1} -> leveilleur_http_util:json(400, error_body(invalid_json), Req1)
    end;
handle(_Path, _Method, Req) ->
    leveilleur_http_util:json(404, error_body(not_found), Req).

register_local(Input, Req) ->
    Username = maps:get(<<"username">>, Input, <<>>),
    Password = maps:get(<<"password">>, Input, <<>>),
    Confirmation = maps:get(<<"password_confirmation">>, Input, <<>>),
    Token = maps:get(<<"token">>, Input, <<>>),
    case Password =:= Confirmation of
        false -> leveilleur_http_util:html(422, welcome_page(<<"password_confirmation: passwords do not match">>), Req);
        true ->
            case leveilleur_local_auth:register_first(Username, Password, Token) of
                {ok, User} ->
                    Claims = #{<<"sub">> => User#user.sub, <<"name">> => User#user.name, <<"role">> => User#user.role},
                    write_session(Claims, <<"/">>, Req);
                {error, Reason} -> leveilleur_http_util:html(setup_status(Reason), welcome_page(setup_error(Reason)), Req)
            end
    end.

login_form(Req) ->
    Params = cowboy_req:parse_qs(Req),
    Next = safe_next(proplists:get_value(<<"next">>, Params, <<"/">>)),
    BootstrapRequested = proplists:get_value(<<"method">>, Params, undefined) =:= <<"bootstrap">>,
    LocalConfigured = leveilleur_store:local_auth_configured(),
    OidcConfigured = leveilleur_oidc:configured(),
    case {BootstrapRequested, LocalConfigured, OidcConfigured} of
        {true, _, _} -> leveilleur_http_util:html(200, bootstrap_page(undefined, Next), Req);
        {_, false, false} -> leveilleur_http_util:redirect(302, <<"/welcome">>, Req);
        {_, false, true} -> leveilleur_http_util:redirect(302, oidc_login(Next), Req);
        _ -> leveilleur_http_util:html(200, login_page(undefined, Next), Req)
    end.

local_login(Body, Req0, Req1) ->
    Username = proplists:get_value(<<"username">>, Body, <<>>),
    Password = proplists:get_value(<<"password">>, Body, <<>>),
    Next = safe_next(proplists:get_value(<<"next">>, Body, <<"/">>)),
    {Peer, _Port} = cowboy_req:peer(Req0),
    case leveilleur_local_auth:authenticate(Username, Password, Peer) of
        {ok, Claims} -> create_session(Claims, Next, Req1);
        {error, unauthorized} -> leveilleur_http_util:html(401, login_page(<<"Invalid username or password">>, Next), Req1);
        {error, {locked, Seconds}} ->
            Message = iolist_to_binary(io_lib:format("Too many failed attempts. Try again in ~b seconds.", [Seconds])),
            leveilleur_http_util:html(429, login_page(Message, Next), Req1)
    end.

bootstrap_login(Body, Req) ->
    Token = proplists:get_value(<<"token">>, Body, <<>>),
    Next = safe_next(proplists:get_value(<<"next">>, Body, <<"/">>)),
    case leveilleur_store:consume_bootstrap(Token) of
        {ok, true} -> create_session(#{<<"sub">> => <<"bootstrap-admin">>, <<"name">> => <<"Bootstrap admin">>, <<"role">> => admin}, Next, Req);
        {error, _} -> leveilleur_http_util:html(401, bootstrap_page(<<"Invalid or already used token">>, Next), Req)
    end.

create_session(#{<<"sub">> := <<"bootstrap-admin">>} = Claims, Next, Req) ->
    write_session(Claims, Next, Req);
create_session(Claims, Next, Req) ->
    case leveilleur_store:ensure_user(Claims) of
        {ok, User} -> write_session(Claims#{<<"role">> => User#user.role}, Next, Req);
        {error, _Reason} -> leveilleur_http_util:html(401, login_page(<<"OIDC subject is missing">>, <<"/">>), Req)
    end.

write_session(Claims, Next, Req) ->
    {ok, Token, _Csrf, ExpiresAt} = leveilleur_store:create_session(Claims),
    Req1 = leveilleur_http_util:set_session_cookie(Token, ExpiresAt, Req),
    Headers = (leveilleur_http_util:security_headers())#{
        <<"location">> => safe_next(Next),
        <<"content-length">> => <<"0">>
    },
    cowboy_req:reply(303, Headers, Req1).

welcome_page(Error) ->
    ErrorHtml = case Error of
        undefined -> <<>>;
        Message -> <<"<p class=\"form-error\">", (escape(Message))/binary, "</p>">>
    end,
    [
        <<"<!DOCTYPE html><html lang=\"en\" class=\"dark\"><head><meta charset=\"utf-8\">">>,
        <<"<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">">>,
        <<"<title>Welcome - Le Veilleur</title><link rel=\"stylesheet\" href=\"">>, stylesheet(), <<"\">">>,
        <<"</head><body class=\"login-body\"><main class=\"welcome-shell\">">>,
        <<"<div class=\"brand\"><span class=\"brand-dot up\"></span><span>Le Veilleur</span></div>">>,
        <<"<div class=\"welcome-heading\"><p class=\"eyebrow\">FIRST-RUN SETUP</p><h1>Start watching your infrastructure.</h1>">>,
        <<"<p class=\"muted\">Register the first administrator with a username and password. OIDC can be configured later in Admin > Settings.</p></div>">>,
        ErrorHtml,
        <<"<div class=\"welcome-grid single\"><section class=\"panel login-card\"><h2>Register with username and password</h2>">>,
        <<"<p class=\"muted\">No external identity provider needed. The first local account becomes admin.</p>">>,
        <<"<form method=\"post\" action=\"/setup/local\" class=\"stack\">">>,
        <<"<label for=\"local-username\">Username</label><input id=\"local-username\" name=\"username\" autocomplete=\"username\" minlength=\"3\" maxlength=\"64\" required>">>,
        <<"<label for=\"local-password\">Password <span class=\"muted\">(12 to 128 bytes)</span></label><input id=\"local-password\" name=\"password\" type=\"password\" autocomplete=\"new-password\" minlength=\"12\" maxlength=\"128\" required>">>,
        <<"<label for=\"local-password-confirmation\">Confirm password</label><input id=\"local-password-confirmation\" name=\"password_confirmation\" type=\"password\" autocomplete=\"new-password\" minlength=\"12\" maxlength=\"128\" required>">>,
        <<"<label for=\"local-token\">One-time bootstrap token</label><input id=\"local-token\" name=\"token\" type=\"password\" autocomplete=\"off\" required>">>,
        <<"<button class=\"button primary\" type=\"submit\">Register local administrator</button></form></section></div>">>,
        <<"</main></body></html>">>
    ].

setup_status(invalid_token) -> 401;
setup_status(forbidden) -> 403;
setup_status({in_use, _}) -> 409;
setup_status(_) -> 422.

setup_error(invalid_token) -> <<"The bootstrap token is invalid or already used">>;
setup_error(forbidden) -> <<"Setup is already complete">>;
setup_error({invalid, Field, Message}) -> <<Field/binary, ": ", Message/binary>>;
setup_error({in_use, Message}) -> Message;
setup_error(_) -> <<"Setup failed">>.

login_page(Error, Next) ->
    ErrorHtml = case Error of
        undefined -> <<>>;
        Message -> <<"<p class=\"form-error\">", (escape(Message))/binary, "</p>">>
    end,
    {Intro, Oidc, SubmitClass, Autofocus} = case leveilleur_oidc:configured() of
        true -> {
            <<"Sign in with your identity provider or a local account.">>,
            [
                <<"<a class=\"button primary block login-sso\" href=\"">>, escape(oidc_login(Next)), <<"\">Continue with ">>, escape(oidc_name()), <<"</a>">>,
                <<"<div class=\"login-divider\"><span>or</span></div>">>
            ],
            <<"button secondary block">>,
            <<>>
        };
        false -> {<<"Sign in with your local account.">>, <<>>, <<"button primary block">>, <<" autofocus">>}
    end,
    [
        <<"<!DOCTYPE html><html lang=\"en\" class=\"dark\"><head><meta charset=\"utf-8\">">>,
        <<"<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">">>,
        <<"<title>Sign in - Le Veilleur</title><link rel=\"stylesheet\" href=\"">>, stylesheet(), <<"\">">>,
        <<"</head><body class=\"login-body\"><main class=\"login-card\">">>,
        <<"<div class=\"brand\"><span class=\"brand-dot up\"></span><span>Le Veilleur</span></div>">>,
        <<"<h1>Sign in</h1><p class=\"muted\">">>, Intro, <<"</p>">>,
        ErrorHtml,
        Oidc,
        <<"<form method=\"post\" action=\"/login\" class=\"stack\">">>,
        <<"<input type=\"hidden\" name=\"method\" value=\"local\"><input type=\"hidden\" name=\"next\" value=\"">>, escape(Next), <<"\">">>,
        <<"<label for=\"username\">Username</label><input id=\"username\" name=\"username\" autocomplete=\"username\" required">>, Autofocus, <<">">>,
        <<"<label for=\"password\">Password</label><input id=\"password\" name=\"password\" type=\"password\" autocomplete=\"current-password\" required>">>,
        <<"<button class=\"">>, SubmitClass, <<"\" type=\"submit\">Sign in</button></form>">>,
        <<"<p class=\"login-footer\"><a class=\"link-button\" href=\"/login?method=bootstrap\">Use a recovery token</a></p>">>,
        <<"</main></body></html>">>
    ].

bootstrap_page(Error, Next) ->
    ErrorHtml = case Error of
        undefined -> <<>>;
        Message -> <<"<p class=\"form-error\">", (escape(Message))/binary, "</p>">>
    end,
    [
        <<"<!DOCTYPE html><html lang=\"en\" class=\"dark\"><head><meta charset=\"utf-8\">">>,
        <<"<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">">>,
        <<"<title>Recovery sign in - Le Veilleur</title><link rel=\"stylesheet\" href=\"">>, stylesheet(), <<"\">">>,
        <<"</head><body class=\"login-body\"><main class=\"login-card\">">>,
        <<"<div class=\"brand\"><span class=\"brand-dot up\"></span><span>Le Veilleur</span></div>">>,
        <<"<h1>Recovery sign in</h1><p class=\"muted\">Use the one-time token printed in the container log.</p>">>,
        ErrorHtml,
        <<"<form method=\"post\" action=\"/login\" class=\"stack\">">>,
        <<"<input type=\"hidden\" name=\"method\" value=\"bootstrap\"><input type=\"hidden\" name=\"next\" value=\"">>, escape(Next), <<"\">">>,
        <<"<label for=\"token\">One-time bootstrap token</label><input id=\"token\" name=\"token\" type=\"password\" autocomplete=\"off\" required autofocus>">>,
        <<"<button class=\"button primary block\" type=\"submit\">Sign in</button></form>">>,
        <<"<p class=\"login-footer\"><a class=\"link-button\" href=\"/login\">Back to sign in</a></p>">>,
        <<"</main></body></html>">>
    ].

%% Cowboy exits instead of returning an error when a form is too large or
%% malformed.
read_form(Req, Length) ->
    try
        cowboy_req:read_urlencoded_body(Req, #{length => Length, period => 10000})
    catch
        exit:{request_error, _, _} -> {error, Req}
    end.

stylesheet() -> leveilleur_util:static_path(<<"app.css">>).

oidc_name() ->
    case leveilleur_store:setting(oidc, #{}) of
        #{name := Name} when is_binary(Name), Name =/= <<>> -> Name;
        _ -> <<"single sign-on">>
    end.

oidc_login(Next) -> <<"/auth/oidc/login?next=", (uri_string:quote(safe_next(Next)))/binary>>.

next(Req) -> safe_next(proplists:get_value(<<"next">>, cowboy_req:parse_qs(Req), <<"/">>)).

%% Browsers read a backslash as a slash and drop tabs and newlines, so
%% "/\\host" and "/\t/host" would both leave this origin.
safe_next(<<"/", Rest/binary>> = Next) ->
    case Rest of
        <<"/", _/binary>> -> <<"/">>;
        _ ->
            case binary:match(Next, [<<"\\">>, <<"\t">>, <<"\r">>, <<"\n">>]) of
                nomatch -> Next;
                _ -> <<"/">>
            end
    end;
safe_next(_) -> <<"/">>.

escape(Value) ->
    Amp = binary:replace(Value, <<"&">>, <<"&amp;">>, [global]),
    Quote = binary:replace(Amp, <<"\"">>, <<"&quot;">>, [global]),
    Lt = binary:replace(Quote, <<"<">>, <<"&lt;">>, [global]),
    binary:replace(Lt, <<">">>, <<"&gt;">>, [global]).

error_body(Reason) -> #{<<"error">> => #{<<"message">> => leveilleur_dto:error(Reason)}}.
