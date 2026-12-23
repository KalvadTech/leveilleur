-module(leveilleur_sigv4).

-export([sign/6, sign/7, query_string/1, encode_path/1]).

%% Credentials is a map with access_key_id, secret_access_key, session_token
%% (undefined or a string), region, and service. Headers are string pairs and
%% must include "host". The result adds the x-amz-* and Authorization headers.
sign(Method, Path, Headers, Payload, Params, Credentials) ->
    sign(Method, Path, Headers, Payload, Params, Credentials, calendar:universal_time()).

sign(Method, Path, Headers0, Payload, Params, Credentials, Time) ->
    #{
        access_key_id := AccessKey,
        secret_access_key := SecretKey,
        session_token := Token,
        region := Region,
        service := Service
    } = Credentials,
    Date = amz_date(Time),
    Day = lists:sublist(Date, 8),
    {PayloadHash, Headers1} =
        case proplists:get_value("x-amz-content-sha256", Headers0) of
            undefined ->
                Hash = hex(crypto:hash(sha256, Payload)),
                {Hash, [{"x-amz-content-sha256", Hash}, {"x-amz-date", Date} | Headers0]};
            Hash ->
                {Hash, [{"x-amz-date", Date} | Headers0]}
        end,
    Headers2 =
        case Token of
            undefined -> Headers1;
            _ -> [{"x-amz-security-token", Token} | Headers1]
        end,
    {CanonicalHeaders, SignedHeaders} = canonical_headers(Headers2),
    CanonicalRequest = [
        string:uppercase(atom_to_list(Method)),
        $\n,
        Path,
        $\n,
        canonical_query(Params),
        $\n,
        CanonicalHeaders,
        $\n,
        SignedHeaders,
        $\n,
        PayloadHash
    ],
    Scope = [Day, $/, Region, $/, Service, "/aws4_request"],
    ToSign = [
        "AWS4-HMAC-SHA256\n",
        Date,
        $\n,
        Scope,
        $\n,
        hex(crypto:hash(sha256, CanonicalRequest))
    ],
    KeyDate = hmac("AWS4" ++ SecretKey, Day),
    KeyRegion = hmac(KeyDate, Region),
    KeyService = hmac(KeyRegion, Service),
    SigningKey = hmac(KeyService, "aws4_request"),
    Signature = hex(hmac(SigningKey, ToSign)),
    Authorization = lists:flatten([
        "AWS4-HMAC-SHA256 Credential=",
        AccessKey,
        $/,
        Scope,
        ", SignedHeaders=",
        SignedHeaders,
        ", Signature=",
        Signature
    ]),
    [{"Authorization", Authorization} | Headers2].

query_string(Params) ->
    lists:join("&", [[Name, $=, encode(Value)] || {Name, Value} <- Params]).

%% Keeps "/" so an object key maps to the request path.
encode_path(Key) ->
    lists:append([
        case unreserved(Byte) orelse Byte =:= $/ of
            true -> [Byte];
            false -> escape(Byte)
        end
     || <<Byte>> <= bytes(Key)
    ]).

canonical_headers(Headers) ->
    Sorted = lists:keysort(1, [
        {string:lowercase(Name), string:trim(Value)}
     || {Name, Value} <- Headers
    ]),
    {
        [[Name, $:, Value, $\n] || {Name, Value} <- Sorted],
        lists:join(";", [Name || {Name, _} <- Sorted])
    }.

canonical_query(Params) ->
    lists:join("&", lists:sort([lists:flatten([encode(N), $=, encode(V)]) || {N, V} <- Params])).

encode(Value) when is_integer(Value) -> encode(integer_to_list(Value));
encode(Value) when is_atom(Value) -> encode(atom_to_list(Value));
encode(Value) ->
    lists:append([
        case unreserved(Byte) of
            true -> [Byte];
            false -> escape(Byte)
        end
     || <<Byte>> <= bytes(Value)
    ]).

%% Strings here come from binary_to_list/1, so a list holds UTF-8 bytes.
bytes(Value) ->
    try
        iolist_to_binary(Value)
    catch
        error:badarg -> unicode:characters_to_binary(Value)
    end.

unreserved(C) when C >= $A, C =< $Z -> true;
unreserved(C) when C >= $a, C =< $z -> true;
unreserved(C) when C >= $0, C =< $9 -> true;
unreserved(C) -> lists:member(C, "-_.~").

escape(Byte) ->
    [$% | binary_to_list(binary:encode_hex(<<Byte>>, uppercase))].

amz_date({{Year, Month, Day}, {Hour, Minute, Second}}) ->
    lists:flatten(
        io_lib:format("~4..0B~2..0B~2..0BT~2..0B~2..0B~2..0BZ", [Year, Month, Day, Hour, Minute, Second])
    ).

hmac(Key, Data) ->
    crypto:mac(hmac, sha256, Key, Data).

hex(Binary) ->
    binary_to_list(binary:encode_hex(Binary, lowercase)).
