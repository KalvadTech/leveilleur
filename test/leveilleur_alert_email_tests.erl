-module(leveilleur_alert_email_tests).

-include_lib("eunit/include/eunit.hrl").
-include_lib("public_key/include/public_key.hrl").

-include("leveilleur.hrl").

alert_email_test_() ->
    {foreach, fun setup/0, fun cleanup/1, [
        fun(State) -> {"sends a multipart message", fun() -> delivered(State) end} end,
        fun(State) -> {"reports a refused recipient", fun() -> refused(State) end} end,
        fun(State) ->
            {"sends over STARTTLS with a custom CA and hostname", fun() ->
                starttls(State, always)
            end}
        end,
        fun(State) ->
            {"sends over opportunistic STARTTLS when advertised", fun() ->
                starttls(State, if_available)
            end}
        end,
        fun(State) ->
            {"rejects an untrusted TLS relay certificate", fun() -> untrusted(State) end}
        end,
        fun(State) -> {"sends over implicit TLS", fun() -> implicit_tls(State) end} end,
        fun(State) ->
            {"falls back to plaintext only when STARTTLS is not advertised", fun() ->
                opportunistic_plain(State)
            end}
        end
    ]}.

smtp_options_test_() ->
    [
        {"TLS options verify the peer and trust a custom CA file", fun tls_options_ca_file/0},
        {"TLS options use the configured hostname", fun tls_options_hostname/0},
        {"a missing CA file returns an error", fun tls_options_missing_ca/0},
        {"plain SMTP does not load TLS options", fun plain_smtp_options/0},
        {"CA file validation rejects missing files", fun ca_file_validation/0},
        {"implicit TLS passes TLS options as socket options", fun implicit_tls_options/0}
    ].

