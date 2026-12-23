-module(leveilleur_sigv4_tests).

-include_lib("eunit/include/eunit.hrl").

%% Expected signatures are the S3 examples published by AWS for
%% Signature Version 4 (header-based authentication).

-define(TIME, {{2013, 5, 24}, {0, 0, 0}}).
-define(HOST, {"host", "examplebucket.s3.amazonaws.com"}).
-define(EMPTY_SHA256, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855").

get_object_test() ->
    Headers = sign(get, "/test.txt", [?HOST, {"range", "bytes=0-9"}], <<>>, []),
    ?assertEqual(
        "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, "
        "SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, "
        "Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41",
        proplists:get_value("Authorization", Headers)
    ),
    ?assertEqual(?EMPTY_SHA256, proplists:get_value("x-amz-content-sha256", Headers)),
    ?assertEqual("20130524T000000Z", proplists:get_value("x-amz-date", Headers)).

put_object_test() ->
    Headers = sign(
        put,
        "/test%24file.text",
        [
            ?HOST,
            {"date", "Fri, 24 May 2013 00:00:00 GMT"},
            {"x-amz-storage-class", "REDUCED_REDUNDANCY"}
        ],
        <<"Welcome to Amazon S3.">>,
        []
    ),
    ?assertEqual(
        "98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd", signature(Headers)
    ).

get_lifecycle_test() ->
    Headers = sign(get, "/", [?HOST, {"x-amz-content-sha256", ?EMPTY_SHA256}], <<>>, [
        {"lifecycle", ""}
    ]),
    ?assertEqual(
        "fea454ca298b7da1c68078a5d1bdbfbbe0d65c699e0f91ac7a200a0136783543", signature(Headers)
    ).

list_objects_test() ->
    Headers = sign(get, "/", [?HOST, {"x-amz-content-sha256", ?EMPTY_SHA256}], <<>>, [
        {"max-keys", "2"}, {"prefix", "J"}
    ]),
    ?assertEqual(
        "34b48302e7b5fa45bde8084f4b7868a86f0a534bc59db6670ed5711ef69dc6f7", signature(Headers)
    ).

session_token_test() ->
    Credentials = (credentials())#{session_token => "token"},
    Headers = leveilleur_sigv4:sign(get, "/", [?HOST], <<>>, [], Credentials, ?TIME),
    ?assertEqual("token", proplists:get_value("x-amz-security-token", Headers)),
    ?assertNotEqual(
        nomatch,
        string:find(proplists:get_value("Authorization", Headers), "x-amz-security-token")
    ).

encode_path_test() ->
    ?assertEqual("a/b%20c/%2B%3D~-_.", leveilleur_sigv4:encode_path("a/b c/+=~-_.")),
    ?assertEqual("%C3%A9", leveilleur_sigv4:encode_path(binary_to_list(<<"é"/utf8>>))).

query_string_test() ->
    ?assertEqual(
        "list-type=2&prefix=a%2Fb%20c&token=",
        lists:flatten(
            leveilleur_sigv4:query_string([{"list-type", "2"}, {"prefix", "a/b c"}, {"token", ""}])
        )
    ).

sign(Method, Path, Headers, Body, Params) ->
    leveilleur_sigv4:sign(Method, Path, Headers, Body, Params, credentials(), ?TIME).

credentials() ->
    #{
        access_key_id => "AKIAIOSFODNN7EXAMPLE",
        secret_access_key => "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
        session_token => undefined,
        region => "us-east-1",
        service => "s3"
    }.

signature(Headers) ->
    lists:last(string:split(proplists:get_value("Authorization", Headers), "Signature=")).
