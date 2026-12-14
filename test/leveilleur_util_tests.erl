-module(leveilleur_util_tests).

-include_lib("eunit/include/eunit.hrl").

user_agent_test() ->
    ?assertMatch(<<"LeVeilleur/", _/binary>>, leveilleur_util:user_agent()).

user_agent_header_test() ->
    {"user-agent", Value} = leveilleur_util:user_agent_header(),
    ?assert(is_list(Value)),
    ?assert(lists:prefix("LeVeilleur/", Value)).

with_user_agent_adds_default_test() ->
    Headers = [{"accept", "application/json"}],
    [Header | Rest] = leveilleur_util:with_user_agent(Headers),
    ?assertEqual({"user-agent", binary_to_list(leveilleur_util:user_agent())}, Header),
    ?assertEqual(Headers, Rest).

with_user_agent_preserves_configured_test() ->
    Headers = [{"User-Agent", "custom/1.0"}, {"accept", "application/json"}],
    ?assertEqual(Headers, leveilleur_util:with_user_agent(Headers)).

with_user_agent_ignores_key_case_test() ->
    Headers = [{"USER-AGENT", "custom/1.0"}],
    ?assertEqual(Headers, leveilleur_util:with_user_agent(Headers)).
