-module(leveilleur_http).
-behaviour(gen_server).

-export([start_link/0, stop/0, start_listener/4, stop_listener/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

%% Roadrunner registers a listener under its name, and this server has ?MODULE.
-define(LISTENER, leveilleur_http_listener).
-define(DRAIN_MS, 2000).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

init([]) ->
    process_flag(trap_exit, true),
    case start_listener(?LISTENER, leveilleur_util:port(), routes(), arizona_routes()) of
        {ok, _Pid} ->
            try
                ok = leveilleur_oidc:reload(),
                {ok, #{}}
            catch
                Class:Reason ->
                    ok = stop_listener(?LISTENER),
                    {stop, {listener_init, Class, Reason}}
            end;
        {error, Reason} -> {stop, Reason}
    end.

%% The last route takes every other request: Roadrunner answers a path or a
%% method without a route before any middleware, so it would not be logged.
%% With manual body reads each handler keeps its own size limit.
start_listener(Name, Port, Routes, ArizonaRoutes) ->
    BuildOpts = arizona_route:build_opts(
        ArizonaRoutes, #{error_template => {leveilleur_error_page, live_error}}
    ),
    ok = arizona_roadrunner_router:compile_routes(ArizonaRoutes, BuildOpts, Name),
    AllRoutes = Routes ++ arizona_roadrunner_router:routes(ArizonaRoutes, BuildOpts),
    Table = roadrunner_router:compile(AllRoutes, []),
    Fallback = {<<"/*path">>, leveilleur_not_found_handler, Table},
    Result = roadrunner:start_listener(Name, #{
        port => Port,
        protocols => [http1, http2],
        body_buffering => manual,
        middlewares => [leveilleur_access_log],
        routes => AllRoutes ++ [Fallback]
    }),
    case Result of
        {ok, _Pid} -> ok;
        {error, _Reason} -> arizona_roadrunner_router:forget_routes(Name)
    end,
    Result.

%% The drain closes live pages with a code that makes the client reconnect.
stop_listener(Name) ->
    case whereis(Name) of
        undefined -> ok;
        _Pid ->
            _ = roadrunner_listener:drain(Name, ?DRAIN_MS),
            _ = roadrunner:stop_listener(Name),
            arizona_roadrunner_router:forget_routes(Name)
    end.

handle_call(_Request, _From, State) -> {reply, ok, State}.
handle_cast(_Request, State) -> {noreply, State}.
handle_info(_Info, State) -> {noreply, State}.

terminate(_Reason, _State) ->
    _ = stop(),
    ok.

stop() ->
    ok = stop_listener(?LISTENER),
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

routes() ->
    [
        {<<"/healthz">>, leveilleur_health_handler},
        {<<"/badges/projects/:id">>, leveilleur_badge_handler, #{kind => project}},
        {<<"/badges/monitors/:id">>, leveilleur_badge_handler, #{kind => monitor}},
        {<<"/admin">>, leveilleur_admin_redirect_handler},
        {<<"/api/v1/*path">>, leveilleur_api_handler},
        {<<"/welcome">>, leveilleur_auth_handler},
        {<<"/setup">>, leveilleur_auth_handler},
        {<<"/setup/local">>, leveilleur_auth_handler},
        {<<"/login">>, leveilleur_auth_handler},
        {<<"/logout">>, leveilleur_auth_handler},
        {<<"/auth/oidc/*path">>, leveilleur_auth_handler}
        | static_routes(leveilleur_util:asset_version())
    ].

%% Asset URLs carry the build version, so files under the current version
%% are cached for good. Any other version (an old node during a rollout or
%% "dev") must be checked again each time.
static_routes(<<"dev">>) ->
    [static_route(<<":version">>, <<"no-cache">>)];
static_routes(Version) ->
    [static_route(Version, <<"public, max-age=31536000, immutable">>) | static_routes(<<"dev">>)].

static_route(Version, CacheControl) ->
    {<<"/static/", Version/binary, "/*path">>, roadrunner_static, #{
        dir => {priv, leveilleur, <<"static">>}, cache_control => CacheControl
    }}.

arizona_routes() ->
    Extract = arizona_middleware:extract([path_bindings, params, cookies]),
    Layout = [{leveilleur_layout, render}],
    [
        {live, <<"/">>, leveilleur_wallboard_view, #{
            layouts => Layout,
            bindings => #{id => <<"wallboard">>, title => <<"Le Veilleur">>},
            middlewares => [{leveilleur_access_middleware, live_wallboard}, Extract]
        }},
        {live, <<"/status/:slug">>, leveilleur_status_view, #{
            layouts => Layout,
            bindings => #{id => <<"status">>, title => <<"Status - Le Veilleur">>},
            middlewares => [{leveilleur_access_middleware, live_status}, Extract]
        }},
        {live, <<"/admin/monitors">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-monitors">>, title => <<"Monitors - Le Veilleur">>, tab => monitors},
            middlewares => [{leveilleur_access_middleware, live_admin}, Extract]
        }},
        {live, <<"/admin/projects">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-projects">>, title => <<"Projects - Le Veilleur">>, tab => projects},
            middlewares => [{leveilleur_access_middleware, live_admin}, Extract]
        }},
        {live, <<"/admin/alert-channels">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-channels">>, title => <<"Alert Channels - Le Veilleur">>, tab => channels},
            middlewares => [{leveilleur_access_middleware, live_admin}, Extract]
        }},
        {live, <<"/admin/settings">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-settings">>, title => <<"Settings - Le Veilleur">>, tab => settings},
            middlewares => [{leveilleur_access_middleware, live_admin}, Extract]
        }},
        {live, <<"/admin/backups">>, leveilleur_admin_view, #{
            layouts => Layout,
            bindings => #{id => <<"admin-backups">>, title => <<"Backups - Le Veilleur">>, tab => backups},
            middlewares => [{leveilleur_access_middleware, live_admin}, Extract]
        }},
        {live, <<"/admin/monitors/new">>, leveilleur_monitor_form_view, #{
            layouts => Layout,
            bindings => #{id => <<"monitor-new">>, title => <<"New Monitor - Le Veilleur">>},
            middlewares => [{leveilleur_access_middleware, live_admin}, Extract]
        }},
        {live, <<"/admin/monitors/:id/edit">>, leveilleur_monitor_form_view, #{
            layouts => Layout,
            bindings => #{id => <<"monitor-edit">>, title => <<"Edit Monitor - Le Veilleur">>},
            middlewares => [{leveilleur_access_middleware, live_admin}, Extract]
        }},
        {live, <<"/monitors/:id">>, leveilleur_monitor_details_view, #{
            layouts => Layout,
            bindings => #{id => <<"monitor-details">>, title => <<"Monitor Details - Le Veilleur">>},
            middlewares => [{leveilleur_access_middleware, live_wallboard}, Extract]
        }},
        {mcp, <<"/mcp">>, leveilleur_mcp, #{
            auth => {leveilleur_mcp, authorize},
            allow_remote_access => true,
            sessions => false,
            max_sessions => 100
        }},
        {ws, <<"/ws">>, #{}},
        {asset, <<"/assets">>, {priv_dir, arizona, "static/assets/js"}, #{cache_control => <<"no-cache">>}}
    ].
