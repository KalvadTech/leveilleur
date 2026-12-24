-module(leveilleur_http_util_tests).

-include_lib("eunit/include/eunit.hrl").

%% Minimal cowboy req maps. Cowboy derives `port` from the Host header and
%% defaults it to 80 when the listener transport is plain TCP (see
%% cowboy_http:default_port/1), which is the case behind a TLS-terminating
%% proxy that forwards "Host: example.com" without a port.

proxied_https_host_without_port_test() ->
    %% Reproduces the ":80 appended to https URL" bug.
    Req = #{
        scheme => <<"http">>,
        host => <<"example.com">>,
        port => 80,
        headers => #{<<"x-forwarded-proto">> => <<"https">>}
    },
    ?assertEqual(<<"https://example.com">>, leveilleur_http_util:request_base_url(Req)).

direct_https_default_port_test() ->
    Req = #{scheme => <<"https">>, host => <<"example.com">>, port => 443, headers => #{}},
    ?assertEqual(<<"https://example.com">>, leveilleur_http_util:request_base_url(Req)).

direct_https_custom_port_test() ->
    Req = #{scheme => <<"https">>, host => <<"example.com">>, port => 8443, headers => #{}},
    ?assertEqual(<<"https://example.com:8443">>, leveilleur_http_util:request_base_url(Req)).

proxied_https_custom_port_test() ->
    Req = #{
        scheme => <<"http">>,
        host => <<"example.com">>,
        port => 8443,
        headers => #{<<"x-forwarded-proto">> => <<"https">>}
    },
    ?assertEqual(<<"https://example.com:8443">>, leveilleur_http_util:request_base_url(Req)).

plain_http_default_port_test() ->
    Req = #{scheme => <<"http">>, host => <<"example.com">>, port => 80, headers => #{}},
    ?assertEqual(<<"http://example.com">>, leveilleur_http_util:request_base_url(Req)).

plain_http_custom_port_test() ->
    Req = #{scheme => <<"http">>, host => <<"example.com">>, port => 8080, headers => #{}},
    ?assertEqual(<<"http://example.com:8080">>, leveilleur_http_util:request_base_url(Req)).
