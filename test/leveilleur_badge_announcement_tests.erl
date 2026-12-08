-module(leveilleur_badge_announcement_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

badge_announcement_test_() ->
    {setup, fun setup/0, fun cleanup/1,
        {inorder, [
            {"badges and incident history", fun badges_and_history/0},
            {"announcement validation", fun announcement_validation/0},
            {"badge and announcement templates", fun templates/0}
        ]}}.

badges_and_history() ->
    Now = erlang:system_time(millisecond),
    ok = mnesia:dirty_write(#project{slug = <<"public">>, name = <<"Public">>, public = true}),
    ok = mnesia:dirty_write(#project{slug = <<"private">>, name = <<"Private">>, public = false}),
    ok = mnesia:dirty_write(#monitor{
        id = <<"web">>,
        project_slug = <<"public">>,
        name = <<"Public web">>,
        type = tcp,
        config = #{host => <<"127.0.0.1">>, port => 8080}
    }),
    ok = mnesia:dirty_write(#monitor{
        id = <<"hidden">>,
        project_slug = <<"public">>,
        name = <<"Hidden">>,
        type = tcp,
        config = #{host => <<"127.0.0.1">>, port => 8080},
        show_on_status_page = false
    }),
    ok = mnesia:dirty_write(#monitor_status{
        monitor_id = <<"web">>, status = up, latency_ms = 12, reason = <<"ok">>
    }),
    ok = mnesia:dirty_write(#check_result{
        key = {<<"web">>, Now - 2000}, status = up, latency_ms = 10, reason = <<"ok">>
    }),
    ok = mnesia:dirty_write(#check_result{
        key = {<<"web">>, Now - 1000}, status = down, latency_ms = 11, reason = <<"failed">>
    }),
    ok = mnesia:dirty_write(#announcement{
        id = <<"active">>,
        title = <<"Planned maintenance">>,
        body = <<"Global notice">>,
        severity = warn,
        starts_at = Now - 10000,
        created_at = Now - 10000
    }),
    ok = mnesia:dirty_write(#announcement{
        id = <<"ended">>,
        project_slug = <<"public">>,
        title = <<"Database outage">>,
        body = <<"Resolved">>,
        severity = down,
        starts_at = Now - 10800000,
        ends_at = Now - 3600000,
        created_at = Now - 10800000
    }),
    ok = mnesia:dirty_write(#announcement{
        id = <<"future">>,
        project_slug = <<"public">>,
        title = <<"Future notice">>,
        starts_at = Now + 3600000,
        created_at = Now
    }),
    ?assertEqual([<<"Planned maintenance">>], [
        maps:get(<<"title">>, A)
     || A <- leveilleur_announcements:active(<<"public">>, Now)
    ]),
    History = leveilleur_announcements:incident_history(<<"public">>, 7),
    ?assertEqual([<<"Public web">>, <<"Database outage">>], [
        maps:get(<<"title">>, I)
     || I <- History
    ]),
    {ok, true, Health} = leveilleur_badges:project(<<"public">>, status),
    ?assertEqual(<<"operational">>, maps:get(value, Health)),
    {ok, true, Uptime} = leveilleur_badges:project(<<"public">>, uptime),
    ?assertEqual(<<"50.0%">>, maps:get(value, Uptime)),
    {ok, true, MonitorBadge} = leveilleur_badges:monitor(<<"web">>, uptime),
    ?assertEqual(<<"50.0%">>, maps:get(value, MonitorBadge)),
    {ok, false, _} = leveilleur_badges:project(<<"private">>, status),
    {ok, false, _} = leveilleur_badges:monitor(<<"hidden">>, status).

