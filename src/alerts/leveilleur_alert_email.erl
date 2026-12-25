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
    case smtp_options(Config) of
        {error, Reason} ->
            {error, Reason};
        Options ->
            send_email(Email, Options)
    end.

send_email(Email, Options) ->
    case proplists:get_value(tls, Options) of
        if_available ->
            Strict = [{tls, always} | proplists:delete(tls, Options)],
            case gen_smtp_client:send_blocking(Email, Strict) of
                {error, retries_exceeded, {missing_requirement, _Host, tls}} ->
                    Plain = [{tls, never} | proplists:delete(tls, Options)],
                    normalize_result(gen_smtp_client:send_blocking(Email, Plain));
                Result ->
                    normalize_result(Result)
            end;
        _ ->
            normalize_result(gen_smtp_client:send_blocking(Email, Options))
    end.

normalize_result(Receipt) when is_binary(Receipt) -> ok;
normalize_result({error, Type, Details}) -> {error, {Type, Details}};
normalize_result({error, Reason}) -> {error, Reason}.

%% SMTP limits lines to 998 bytes and many servers refuse bare line feeds.
body(Content) ->
    wrap(base64:encode(iolist_to_binary(Content))).

wrap(<<Line:76/binary, Rest/binary>>) when Rest =/= <<>> -> [Line, <<"\r\n">> | wrap(Rest)];
wrap(Rest) -> [Rest].

smtp_options(Config) ->
    Relay = binary_to_list(maps:get(relay, Config)),
    Ssl = maps:get(ssl, Config, false),
    Tls = case Ssl of
        true -> never;
        false -> maps:get(tls, Config, if_available)
    end,
    case tls_config(Config, Relay, Ssl, Tls) of
        {error, Reason} ->
            {error, Reason};
        {ok, SslOptions} ->
            Base = [
                {relay, Relay},
                {no_mx_lookups, true},
                {port, maps:get(port, Config, 587)},
                {tls, Tls},
                {ssl, Ssl}
                | ssl_options(Ssl, SslOptions)
            ],
            case maps:get(username, Config, <<>>) of
                <<>> ->
                    Base;
                Username ->
                    [
                        {username, binary_to_list(Username)},
                        {password, binary_to_list(maps:get(password, Config, <<>>))},
                        {auth, always}
                        | Base
                    ]
            end
    end.

ssl_options(true, SslOptions) -> [{sockopts, SslOptions}];
ssl_options(false, []) -> [];
ssl_options(false, SslOptions) -> [{tls_options, SslOptions}].

tls_config(_Config, _Relay, false, never) ->
    {ok, []};
tls_config(Config, Relay, _Ssl, _Tls) ->
    tls_options(Config, Relay).

tls_options(Config, Relay) ->
    Hostname =
        case maps:get(tls_hostname, Config, <<>>) of
            <<>> -> Relay;
            Configured -> binary_to_list(Configured)
        end,
    case ca_options(Config) of
        {error, Reason} ->
            {error, Reason};
        {ok, CaOptions} ->
            {ok, [
                {depth, 3},
                {verify, verify_peer},
                {server_name_indication, Hostname},
                {customize_hostname_check, [
                    {match_fun, public_key:pkix_verify_hostname_match_fun(https)}
                ]}
                | CaOptions
            ]}
    end.

ca_options(Config) ->
    case maps:get(tls_ca_file, Config, <<>>) of
        <<>> ->
            system_cacerts();
        Path ->
            File = binary_to_list(Path),
            case filelib:is_regular(File) of
                true -> {ok, [{cacertfile, File}]};
                false -> {error, {ca_file_not_found, Path}}
            end
    end.

system_cacerts() ->
    try public_key:cacerts_get() of
        [] -> {error, no_ca_certificates};
        Cacerts -> {ok, [{cacerts, Cacerts}]}
    catch
        Class:Reason -> {error, {cacerts_unavailable, {Class, Reason}}}
    end.
