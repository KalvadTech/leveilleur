-module(leveilleur_local_auth).

-include("leveilleur.hrl").

-export([register_first/3, create/2, authenticate/3, normalize_username/1, verify_password/2]).

-define(PBKDF2_ITERATIONS, 210000).

register_first(Username, Password, BootstrapToken) ->
    attempt(fun() ->
        case leveilleur_store:user_count() of
            0 ->
                Normalized = normalize_username(Username),
                ok = validate_password(Password),
                leveilleur_store:register_local_user(Normalized, hash_password(Password), BootstrapToken);
            _ -> {error, forbidden}
        end
    end).

create(Username, Password) ->
    attempt(fun() ->
        Normalized = normalize_username(Username),
        ok = validate_password(Password),
        leveilleur_store:register_local_user(Normalized, hash_password(Password), undefined)
    end).

authenticate(Username, Password, Peer) ->
    Normalized = try normalize_username(Username) catch _:_ -> <<>> end,
    Key = {local, Peer, Normalized},
    case leveilleur_store:login_allowed(Key) of
        ok ->
            Valid = case leveilleur_store:local_user(Normalized) of
                {ok, #local_user{password_hash = Hash}} -> verify_password(Password, Hash);
                {error, not_found} -> false
            end,
            ok = leveilleur_store:record_login_result(Key, Valid),
            case Valid of
                true ->
                    {ok, #{
                        <<"sub">> => <<"local:", Normalized/binary>>,
                        <<"name">> => Normalized,
                        <<"role">> => undefined
                    }};
                false -> {error, unauthorized}
            end;
        {error, {locked, _}} = Error -> Error
    end.

normalize_username(Value) when is_binary(Value) ->
    Username = string:lowercase(string:trim(Value)),
    case re:run(Username, <<"^[a-z0-9][a-z0-9_.-]{2,63}$">>, [{capture, none}]) of
        match -> Username;
        nomatch -> erlang:throw({invalid, <<"username">>, <<"use 3 to 64 letters, digits, dots, underscores, or hyphens">>})
    end;
normalize_username(_) ->
    erlang:throw({invalid, <<"username">>, <<"is required">>}).

verify_password(Password, Encoded) when is_binary(Password), is_binary(Encoded) ->
    try
        [<<"pbkdf2_sha256">>, IterationsBin, Salt64, Digest64] = binary:split(Encoded, <<":">>, [global]),
        Iterations = binary_to_integer(IterationsBin),
        Salt = base64:decode(Salt64, #{mode => urlsafe, padding => false}),
        Expected = base64:decode(Digest64, #{mode => urlsafe, padding => false}),
        Actual = crypto:pbkdf2_hmac(sha256, Password, Salt, Iterations, byte_size(Expected)),
        leveilleur_util:constant_time_equal(Actual, Expected)
    catch
        _:_ -> false
    end;
verify_password(_, _) -> false.

hash_password(Password) ->
    Salt = crypto:strong_rand_bytes(16),
    Digest = crypto:pbkdf2_hmac(sha256, Password, Salt, ?PBKDF2_ITERATIONS, 32),
    iolist_to_binary([
        <<"pbkdf2_sha256:">>, integer_to_binary(?PBKDF2_ITERATIONS), <<":">>,
        base64:encode(Salt, #{mode => urlsafe, padding => false}), <<":">>,
        base64:encode(Digest, #{mode => urlsafe, padding => false})
    ]).

validate_password(Password) when is_binary(Password) ->
    Size = byte_size(Password),
    case Size >= 12 andalso Size =< 128 of
        true -> ok;
        false -> erlang:throw({invalid, <<"password">>, <<"use 12 to 128 bytes">>})
    end;
validate_password(_) ->
    erlang:throw({invalid, <<"password">>, <<"is required">>}).

attempt(Fun) ->
    try
        Fun()
    catch
        throw:{invalid, Field, Message} -> {error, {invalid, Field, Message}}
    end.
