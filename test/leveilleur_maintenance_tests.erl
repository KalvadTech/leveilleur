-module(leveilleur_maintenance_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

maintenance_schedule_test_() ->
    [
        {"window boundaries and weekdays", fun boundaries/0},
        {"overnight window", fun overnight/0},
        {"monitor and project scopes", fun scopes/0},
        {"IANA timezone handles DST", fun daylight_saving/0}
    ].

boundaries() ->
    Window = window([1], 600, 840),
    ?assertEqual(true, leveilleur_maintenance:scheduled(Window, at(2026, 12, 7, 10, 0))),
    ?assertEqual(true, leveilleur_maintenance:scheduled(Window, at(2026, 12, 7, 13, 59))),
    ?assertEqual(false, leveilleur_maintenance:scheduled(Window, at(2026, 12, 7, 14, 0))),
    ?assertEqual(false, leveilleur_maintenance:scheduled(Window, at(2026, 12, 8, 12, 0))).

overnight() ->
    Window = window([1, 2, 3, 4, 5, 6, 7], 1320, 360),
    ?assertEqual(true, leveilleur_maintenance:scheduled(Window, at(2026, 12, 7, 23, 0))),
    ?assertEqual(true, leveilleur_maintenance:scheduled(Window, at(2026, 12, 8, 5, 59))),
    ?assertEqual(false, leveilleur_maintenance:scheduled(Window, at(2026, 12, 7, 12, 0))).

scopes() ->
    Window = #maintenance_window{
        id = <<"window-1">>,
        monitor_id = <<"api">>,
        project_slug = undefined,
        weekdays = [1],
        start_minute = 0,
        end_minute = 1439,
        timezone = <<"UTC">>
    },
    Api = #monitor{id = <<"api">>, project_slug = <<"default">>},
    Other = #monitor{id = <<"other">>, project_slug = <<"default">>},
    ?assertEqual(true, leveilleur_maintenance:active_window(Window, Api, at(2026, 12, 7, 12, 0))),
    ?assertEqual(
        false, leveilleur_maintenance:active_window(Window, Other, at(2026, 12, 7, 12, 0))
    ),
    ProjectWindow = Window#maintenance_window{monitor_id = undefined, project_slug = <<"default">>},
    ?assertEqual(
        true, leveilleur_maintenance:active_window(ProjectWindow, Other, at(2026, 12, 7, 12, 0))
    ).

daylight_saving() ->
    ?assertEqual(
        {3, 840}, leveilleur_maintenance:local_parts(at(2026, 7, 1, 12, 0), <<"Europe/Paris">>)
    ),
    ?assertEqual(
        {2, 780}, leveilleur_maintenance:local_parts(at(2026, 12, 1, 12, 0), <<"Europe/Paris">>)
    ),
    ?assertEqual({2, 720}, leveilleur_maintenance:local_parts(at(2026, 12, 1, 12, 0), <<"UTC">>)).

window(Weekdays, Start, End) ->
    #maintenance_window{
        id = <<"window-1">>,
        monitor_id = <<"api">>,
        project_slug = undefined,
        weekdays = Weekdays,
        start_minute = Start,
        end_minute = End,
        timezone = <<"UTC">>
    }.

at(Year, Month, Day, Hour, Minute) ->
    Gregorian = calendar:datetime_to_gregorian_seconds({{Year, Month, Day}, {Hour, Minute, 0}}),
    UnixEpoch = calendar:datetime_to_gregorian_seconds({{1970, 1, 1}, {0, 0, 0}}),
    (Gregorian - UnixEpoch) * 1000.