delivered(#{port := Port, server := Server}) ->
    Server ! {mode, accept, self()},
    ?assertEqual(ok, leveilleur_alert_email:send(config(Port), event())),
    receive
        {smtp_data, Data} ->
            ?assertNotEqual(nomatch, binary:match(Data, <<"boundary=\"leveilleur-alert\"">>)),
            ?assertNotEqual(nomatch, binary:match(Data, <<"Content-Type: text/plain">>)),
            ?assertNotEqual(nomatch, binary:match(Data, <<"Content-Type: text/html">>)),
            ?assertNotEqual(nomatch, binary:match(Data, <<"--leveilleur-alert--">>)),
            Lines = binary:split(Data, <<"\r\n">>, [global]),
            ?assertEqual([], [L || L <- Lines, byte_size(L) > 998]),
            ?assertEqual([], [L || L <- Lines, binary:match(L, <<"\n">>) =/= nomatch]),
            [_, Text, Html, _] = binary:split(Data, <<"--leveilleur-alert">>, [global]),
            ?assertNotEqual(nomatch, binary:match(decode(Text), <<"test notification">>)),
            ?assertNotEqual(nomatch, binary:match(decode(Html), <<"<html">>))
    after 5000 -> error(no_message)
    end.

decode(Part) ->
    [_Headers, Body] = binary:split(Part, <<"\r\n\r\n">>),
    base64:decode(binary:replace(Body, <<"\r\n">>, <<>>, [global])).

refused(#{port := Port, server := Server}) ->
    Server ! {mode, refuse, self()},
    ?assertMatch({error, _}, leveilleur_alert_email:send(config(Port), event())).

starttls(#{dir := Dir}, Tls) ->
    #{server_config := ServerConfig, client_config := ClientConfig} = cert_chain(),
    Cert = proplists:get_value(cert, ServerConfig),
    Key = proplists:get_value(key, ServerConfig),
    CaFile = write_ca_file(Dir, "starttls-ca.pem", proplists:get_value(cacerts, ClientConfig)),
    {ok, Listen} = gen_tcp:listen(0, [
        binary, {ip, {127, 0, 0, 1}}, {active, false}, {packet, line}
    ]),
    {ok, Port} = inet:port(Listen),
    Owner = self(),
    Server = spawn(fun() -> starttls_server(Listen, Owner, Cert, Key) end),
    ok = gen_tcp:controlling_process(Listen, Server),
    Config = (config(Port))#{
        tls => Tls,
        tls_hostname => <<"smtp.test">>,
        tls_ca_file => CaFile
    },
    try
        ?assertEqual(ok, leveilleur_alert_email:send(Config, event())),
        receive
            {smtp_data, Data} ->
                ?assertNotEqual(nomatch, binary:match(Data, <<"Content-Type: text/plain">>))
        after 5000 -> error(no_message)
        end
    after
        gen_tcp:close(Listen),
        exit(Server, kill)
    end.

untrusted(#{dir := Dir}) ->
    #{server_config := ServerConfig} = cert_chain(),
    #{client_config := OtherClientConfig} = cert_chain(),
    Cert = proplists:get_value(cert, ServerConfig),
    Key = proplists:get_value(key, ServerConfig),
    OtherCa = write_ca_file(
        Dir, "other-ca.pem", proplists:get_value(cacerts, OtherClientConfig)
    ),
    {ok, Listen} = gen_tcp:listen(0, [
        binary, {ip, {127, 0, 0, 1}}, {active, false}, {packet, line}
    ]),
    {ok, Port} = inet:port(Listen),
    Owner = self(),
    Server = spawn(fun() -> starttls_server(Listen, Owner, Cert, Key) end),
    ok = gen_tcp:controlling_process(Listen, Server),
    Config = (config(Port))#{
        tls => always,
        tls_hostname => <<"smtp.test">>,
        tls_ca_file => OtherCa
    },
    try
        ?assertMatch({error, _}, leveilleur_alert_email:send(Config, event()))
    after
        gen_tcp:close(Listen),
        exit(Server, kill)
    end.

implicit_tls(#{dir := Dir}) ->
    #{server_config := ServerConfig, client_config := ClientConfig} = cert_chain(),
    Cert = proplists:get_value(cert, ServerConfig),
    Key = proplists:get_value(key, ServerConfig),
    CaFile = write_ca_file(Dir, "implicit-ca.pem", proplists:get_value(cacerts, ClientConfig)),
    Owner = self(),
    Server = spawn(fun() -> implicit_tls_server(Owner, Cert, Key) end),
    Config = (config(0))#{
        tls => if_available,
        ssl => true,
        tls_hostname => <<"smtp.test">>,
        tls_ca_file => CaFile
    },
    try
        Port =
            receive
                {tls_port, P} -> P
            after 5000 -> error(no_port)
            end,
        ?assertEqual(ok, leveilleur_alert_email:send(Config#{port => Port}, event())),
        receive
            {smtp_data, Data} ->
                ?assertNotEqual(nomatch, binary:match(Data, <<"Content-Type: text/plain">>))
        after 5000 -> error(no_message)
        end
    after
        exit(Server, kill)
    end.

tls_options_ca_file() ->
    with_temp_ca(fun(CaFile) ->
        Options = leveilleur_alert_email:smtp_options((base_config())#{tls_ca_file => CaFile}),
        Tls = proplists:get_value(tls_options, Options),
        ?assertEqual(verify_peer, proplists:get_value(verify, Tls)),
        ?assertEqual(binary_to_list(CaFile), proplists:get_value(cacertfile, Tls)),
        ?assertEqual("127.0.0.1", proplists:get_value(server_name_indication, Tls)),
        ?assertEqual(undefined, proplists:get_value(sockopts, Options))
    end).

tls_options_hostname() ->
    with_temp_ca(fun(CaFile) ->
        Config = (base_config())#{
            tls_ca_file => CaFile,
            tls_hostname => <<"mail.internal">>
        },
        Options = leveilleur_alert_email:smtp_options(Config),
        Tls = proplists:get_value(tls_options, Options),
        ?assertEqual("mail.internal", proplists:get_value(server_name_indication, Tls)),
        ?assertEqual(verify_peer, proplists:get_value(verify, Tls))
    end).

tls_options_missing_ca() ->
    Options = leveilleur_alert_email:smtp_options(
        (base_config())#{tls_ca_file => <<"/tmp/leveilleur-missing-ca.pem">>}
    ),
    ?assertMatch({error, {ca_file_not_found, _}}, Options).

plain_smtp_options() ->
    Config = (base_config())#{
        tls => never,
        tls_ca_file => <<"/tmp/leveilleur-missing-ca.pem">>
    },
    Options = leveilleur_alert_email:smtp_options(Config),
    ?assertEqual(undefined, proplists:get_value(tls_options, Options)),
    ?assertEqual(undefined, proplists:get_value(sockopts, Options)).

ca_file_validation() ->
    ?assertThrow(
        {invalid, <<"tls_ca_file">>, <<"file is not readable">>},
        leveilleur_validate:ca_file(<<"/tmp/leveilleur-missing-ca.pem">>)
    ),
    with_temp_ca(fun(CaFile) ->
        ?assertEqual(CaFile, leveilleur_validate:ca_file(CaFile))
    end).

implicit_tls_options() ->
    with_temp_ca(fun(CaFile) ->
        Config = (base_config())#{
            ssl => true,
            tls => if_available,
            tls_ca_file => CaFile,
            tls_hostname => <<"smtp.test">>
        },
        Options = leveilleur_alert_email:smtp_options(Config),
        ?assertEqual(never, proplists:get_value(tls, Options)),
        ?assertEqual(undefined, proplists:get_value(tls_options, Options)),
        SockOpts = proplists:get_value(sockopts, Options),
        ?assertEqual(verify_peer, proplists:get_value(verify, SockOpts)),
        ?assertEqual("smtp.test", proplists:get_value(server_name_indication, SockOpts)),
        ?assertEqual(binary_to_list(CaFile), proplists:get_value(cacertfile, SockOpts))
    end).

base_config() ->
    #{relay => <<"127.0.0.1">>, port => 587, tls => if_available, ssl => false}.

with_temp_ca(Fun) ->
    Path = filename:join(
        "/tmp", "leveilleur-ca-" ++ integer_to_list(erlang:unique_integer([positive])) ++ ".pem"
    ),
    ok = file:write_file(Path, <<>>),
    try
        Fun(list_to_binary(Path))
    after
        file:delete(Path)
    end.

cert_chain() ->
    Digest = {digest, sha256},
    Key = {key, {rsa, 2048, 17}},
    Extension = #'Extension'{
        extnID = ?'id-ce-subjectAltName',
        critical = false,
        extnValue = [{dNSName, "smtp.test"}]
    },
    public_key:pkix_test_data(#{
        server_chain => #{
            root => [Digest, Key],
            intermediates => [],
            peer => [Digest, Key, {extensions, [Extension]}]
        },
        client_chain => #{root => [Digest, Key], intermediates => [], peer => [Digest, Key]}
    }).

