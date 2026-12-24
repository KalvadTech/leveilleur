-module(leveilleur_util).

-export([
    data_dir/0,
    port/0,
    id/0,
    token/1,
    hash_secret/1,
    verify_secret/2,
    hash_token/1,
    constant_time_equal/2,
    json_encode/1,
    json_decode/1,
    binary/1,
    integer/2,
    boolean/1,
    get/3,
    format_reason/1,
    iso8601/1,
    status_atom/1,
    scope_atoms/1,
    version/0,
    asset_version/0,
    static_path/1,
    user_agent/0,
    user_agent_header/0,
    with_user_agent/1
]).

data_dir() ->
    os:getenv("DATA_DIR", "/data").

version() ->
    case application:get_key(leveilleur, vsn) of
        {ok, Vsn} -> binary(Vsn);
        undefined -> <<"unknown">>
    end.

%% Goes into asset URLs, so only URL-safe characters are kept.
asset_version() ->
    Value = os:getenv("VERSION", "dev"),
    case re:run(Value, "^[0-9A-Za-z._-]{1,64}$", [{capture, none}]) of
        match -> list_to_binary(Value);
        nomatch -> <<"dev">>
    end.

static_path(File) ->
    <<"/static/", (asset_version())/binary, "/", File/binary>>.

user_agent() ->
    <<"LeVeilleur/", (version())/binary>>.

user_agent_header() ->
    {"user-agent", binary_to_list(user_agent())}.

with_user_agent(Headers) ->
    HasUserAgent = lists:any(fun({K, _}) -> string:lowercase(K) =:= "user-agent" end, Headers),
    case HasUserAgent of
        true -> Headers;
        false -> [user_agent_header() | Headers]
    end.

port() ->
    integer(os:getenv("PORT", "8080"), 8080).

id() ->
    token(12).

token(Bytes) ->
    base64:encode(crypto:strong_rand_bytes(Bytes), #{mode => urlsafe, padding => false}).

hash_secret(Secret) ->
    Salt = crypto:strong_rand_bytes(16),
    Digest = crypto:mac(hmac, sha256, Salt, binary(Secret)),
    iolist_to_binary([
        <<"v1:">>,
        base64:encode(Salt, #{mode => urlsafe, padding => false}),
        <<":">>,
        base64:encode(Digest, #{mode => urlsafe, padding => false})
    ]).

verify_secret(Secret, Encoded) ->
    try
        [<<"v1">>, Salt64, Digest64] = binary:split(binary(Encoded), <<":">>, [global]),
        Salt = base64:decode(Salt64, #{mode => urlsafe, padding => false}),
        Expected = base64:decode(Digest64, #{mode => urlsafe, padding => false}),
        Actual = crypto:mac(hmac, sha256, Salt, binary(Secret)),
        constant_time_equal(Actual, Expected)
    catch
        _:_ -> false
    end.

hash_token(Token) ->
    crypto:hash(sha256, binary(Token)).

constant_time_equal(A, B) when byte_size(A) =:= byte_size(B) ->
    crypto:hash_equals(A, B);
constant_time_equal(_, _) ->
    false.

json_encode(Term) ->
    iolist_to_binary(json:encode(Term)).

json_decode(Body) ->
    try
        {ok, json:decode(Body)}
    catch
        _:_ -> {error, invalid_json}
    end.

binary(Value) when is_binary(Value) -> Value;
binary(Value) when is_atom(Value) -> atom_to_binary(Value);
binary(Value) when is_integer(Value) -> integer_to_binary(Value);
binary(Value) when is_float(Value) -> float_to_binary(Value, [short]);
binary(Value) when is_list(Value) -> unicode:characters_to_binary(Value).

integer(Value, _Default) when is_integer(Value) -> Value;
integer(Value, Default) when is_binary(Value) ->
    try binary_to_integer(Value) catch _:_ -> Default end;
integer(Value, Default) when is_list(Value) ->
    try list_to_integer(Value) catch _:_ -> Default end;
integer(_Value, Default) -> Default.

boolean(true) -> true;
boolean(<<"true">>) -> true;
boolean(<<"1">>) -> true;
boolean(1) -> true;
boolean("true") -> true;
boolean(_) -> false.

get(Key, Map, Default) when is_map(Map), is_atom(Key) ->
    case maps:find(Key, Map) of
        {ok, Value} -> Value;
        error -> maps:get(atom_to_binary(Key), Map, Default)
    end;
get(_Key, _Map, Default) -> Default.

format_reason(Reason) when is_binary(Reason) -> Reason;
format_reason(Reason) ->
    iolist_to_binary(io_lib:format("~0tp", [Reason])).

iso8601(Milliseconds) ->
    binary(calendar:system_time_to_rfc3339(Milliseconds, [{unit, millisecond}, {offset, "Z"}])).

status_atom(<<"up">>) -> up;
status_atom(<<"warn">>) -> warn;
status_atom(<<"down">>) -> down;
status_atom(<<"pending">>) -> pending;
status_atom(<<"paused">>) -> paused;
status_atom(up) -> up;
status_atom(warn) -> warn;
status_atom(down) -> down;
status_atom(pending) -> pending;
status_atom(paused) -> paused.

scope_atoms(Scopes) when is_list(Scopes) ->
    lists:usort([scope_atom(S) || S <- Scopes, scope_atom(S) =/= undefined]);
scope_atoms(Scopes) when is_binary(Scopes) ->
    scope_atoms(binary:split(Scopes, [<<",">>, <<" ">>], [global, trim_all]));
scope_atoms(_) -> [].

scope_atom(<<"read">>) -> read;
scope_atom(<<"write">>) -> write;
scope_atom(<<"admin">>) -> admin;
scope_atom(read) -> read;
scope_atom(write) -> write;
scope_atom(admin) -> admin;
scope_atom(_) -> undefined.
