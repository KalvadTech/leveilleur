-module(leveilleur_probe_tls_cert).
-behaviour(leveilleur_probe).

-include_lib("public_key/include/OTP-PUB-KEY.hrl").

-export([check/2]).

check(Config, TimeoutMs) ->
    Host = maps:get(host, Config),
    Port = maps:get(port, Config, 443),
    Options = [{server_name_indication, binary_to_list(Host)} | leveilleur_probe:ssl_options()],
    case connect_target(Host, Config) of
        {ok, Target} ->
            connect(Target, Port, Options, TimeoutMs, Config);
        {error, Reason} ->
            {down, Reason, #{}}
    end.

connect_target(Host, Config) ->
    case maps:get(resolve_to, Config, undefined) of
        undefined -> {ok, binary_to_list(Host)};
        ResolveTo -> inet:parse_address(binary_to_list(ResolveTo))
    end.

connect(Target, Port, Options, TimeoutMs, Config) ->
    case ssl:connect(Target, Port, Options, TimeoutMs) of
        {ok, Socket} ->
            Result = case ssl:peercert(Socket) of
                {ok, Der} -> certificate_status(Der, Config);
                {error, Reason} -> {down, Reason, #{}}
            end,
            ok = ssl:close(Socket),
            Result;
        {error, Reason} ->
            {down, Reason, #{}}
    end.

certificate_status(Der, Config) ->
    Cert = public_key:pkix_decode_cert(Der, otp),
    #'OTPCertificate'{tbsCertificate = Tbs} = Cert,
    #'OTPTBSCertificate'{validity = #'Validity'{notAfter = NotAfter}} = Tbs,
    ExpiresAt = certificate_time(NotAfter),
    SecondsLeft = ExpiresAt - erlang:system_time(second),
    DaysLeft = SecondsLeft div 86400,
    Metrics = #{
        days_remaining => DaysLeft,
        not_after => leveilleur_util:iso8601(ExpiresAt * 1000)
    },
    CriticalDays = maps:get(critical_days, Config, 3),
    WarnDays = maps:get(warn_days, Config, 14),
    case {SecondsLeft =< 0, DaysLeft =< CriticalDays, DaysLeft =< WarnDays} of
        {true, _, _} -> {down, <<"certificate has expired">>, Metrics};
        {false, true, _} ->
            {down, iolist_to_binary(io_lib:format("certificate expires in ~b days", [DaysLeft])), Metrics};
        {false, false, true} ->
            {warn, iolist_to_binary(io_lib:format("certificate expires in ~b days", [DaysLeft])), Metrics};
        _ -> {ok, Metrics}
    end.

certificate_time({utcTime, Value}) ->
    parse_time(leveilleur_util:binary(Value), utc);
certificate_time({generalTime, Value}) ->
    parse_time(leveilleur_util:binary(Value), general).

parse_time(Value, utc) ->
    <<YY:2/binary, Rest/binary>> = Value,
    ShortYear = binary_to_integer(YY),
    Year = case ShortYear >= 50 of true -> 1900 + ShortYear; false -> 2000 + ShortYear end,
    parse_datetime(Year, Rest);
parse_time(Value, general) ->
    <<YearBin:4/binary, Rest/binary>> = Value,
    parse_datetime(binary_to_integer(YearBin), Rest).

parse_datetime(Year, Value) ->
    <<Month:2/binary, Day:2/binary, Hour:2/binary, Minute:2/binary, Second:2/binary, _/binary>> = Value,
    Datetime = {
        {Year, binary_to_integer(Month), binary_to_integer(Day)},
        {binary_to_integer(Hour), binary_to_integer(Minute), binary_to_integer(Second)}
    },
    calendar:datetime_to_gregorian_seconds(Datetime) - 62167219200.
