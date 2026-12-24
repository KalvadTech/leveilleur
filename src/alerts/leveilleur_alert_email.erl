-module(leveilleur_alert_email).
-compile({no_auto_import, [send/2]}).
-behaviour(leveilleur_alert_channel).

-export([send/2]).

-ifdef(TEST).
-export([smtp_options/1]).
-endif.

send(ChannelConfig, Event) ->
    Defaults = leveilleur_store:setting(smtp_defaults, #{}),
    Config = maps:merge(Defaults, ChannelConfig),
    From = maps:get(from, Config),
    Recipients = maps:get(to, Config),
    Subject = leveilleur_alert_template:subject(Event),
    Boundary = <<"leveilleur-alert">>,
    Message = iolist_to_binary([
        <<"From: ">>, From, <<"\r\n">>,
        <<"To: ">>, iolist_to_binary(lists:join(<<", ">>, Recipients)), <<"\r\n">>,
        <<"Subject: ">>, Subject, <<"\r\n">>,
        <<"MIME-Version: 1.0\r\n">>,
        <<"Content-Type: multipart/alternative; boundary=\"", Boundary/binary, "\"\r\n\r\n">>,
        <<"--", Boundary/binary, "\r\n">>,
        <<"Content-Type: text/plain; charset=utf-8\r\n">>,
        <<"Content-Transfer-Encoding: base64\r\n\r\n">>,
        body(leveilleur_alert_template:text(Event)),
        <<"\r\n--", Boundary/binary, "\r\n">>,
        <<"Content-Type: text/html; charset=utf-8\r\n">>,
        <<"Content-Transfer-Encoding: base64\r\n\r\n">>,
        body(leveilleur_alert_template:html(Event)),
        <<"\r\n--", Boundary/binary, "--\r\n">>
    ]),
    Email = {binary_to_list(From), [binary_to_list(To) || To <- Recipients], Message},
    Options = smtp_options(Config),
    case gen_smtp_client:send_blocking(Email, Options) of
        Receipt when is_binary(Receipt) -> ok;
        {error, Type, Details} -> {error, {Type, Details}};
        {error, Reason} -> {error, Reason}
    end.

%% SMTP limits lines to 998 bytes and many servers refuse bare line feeds.
body(Content) ->
    wrap(base64:encode(iolist_to_binary(Content))).

wrap(<<Line:76/binary, Rest/binary>>) when Rest =/= <<>> -> [Line, <<"\r\n">> | wrap(Rest)];
wrap(Rest) -> [Rest].

smtp_options(Config) ->
    Relay = binary_to_list(maps:get(relay, Config)),
    Ssl = maps:get(ssl, Config, false),
    SslOptions = [
        {depth, 3},
        {server_name_indication, Relay},
        {cacerts, public_key:cacerts_get()},
        {customize_hostname_check, [{match_fun, public_key:pkix_verify_hostname_match_fun(https)}]}
    ],
    Base = [
        {relay, Relay},
        {no_mx_lookups, true},
        {port, maps:get(port, Config, 587)},
        {tls, maps:get(tls, Config, if_available)},
        {ssl, Ssl},
        {sockopts, case Ssl of true -> SslOptions; false -> [] end},
        {tls_options, SslOptions}
    ],
    case maps:get(username, Config, <<>>) of
        <<>> -> Base;
        Username -> [
            {username, binary_to_list(Username)},
            {password, binary_to_list(maps:get(password, Config, <<>>))},
            {auth, always}
            | Base
        ]
    end.