announcement_validation() ->
    Input = #{
        <<"project_slug">> => <<"public">>,
        <<"title">> => <<"Deployment">>,
        <<"body">> => <<"A short notice">>,
        <<"severity">> => <<"info">>,
        <<"starts_at">> => <<"2026-12-08T12:00">>,
        <<"ends_at">> => <<"2026-12-08T13:00:00Z">>
    },
    {ok, Announcement} = leveilleur_announcements:create_announcement(Input),
    ?assertEqual(3600000, Announcement#announcement.ends_at - Announcement#announcement.starts_at),
    {ok, Updated} = leveilleur_announcements:update_announcement(Announcement#announcement.id, #{
        <<"ends_at">> => <<>>
    }),
    ?assertEqual(undefined, Updated#announcement.ends_at),
    ?assertMatch(
        {error, {invalid, <<"ends_at">>, _}},
        leveilleur_announcements:update_announcement(
            Announcement#announcement.id,
            #{<<"ends_at">> => Announcement#announcement.starts_at - 1}
        )
    ),
    ?assertMatch(
        {error, {invalid, <<"title">>, _}},
        leveilleur_announcements:update_announcement(
            Announcement#announcement.id,
            #{<<"title">> => 42}
        )
    ),
    ok = leveilleur_announcements:delete_announcement(Announcement#announcement.id),
    ?assertEqual(
        {error, not_found}, leveilleur_announcements:get_announcement(Announcement#announcement.id)
    ).

templates() ->
    Svg = leveilleur_badges:render(#{
        label => <<"R&D <status>">>, value => <<"operational">>, color => <<"#78b89d">>
    }),
    ?assertNotEqual(nomatch, binary:match(Svg, <<"R&amp;D &lt;status&gt;">>)),
    ?assertEqual(nomatch, binary:match(Svg, <<"R&D <status>">>)),
    Announcement = #announcement{
        id = <<"editor">>,
        project_slug = <<"public">>,
        title = <<"Deployment">>,
        body = <<"Notice">>,
        starts_at = 1796740800000,
        created_at = 1796740800000
    },
    Admin = render(leveilleur_admin_announcements, announcements, #{
        announcements => [Announcement],
        projects => [#project{slug = <<"public">>, name = <<"Public">>}],
        form => #{starts_at => 1796740800000},
        editing => undefined
    }),
    assert_contains(Admin, [
        <<"id=\"announcement-form\"">>,
        <<"id=\"announcement-title\"">>,
        <<"id=\"announcement-starts\"">>,
        <<"id=\"announcement-ends\"">>,
        <<"Deployment">>
    ]),
    Public = render(leveilleur_status_view, status_content, #{
        project => {ok, #project{slug = <<"public">>, name = <<"Public">>}},
        monitors => leveilleur_ui:stream([]),
        mode => grid,
        updated_at => <<"2026-12-08T12:00:00Z">>,
        announcements => [leveilleur_dto:announcement(Announcement)],
        incidents => []
    }),
    assert_contains(Public, [
        <<"Current announcements">>,
        <<"Incident history">>,
        <<"Deployment">>,
        <<"No incidents in the last 7 days.">>
    ]).

render(Module, Function, Bindings) ->
    Template = apply(Module, Function, [Bindings]),
    iolist_to_binary(arizona_render:render_to_iolist(Template)).

assert_contains(Html, Needles) ->
    lists:foreach(
        fun(Needle) ->
            case binary:match(Html, Needle) of
                nomatch -> erlang:error({missing, Needle});
                _ -> ok
            end
        end,
        Needles
    ).

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-badges-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    PreviousDataDir = os:getenv("DATA_DIR"),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    true = os:putenv("DATA_DIR", Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    Tables = [
        {project, set, record_info(fields, project)},
        {monitor, set, record_info(fields, monitor)},
        {monitor_status, set, record_info(fields, monitor_status)},
        {check_result, ordered_set, record_info(fields, check_result)},
        {announcement, set, record_info(fields, announcement)}
    ],
    lists:foreach(
        fun({Table, Type, Attributes}) ->
            {atomic, ok} = mnesia:create_table(Table, [
                {attributes, Attributes},
                {ram_copies, [node()]},
                {type, Type}
            ])
        end,
        Tables
    ),
    ok = mnesia:wait_for_tables([Table || {Table, _, _} <- Tables], 5000),
    {PreviousDir, PreviousDataDir, Dir}.

cleanup({PreviousDir, PreviousDataDir, Dir}) ->
    _ = application:stop(mnesia),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    case PreviousDataDir of
        false -> os:unsetenv("DATA_DIR");
        _ -> os:putenv("DATA_DIR", PreviousDataDir)
    end,
    _ = file:del_dir_r(Dir),
    ok.
