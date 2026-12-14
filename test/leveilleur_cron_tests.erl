-module(leveilleur_cron_tests).

-include_lib("eunit/include/eunit.hrl").

cron_test_() ->
    [
        {"daily schedule", fun daily/0},
        {"steps", fun steps/0},
        {"ranges and lists", fun ranges_and_lists/0},
        {"Sunday aliases", fun sunday_aliases/0},
        {"day fields use cron OR semantics", fun day_or_semantics/0},
        {"leap day", fun leap_day/0},
        {"invalid expressions", fun invalid_expressions/0}
    ].

daily() ->
    From = milliseconds({{2026, 12, 14}, {1, 30, 0}}),
    Expected = milliseconds({{2026, 12, 14}, {2, 0, 0}}),
    ?assertEqual({ok, Expected}, leveilleur_cron:next(<<"0 2 * * *">>, From)).

steps() ->
    From = milliseconds({{2026, 12, 14}, {2, 7, 0}}),
    Expected = milliseconds({{2026, 12, 14}, {2, 15, 0}}),
    ?assertEqual({ok, Expected}, leveilleur_cron:next(<<"*/15 * * * *">>, From)).

ranges_and_lists() ->
    From = milliseconds({{2026, 12, 14}, {2, 7, 0}}),
    Expected = milliseconds({{2027, 1, 1}, {9, 0, 0}}),
    ?assertMatch({ok, _}, leveilleur_cron:parse(<<"0 9,11-15/2 1 1 *">>)),
    ?assertEqual({ok, Expected}, leveilleur_cron:next(<<"0 9-17/2 1 1 *">>, From)).

sunday_aliases() ->
    From = milliseconds({{2026, 12, 13}, {1, 0, 0}}),
    Expected = milliseconds({{2026, 12, 13}, {2, 0, 0}}),
    ?assertEqual({ok, Expected}, leveilleur_cron:next(<<"0 2 * * 0">>, From)),
    ?assertEqual({ok, Expected}, leveilleur_cron:next(<<"0 2 * * 7">>, From)).

day_or_semantics() ->
    From = milliseconds({{2026, 2, 13}, {1, 0, 0}}),
    Expected = milliseconds({{2026, 2, 20}, {0, 0, 0}}),
    ?assertEqual({ok, Expected}, leveilleur_cron:next(<<"0 0 13 * 5">>, From)).

leap_day() ->
    From = milliseconds({{2027, 3, 1}, {0, 0, 0}}),
    Expected = milliseconds({{2028, 2, 29}, {0, 0, 0}}),
    ?assertEqual({ok, Expected}, leveilleur_cron:next(<<"0 0 29 2 *">>, From)).

invalid_expressions() ->
    ?assertEqual({error, <<"must have five fields">>}, leveilleur_cron:parse(<<"* * * *">>)),
    ?assertEqual({error, <<"minute is invalid">>}, leveilleur_cron:parse(<<"61 * * * *">>)),
    ?assertEqual({error, <<"minute is invalid">>}, leveilleur_cron:parse(<<"*/0 * * * *">>)),
    ?assertEqual({error, <<"day of week is invalid">>}, leveilleur_cron:parse(<<"* * * * 8">>)),
    ?assertEqual({error, <<"hour is invalid">>}, leveilleur_cron:parse(<<"* 1-5/0 * * *">>)).

milliseconds(DateTime) ->
    (calendar:datetime_to_gregorian_seconds(DateTime) -
        calendar:datetime_to_gregorian_seconds({{1970, 1, 1}, {0, 0, 0}})) * 1000.
