-module(leveilleur_safe_next_tests).

-include_lib("eunit/include/eunit.hrl").

keeps_local_paths_test() ->
    ?assertEqual(<<"/">>, leveilleur_auth_handler:safe_next(<<"/">>)),
    ?assertEqual(<<"/admin/settings">>, leveilleur_auth_handler:safe_next(<<"/admin/settings">>)),
    ?assertEqual(<<"/status/a?b=c">>, leveilleur_auth_handler:safe_next(<<"/status/a?b=c">>)).

rejects_other_origins_test() ->
    Bad = [
        <<"//evil.example">>,
        <<"/\\evil.example">>,
        <<"/\\/evil.example">>,
        <<"/\t/evil.example">>,
        <<"/\n/evil.example">>,
        <<"/\r/evil.example">>,
        <<"https://evil.example">>,
        <<"evil.example">>,
        <<>>
    ],
    [?assertEqual(<<"/">>, leveilleur_auth_handler:safe_next(Next)) || Next <- Bad].