write_ca_file(Dir, Name, Cacerts) ->
    Path = filename:join(Dir, Name),
    Pem = public_key:pem_encode([{'Certificate', Cert, not_encrypted} || Cert <- Cacerts]),
    ok = file:write_file(Path, Pem),
    list_to_binary(Path).

starttls_server(Listen, Owner, Cert, Key) ->
    {ok, Socket} = gen_tcp:accept(Listen, 5000),
    ok = gen_tcp:send(Socket, <<"220 fake ESMTP\r\n">>),
    starttls_session(Socket, Owner, Cert, Key).

starttls_session(Socket, Owner, Cert, Key) ->
    case gen_tcp:recv(Socket, 0, 5000) of
        {ok, <<"EHLO", _/binary>>} ->
            ok = gen_tcp:send(Socket, <<"250-fake\r\n250 STARTTLS\r\n">>),
            starttls_session(Socket, Owner, Cert, Key);
        {ok, <<"HELO", _/binary>>} ->
            ok = gen_tcp:send(Socket, <<"250 fake\r\n">>),
            starttls_session(Socket, Owner, Cert, Key);
        {ok, <<"STARTTLS", _/binary>>} ->
            ok = gen_tcp:send(Socket, <<"220 go\r\n">>),
            case ssl:handshake(Socket, [{cert, Cert}, {key, Key}], 5000) of
                {ok, Tls} -> tls_session(Tls, Owner);
                {error, _} -> ok
            end;
        {ok, <<"QUIT", _/binary>>} ->
            gen_tcp:send(Socket, <<"221 bye\r\n">>);
        {ok, _Other} ->
            ok = gen_tcp:send(Socket, <<"502 not implemented\r\n">>),
            starttls_session(Socket, Owner, Cert, Key);
        {error, _} ->
            ok
    end.

