-module(leveilleur_alert_email).
-compile({no_auto_import, [send/2]}).
-behaviour(leveilleur_alert_channel).

-export([send/2]).

send(ChannelConfig, Event) ->
    Defaults = leveilleur_store:setting(smtp_defaults, #{}),
    Config = maps:merge(Defaults, ChannelConfig),
    From = maps:get(from, Config),
    Recipients = maps:get(to, Config),
    Subject = subject(Event),
    Body = body(Event),
    Message = iolist_to_binary([
        <<"From: ">>, From, <<"\r\n">>,
        <<"To: ">>, iolist_to_binary(lists:join(<<", ">>, Recipients)), <<"\r\n">>,
        <<"Subject: ">>, Subject, <<"\r\n">>,
        <<"Content-Type: text/plain; charset=utf-8\r\n">>,
        <<"MIME-Version: 1.0\r\n\r\n">>,
        Body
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

subject(#{kind := alert, monitor_name := Name, status := Status}) ->
    <<"[Le Veilleur] ", Name/binary, " is ", (leveilleur_util:binary(Status))/binary>>;
subject(#{kind := recovery, monitor_name := Name}) ->
    <<"[Le Veilleur] ", Name/binary, " recovered">>;
subject(_) ->
    <<"[Le Veilleur] Test notification">>.

body(Event) ->
    iolist_to_binary(io_lib:format(
        "Monitor: ~s~nStatus: ~s~nReason: ~s~nTime: ~s~n",
        [
            maps:get(monitor_name, Event, <<"Le Veilleur test">>),
            leveilleur_util:binary(maps:get(status, Event, up)),
            maps:get(reason, Event, <<"test notification">>),
            leveilleur_util:iso8601(maps:get(checked_at, Event, erlang:system_time(millisecond)))
        ]
    )).
