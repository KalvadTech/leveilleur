-module(leveilleur_badge_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

badge_test_() ->
    {setup, fun setup/0, fun cleanup/1,
        {inorder, [
            {"badges expose only public data without credentials", fun badges/0},
            {"badge SVG escapes dynamic text", fun badge_template/0}
        ]}}.

badges() ->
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
    {ok, true, Health} = leveilleur_badges:project(<<"public">>, status),
    ?assertEqual(<<"operational">>, maps:get(value, Health)),
    {ok, true, Uptime} = leveilleur_badges:project(<<"public">>, uptime),
    ?assertEqual(<<"50.0%">>, maps:get(value, Uptime)),
    {ok, true, MonitorBadge} = leveilleur_badges:monitor(<<"web">>, uptime),
    ?assertEqual(<<"50.0%">>, maps:get(value, MonitorBadge)),
    {ok, false, _} = leveilleur_badges:project(<<"private">>, status),
    {ok, false, _} = leveilleur_badges:monitor(<<"hidden">>, status).

badge_template() ->
    Svg = leveilleur_badges:render(#{
        label => <<"R&D <status>">>, value => <<"operational">>, color => <<"#78b89d">>
    }),
    ?assertNotEqual(nomatch, binary:match(Svg, <<"R&amp;D &lt;status&gt;">>)),
    ?assertEqual(nomatch, binary:match(Svg, <<"R&D <status>">>)).

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-badges-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    Tables = [
        {project, set, record_info(fields, project)},
        {monitor, set, record_info(fields, monitor)},
        {monitor_status, set, record_info(fields, monitor_status)},
        {check_result, ordered_set, record_info(fields, check_result)},
        {settings, set, record_info(fields, settings)}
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
    {PreviousDir, Dir}.

cleanup({PreviousDir, Dir}) ->
    _ = application:stop(mnesia),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    _ = file:del_dir_r(Dir),
    ok.