implicit_tls_server(Owner, Cert, Key) ->
    {ok, Listen} = ssl:listen(0, [
        {cert, Cert},
        {key, Key},
        binary,
        {active, false},
        {packet, line},
        {ip, {127, 0, 0, 1}}
    ]),
    {ok, {_, Port}} = ssl:sockname(Listen),
    Owner ! {tls_port, Port},
    case ssl:transport_accept(Listen, 5000) of
        {ok, Socket} ->
            case ssl:handshake(Socket, 5000) of
                {ok, Tls} ->
                    ok = ssl:send(Tls, <<"220 fake ESMTP\r\n">>),
                    tls_session(Tls, Owner);
                {error, _} ->
                    ok
            end;
        {error, _} ->
            ok
    end.

tls_session(Socket, Owner) ->
    case ssl:recv(Socket, 0, 5000) of
        {ok, <<"EHLO", _/binary>>} ->
            ok = ssl:send(Socket, <<"250 fake\r\n">>),
            tls_session(Socket, Owner);
        {ok, <<"HELO", _/binary>>} ->
            ok = ssl:send(Socket, <<"250 fake\r\n">>),
            tls_session(Socket, Owner);
        {ok, <<"MAIL", _/binary>>} ->
            ok = ssl:send(Socket, <<"250 ok\r\n">>),
            tls_session(Socket, Owner);
        {ok, <<"RCPT", _/binary>>} ->
            ok = ssl:send(Socket, <<"250 ok\r\n">>),
            tls_session(Socket, Owner);
        {ok, <<"DATA", _/binary>>} ->
            ok = ssl:send(Socket, <<"354 go\r\n">>),
            Owner ! {smtp_data, tls_data(Socket, <<>>)},
            ok = ssl:send(Socket, <<"250 queued as 1\r\n">>),
            tls_session(Socket, Owner);
        {ok, <<"QUIT", _/binary>>} ->
            ssl:send(Socket, <<"221 bye\r\n">>);
        {ok, _Other} ->
            ok = ssl:send(Socket, <<"250 ok\r\n">>),
            tls_session(Socket, Owner);
        {error, _} ->
            ok
    end.

opportunistic_plain(#{dir := _}) ->
    {ok, Listen} = gen_tcp:listen(0, [
        binary, {ip, {127, 0, 0, 1}}, {active, false}, {packet, line}
    ]),
    {ok, Port} = inet:port(Listen),
    Owner = self(),
    Server = spawn(fun() -> plain_server(Listen, Owner) end),
    ok = gen_tcp:controlling_process(Listen, Server),
    try
        Config = (config(Port))#{tls => if_available},
        ?assertEqual(ok, leveilleur_alert_email:send(Config, event())),
        receive
            {smtp_data, Data} ->
                ?assertNotEqual(nomatch, binary:match(Data, <<"Content-Type: text/plain">>))
        after 5000 -> error(no_message)
        end
    after
        gen_tcp:close(Listen),
        exit(Server, kill)
    end.

plain_server(Listen, Owner) ->
    case gen_tcp:accept(Listen, 5000) of
        {ok, Socket} ->
            ok = gen_tcp:send(Socket, <<"220 fake ESMTP\r\n">>),
            session(Socket, Owner, accept),
            _ = gen_tcp:close(Socket),
            plain_server(Listen, Owner);
        {error, _} ->
            ok
    end.

tls_data(Socket, Acc) ->
    {ok, Line} = ssl:recv(Socket, 0, 5000),
    case Line of
        <<".\r\n">> -> Acc;
        _ -> tls_data(Socket, <<Acc/binary, Line/binary>>)
    end.

config(Port) ->
    #{
        from => <<"watch@example.test">>,
        to => [<<"ops@example.test">>],
        relay => <<"127.0.0.1">>,
        port => Port,
        tls => never
    }.

