-module(leveilleur_live_health_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

live_health_test_() ->
    {setup, fun setup/0, fun cleanup/1, fun(#{monitor_id := MonitorId}) ->
        {inorder, [
            {"wallboard refreshes counts", fun() -> wallboard(MonitorId) end},
            {"admin refreshes counts", fun() -> admin(MonitorId) end},
            {"project status refreshes counts", fun() -> status(MonitorId) end},
            {"monitor details refresh counts", fun() -> details(MonitorId) end},
            {"monitor form refreshes counts", fun() -> monitor_form(MonitorId) end}
        ]}
    end}.

wallboard(MonitorId) ->
    set_down(MonitorId),
    Items = leveilleur_ui:items(),
    State = #{
        items => Items,
        monitors => leveilleur_ui:stream(Items),
        counts => #{down => 0, warn => 0, up => 1},
        projects => leveilleur_service:list_projects(),
        filter => all,
        project_filter => <<"all">>,
        search => <<>>,
        empty => false,
        filtered_empty => false
    },
    {Updated, #{}, []} = leveilleur_wallboard_view:handle_info(
        {check_result, MonitorId, down}, State
    ),
    assert_down(Updated).

admin(MonitorId) ->
    set_down(MonitorId),
    Items = leveilleur_ui:items(),
    State = #{
        monitors => leveilleur_ui:stream(Items),
        counts => #{down => 0, warn => 0, up => 1}
    },
    {Updated, #{}, []} = leveilleur_admin_view:handle_info({check_result, MonitorId, down}, State),
    assert_down(Updated).

status(MonitorId) ->
    set_down(MonitorId),
    State = #{
        slug => <<"default">>,
        monitors => leveilleur_ui:stream(leveilleur_ui:items(<<"default">>)),
        counts => #{down => 0, warn => 0, up => 1},
        updated_at => <<>>
    },
    {Updated, #{}, []} = leveilleur_status_view:handle_info({check_result, MonitorId, down}, State),
    assert_down(Updated).

details(MonitorId) ->
    set_down(MonitorId),
    State = #{
        monitor_id => MonitorId,
        details => leveilleur_ui:details(MonitorId),
        counts => #{down => 0, warn => 0, up => 1}
    },
    {Updated, #{}, []} = leveilleur_monitor_details_view:handle_info(
        {check_result, MonitorId, down}, State
    ),
    assert_down(Updated).

monitor_form(MonitorId) ->
    set_down(MonitorId),
    State = #{
        counts => #{down => 0, warn => 0, up => 1},
        form => #{name => <<"Unchanged">>}
    },
    {Updated, #{}, []} = leveilleur_monitor_form_view:handle_info(
        {check_result, MonitorId, down}, State
    ),
    assert_down(Updated),
    ?assertEqual(#{name => <<"Unchanged">>}, maps:get(form, Updated)).

assert_down(State) ->
    ?assertEqual(#{down => 1, warn => 0, up => 0}, maps:get(counts, State)).

set_down(MonitorId) ->
    ok = mnesia:dirty_write(#monitor_status{
        monitor_id = MonitorId,
        status = down,
        latency_ms = 12,
        reason = <<"test failure">>,
        metrics = #{},
        checked_at = 1
    }).

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-health-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    Tables = [
        {project, set, record_info(fields, project)},
        {monitor, set, record_info(fields, monitor)},
        {check_result, ordered_set, record_info(fields, check_result)},
        {monitor_status, set, record_info(fields, monitor_status)},
        {alert_channel, set, record_info(fields, alert_channel)},
        {alert_rule, set, record_info(fields, alert_rule)},
        {maintenance_window, set, record_info(fields, maintenance_window)},
        {announcement, set, record_info(fields, announcement)},
        {settings, set, record_info(fields, settings)},
        {api_key, set, record_info(fields, api_key)},
        {user, set, record_info(fields, user)}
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
    {atomic, ok} = mnesia:add_table_index(alert_rule, monitor_id),
    {atomic, ok} = mnesia:add_table_index(alert_rule, channel_id),
    ok = mnesia:wait_for_tables([Table || {Table, _, _} <- Tables], 5000),
    MonitorId = <<"pill-monitor">>,
    ok = mnesia:dirty_write(#project{slug = <<"default">>, name = <<"Default">>, public = true}),
    ok = mnesia:dirty_write(#monitor{
        id = MonitorId,
        project_slug = <<"default">>,
        name = <<"Pill">>,
        type = http,
        config = #{url => <<"http://example.com/health">>},
        enabled = true
    }),
    ok = mnesia:dirty_write(#monitor_status{
        monitor_id = MonitorId,
        status = up,
        latency_ms = 10,
        reason = <<"ok">>,
        metrics = #{},
        checked_at = 0
    }),
    #{previous_dir => PreviousDir, dir => Dir, monitor_id => MonitorId}.

cleanup(#{previous_dir := PreviousDir, dir := Dir}) ->
    _ = application:stop(mnesia),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    _ = file:del_dir_r(Dir),
    ok.
