-module(leveilleur_probe).

-callback check(Config :: map(), TimeoutMs :: pos_integer()) ->
    {ok, Metrics :: map()}
    | {warn, Reason :: term(), Metrics :: map()}
    | {down, Reason :: term(), Metrics :: map()}.

-export([run/3, module/1, format_reason/3, ssl_options/0]).

run(Type, Config, TimeoutMs) ->
    Started = erlang:monotonic_time(microsecond),
    Outcome = try
        (module(Type)):check(Config, TimeoutMs)
    catch
        Class:CaughtReason -> {down, {Class, CaughtReason}, #{}}
    end,
    Latency = max(0, (erlang:monotonic_time(microsecond) - Started) div 1000),
    case Outcome of
        {ok, Metrics} -> {up, Latency, <<"ok">>, Metrics};
        {warn, Reason, Metrics} -> {warn, Latency, format_reason(Reason, Config, TimeoutMs), Metrics};
        {down, Reason, Metrics} -> {down, Latency, format_reason(Reason, Config, TimeoutMs), Metrics}
    end.

format_reason({failed_connect, Parts}, Config, _TimeoutMs) ->
    Address = proplists:get_value(to_address, Parts),
    network_message(failed_reason(Parts), address_target(Address, Config));
format_reason({tls_alert, {Type, _}}, Config, _TimeoutMs) ->
    tls_message(Type, target(Config));
format_reason({bad_cert, Type}, Config, _TimeoutMs) ->
    tls_message(Type, target(Config));
format_reason(timeout, _Config, TimeoutMs) ->
    iolist_to_binary(io_lib:format("request timed out after ~bms", [TimeoutMs]));
format_reason(Reason, Config, _TimeoutMs) when Reason =:= econnrefused; Reason =:= econnreset; Reason =:= ehostunreach; Reason =:= enetunreach; Reason =:= etimedout; Reason =:= nxdomain ->
    network_message(Reason, target(Config));
format_reason({dns_rcode, Rcode}, _Config, _TimeoutMs) ->
    iolist_to_binary(io_lib:format("DNS query returned error code ~b", [Rcode]));
format_reason(closed, Config, _TimeoutMs) ->
    <<"connection closed (", (target(Config))/binary, ")">>;
format_reason({error, Reason}, Config, TimeoutMs) ->
    format_reason(Reason, Config, TimeoutMs);
format_reason({remote_http_status, Status}, _Config, _TimeoutMs) ->
    iolist_to_binary(io_lib:format("remote endpoint returned HTTP ~b", [Status]));
format_reason(Reason, _Config, _TimeoutMs) ->
    leveilleur_util:format_reason(Reason).

network_message(econnrefused, Target) -> <<"connection refused (", Target/binary, ")">>;
network_message(econnreset, Target) -> <<"connection reset (", Target/binary, ")">>;
network_message(ehostunreach, Target) -> <<"host unreachable (", Target/binary, ")">>;
network_message(enetunreach, Target) -> <<"network unreachable (", Target/binary, ")">>;
network_message(etimedout, Target) -> <<"connection timed out (", Target/binary, ")">>;
network_message(nxdomain, Target) -> <<"DNS name could not be resolved (", Target/binary, ")">>;
network_message(Reason, Target) -> <<"connection failed (", Target/binary, "): ", (leveilleur_util:format_reason(Reason))/binary>>.

tls_message(unknown_ca, Target) -> <<"TLS certificate authority is not trusted (", Target/binary, ")">>;
tls_message(certificate_expired, Target) -> <<"TLS certificate has expired (", Target/binary, ")">>;
tls_message(hostname_mismatch, Target) -> <<"TLS hostname does not match the certificate (", Target/binary, ")">>;
tls_message(handshake_failure, Target) -> <<"TLS handshake failed (", Target/binary, ")">>;
tls_message(bad_certificate, Target) -> <<"TLS certificate is invalid (", Target/binary, ")">>;
tls_message(Type, Target) -> <<"TLS error (", Target/binary, "): ", (leveilleur_util:format_reason(Type))/binary>>.

failed_reason([{inet, _, Reason} | _]) -> Reason;
failed_reason([_ | Rest]) -> failed_reason(Rest);
failed_reason([]) -> unknown.

address_target({Host, Port}, _Config) ->
    <<(leveilleur_util:binary(Host))/binary, ":", (integer_to_binary(Port))/binary>>;
address_target(_, Config) -> target(Config).

target(#{host := Host, port := Port}) ->
    <<(leveilleur_util:binary(Host))/binary, ":", (integer_to_binary(Port))/binary>>;
target(#{name := Name, query_type := Type}) ->
    <<Name/binary, " ", (string:uppercase(leveilleur_util:binary(Type)))/binary>>;
target(#{url := Url}) ->
    case uri_string:parse(Url) of
        #{host := Host, port := Port} -> <<(leveilleur_util:binary(Host))/binary, ":", (integer_to_binary(Port))/binary>>;
        #{scheme := <<"https">>, host := Host} -> <<(leveilleur_util:binary(Host))/binary, ":443">>;
        #{host := Host} -> <<(leveilleur_util:binary(Host))/binary, ":80">>;
        _ -> Url
    end;
target(_) -> <<"unknown target">>.

ssl_options() ->
    [
        {verify, verify_peer},
        {cacerts, public_key:cacerts_get()},
        {depth, 4},
        {customize_hostname_check, [{match_fun, public_key:pkix_verify_hostname_match_fun(https)}]}
    ].

module(http) -> leveilleur_probe_http;
module(tls_cert) -> leveilleur_probe_tls_cert;
module(tcp) -> leveilleur_probe_tcp;
module(dns) -> leveilleur_probe_dns;
module(leveilleur_node) -> leveilleur_probe_node.
