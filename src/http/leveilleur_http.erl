-module(leveilleur_http).

-export([start_link/0, stop/0]).

start_link() ->
    Dispatch = cowboy_router:compile([{'_', [
        {"/healthz", leveilleur_health_handler, []},
        {"/badges/projects/:id", leveilleur_badge_handler, #{kind => project}},
        {"/badges/monitors/:id", leveilleur_badge_handler, #{kind => monitor}},
        {"/admin", leveilleur_admin_redirect_handler, []},
        {"/api/v1/[...]", leveilleur_api_handler, []},
        {"/welcome", leveilleur_auth_handler, []},
        {"/setup", leveilleur_auth_handler, []},
        {"/setup/local", leveilleur_auth_handler, []},
        {"/login", leveilleur_auth_handler, []},
        {"/logout", leveilleur_auth_handler, []},
        {"/auth/oidc/[...]", leveilleur_auth_handler, []},
        {"/static/[...]", cowboy_static, {priv_dir, leveilleur, "static"}},
        {"/[...]", leveilleur_not_found_handler, []}
    ]}]),
    ProtocolOptions = #{
        stream_handlers => [leveilleur_access_log_stream, cowboy_stream_h],
        middlewares => [leveilleur_access_middleware, arizona_cowboy_middleware, cowboy_router, cowboy_handler],
        env => #{dispatch => Dispatch},
        enable_connect_protocol => true
    },
    case cowboy:start_clear(leveilleur_http, [{port, leveilleur_util:port()}], ProtocolOptions) of
        {ok, _Pid} = Ok ->
            ok = arizona_cowboy_server:mount(leveilleur_http, #{routes => arizona_routes()}),
            ok = leveilleur_oidc:reload(),
            Ok;
        {error, Reason} -> {error, Reason}
    end.

stop() ->
    _ = cowboy:stop_listener(leveilleur_http),
    _ = arizona_cowboy_server:unmount(leveilleur_http),
    wait_for_port(leveilleur_util:port(), 100).

wait_for_port(_Port, 0) -> {error, listener_stop_timeout};
wait_for_port(Port, Attempts) ->
    case gen_tcp:listen(Port, [{reuseaddr, true}]) of
        {ok, Socket} ->
            ok = gen_tcp:close(Socket),
            ok;
        {error, eaddrinuse} ->
            timer:sleep(20),
            wait_for_port(Port, Attempts - 1);
        {error, Reason} -> {error, Reason}
    end.

arizona_routes() ->
    Extract = arizona_middleware:extract([path_bindings, params, cookies]),
    Layout = [{leveilleur_layout, render}],
    [
        {live, <<"/">>, leveilleur_wallboard_view, #{
            layouts => Layout,
            bindings => #{id => <<"wallboard">>, title => <<"Le Veilleur">>},
            middlewares => [Extract]
        }},
        {live, <<"/status/:slug">>, leveilleur_status_view, #{
            layouts => Layout,
            bindings => #{id => <<"status">>, title => <<"Status - Le Veilleur">>},
            middlewares => [Extract]
        }},
        {live, <<"/admin/monitors">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-monitors">>, title => <<"Monitors - Le Veilleur">>, tab => monitors},
            middlewares => [Extract]
        }},
        {live, <<"/admin/projects">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-projects">>, title => <<"Projects - Le Veilleur">>, tab => projects},
            middlewares => [Extract]
        }},
        {live, <<"/admin/alert-channels">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-channels">>, title => <<"Alert Channels - Le Veilleur">>, tab => channels},
            middlewares => [Extract]
        }},
        {live, <<"/admin/maintenance">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-maintenance">>, title => <<"Maintenance - Le Veilleur">>, tab => maintenance},
            middlewares => [Extract]
        }},
        {live, <<"/admin/announcements">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-announcements">>, title => <<"Announcements - Le Veilleur">>, tab => announcements},
            middlewares => [Extract]
        }},
        {live, <<"/admin/settings">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-settings">>, title => <<"Settings - Le Veilleur">>, tab => settings},
            middlewares => [Extract]
        }},
        {live, <<"/admin/monitors/new">>, leveilleur_monitor_form_view, #{
            layouts => Layout,
            bindings => #{id => <<"monitor-new">>, title => <<"New Monitor - Le Veilleur">>},
            middlewares => [Extract]
        }},
        {live, <<"/admin/monitors/:id/edit">>, leveilleur_monitor_form_view, #{
            layouts => Layout,
            bindings => #{id => <<"monitor-edit">>, title => <<"Edit Monitor - Le Veilleur">>},
            middlewares => [Extract]
        }},
        {live, <<"/monitors/:id">>, leveilleur_monitor_details_view, #{
            layouts => Layout,
            bindings => #{id => <<"monitor-details">>, title => <<"Monitor Details - Le Veilleur">>},
            middlewares => [Extract]
        }},
        {mcp, <<"/mcp">>, leveilleur_mcp, #{
            auth => {leveilleur_mcp, authorize},
            allow_remote_access => true,
            sessions => false,
            max_sessions => 100
        }},
        {ws, <<"/ws">>, #{}},
        {asset, <<"/assets">>, {priv_dir, arizona, "static/assets/js"}}
    ].