event() ->
    #{
        kind => test,
        monitor_name => <<"Le Veilleur test">>,
        status => up,
        reason => <<"test notification">>,
        checked_at => erlang:system_time(millisecond)
    }.

server(Listen) ->
    {Mode, Owner} =
        receive
            {mode, M, O} -> {M, O}
        after 30000 -> exit(no_test)
        end,
    {ok, Socket} = gen_tcp:accept(Listen, 5000),
    ok = gen_tcp:send(Socket, <<"220 fake ESMTP\r\n">>),
    session(Socket, Owner, Mode),
    _ = gen_tcp:close(Socket),
    server(Listen).

session(Socket, Owner, Mode) ->
    case gen_tcp:recv(Socket, 0, 5000) of
        {ok, <<"EHLO", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 fake\r\n">>);
        {ok, <<"HELO", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 fake\r\n">>);
        {ok, <<"MAIL", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 ok\r\n">>);
        {ok, <<"RCPT", _/binary>>} when Mode =:= refuse ->
            reply(Socket, Owner, Mode, <<"550 no such user\r\n">>);
        {ok, <<"RCPT", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 ok\r\n">>);
        {ok, <<"DATA", _/binary>>} ->
            ok = gen_tcp:send(Socket, <<"354 go\r\n">>),
            Owner ! {smtp_data, data(Socket, <<>>)},
            reply(Socket, Owner, Mode, <<"250 queued as 1\r\n">>);
        {ok, <<"RSET", _/binary>>} ->
            reply(Socket, Owner, Mode, <<"250 ok\r\n">>);
        {ok, <<"QUIT", _/binary>>} ->
            gen_tcp:send(Socket, <<"221 bye\r\n">>);
        {ok, _Other} ->
            reply(Socket, Owner, Mode, <<"502 not implemented\r\n">>);
        {error, _} ->
            ok
    end.

reply(Socket, Owner, Mode, Line) ->
    ok = gen_tcp:send(Socket, Line),
    session(Socket, Owner, Mode).

data(Socket, Acc) ->
    {ok, Line} = gen_tcp:recv(Socket, 0, 5000),
    case Line of
        <<".\r\n">> -> Acc;
        _ -> data(Socket, <<Acc/binary, Line/binary>>)
    end.

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-email-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    {ok, _} = application:ensure_all_started(ssl),
    {ok, _} = application:ensure_all_started(gen_smtp),
    {atomic, ok} = mnesia:create_table(settings, [
        {attributes, record_info(fields, settings)}, {ram_copies, [node()]}
    ]),
    ok = mnesia:wait_for_tables([settings], 5000),
    {ok, Listen} = gen_tcp:listen(0, [binary, {ip, {127, 0, 0, 1}}, {active, false}, {packet, line}]),
    {ok, Port} = inet:port(Listen),
    Server = spawn(fun() -> server(Listen) end),
    ok = gen_tcp:controlling_process(Listen, Server),
    #{port => Port, server => Server, listen => Listen, dir => Dir, previous_dir => PreviousDir}.

cleanup(#{server := Server, listen := Listen, dir := Dir, previous_dir := PreviousDir}) ->
    exit(Server, kill),
    _ = gen_tcp:close(Listen),
    _ = application:stop(mnesia),
    _ = mnesia:delete_schema([node()]),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    _ = file:del_dir_r(Dir),
    ok.
