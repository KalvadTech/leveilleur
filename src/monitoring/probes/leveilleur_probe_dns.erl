-module(leveilleur_probe_dns).
-behaviour(leveilleur_probe).

-include_lib("kernel/src/inet_dns.hrl").

-export([check/2]).

check(Config, TimeoutMs) ->
    Name = maps:get(name, Config),
    Type = maps:get(query_type, Config, a),
    Options = [{retry, 1} | nameserver_options(Config)],
    case inet_res:resolve(binary_to_list(Name), in, Type, Options, TimeoutMs) of
        {ok, Message} ->
            #dns_rec{header = #dns_header{rcode = Rcode}, anlist = Records} = Message,
            response(Rcode, Type, Records, maps:get(expected, Config, []));
        {error, Reason} ->
            {down, Reason, #{answers => [], answer_count => 0}}
    end.

response(0, Type, Records, Expected) ->
    Answers = answers(Type, Records),
    Metrics = #{answers => Answers, answer_count => length(Answers)},
    ExpectedAnswers = lists:usort([expected_answer(Type, Value) || Value <- Expected]),
    case {Answers, ExpectedAnswers -- Answers} of
        {[], _} ->
            {down, <<"DNS query returned no records">>, Metrics};
        {_, []} ->
            {ok, Metrics};
        {_, Missing} ->
            Reason = iolist_to_binary([<<"DNS response is missing expected values: ">>, lists:join(<<", ">>, Missing)]),
            {down, Reason, Metrics}
    end;
response(3, _Type, _Records, _Expected) ->
    {down, nxdomain, #{answers => [], answer_count => 0}};
response(Rcode, _Type, _Records, _Expected) ->
    {down, {dns_rcode, Rcode}, #{answers => [], answer_count => 0}}.

answers(Type, Records) ->
    lists:usort([
        normalize(Type, inet_dns:rr(Record, data))
     || Record <- Records,
        inet_dns:rr(Record, type) =:= Type
    ]).

normalize(Type, Value) when Type =:= a; Type =:= aaaa ->
    leveilleur_util:binary(inet:ntoa(Value));
normalize(Type, {Preference, Domain}) when Type =:= mx ->
    iolist_to_binary([integer_to_binary(Preference), <<" ">>, dns_name(Domain)]);
normalize(Type, Domain) when Type =:= cname; Type =:= ns ->
    dns_name(Domain);
normalize(txt, Segments) ->
    iolist_to_binary(Segments).

expected_answer(Type, Value) when Type =:= a; Type =:= aaaa ->
    case inet:parse_address(binary_to_list(Value)) of
        {ok, Address} -> leveilleur_util:binary(inet:ntoa(Address));
        {error, _} -> Value
    end;
expected_answer(txt, Value) -> Value;
expected_answer(_Type, Value) ->
    string:lowercase(string:trim(Value, trailing, ".")).

dns_name(Domain) ->
    string:lowercase(string:trim(leveilleur_util:binary(Domain), trailing, ".")).

nameserver_options(Config) ->
    case maps:get(server, Config, undefined) of
        undefined -> [];
        Server ->
            {ok, Address} = inet:parse_address(binary_to_list(Server)),
            [{nameservers, [{Address, maps:get(port, Config, 53)}]}]
    end.
