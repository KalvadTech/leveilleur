-module(leveilleur_alert_email).
-compile({no_auto_import, [send/2]}).
-behaviour(leveilleur_alert_channel).

-export([send/2]).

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
        <<"Content-Type: multipart/alternative; boundary=\"", Boundary, "\"\r\n\r\n">>,
        <<"--", Boundary, "\r\n">>,
        <<"Content-Type: text/plain; charset=utf-8\r\n">>,
        <<"Content-Transfer-Encoding: 8bit\r\n\r\n">>,
        leveilleur_alert_template:text(Event),
        <<"\r\n--", Boundary, "\r\n">>,
        <<"Content-Type: text/html; charset=utf-8\r\n">>,
        <<"Content-Transfer-Encoding: 8bit\r\n\r\n">>,
        leveilleur_alert_template:html(Event),
        <<"\r\n--", Boundary, "--\r\n">>
    ]),
    Email = {binary_to_list(From), [binary_to_list(To) || To <- Recipients], Message},
    Options = smtp_options(Config),
    case gen_smtp_client:send(Email, Options) of
        {ok, _Receipt} -> ok;
        {error, Reason} -> {error, Reason};
        Receipt when is_binary(Receipt) -> ok
    end.

smtp_options(Config) ->
    Base = [
        {relay, binary_to_list(maps:get(relay, Config))},
        {port, maps:get(port, Config, 587)},
        {tls, maps:get(tls, Config, if_available)},
        {ssl, maps:get(ssl, Config, false)}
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
