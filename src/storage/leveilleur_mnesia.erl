-module(leveilleur_mnesia).
-behaviour(gen_server).

-include("leveilleur.hrl").

-define(TABLES, [
    {settings, set, record_info(fields, settings)},
    {project, set, record_info(fields, project)},
    {monitor, set, record_info(fields, monitor)},
    {check_result, ordered_set, record_info(fields, check_result)},
    {daily_stats, ordered_set, record_info(fields, daily_stats)},
    {monitor_status, set, record_info(fields, monitor_status)},
    {alert_channel, set, record_info(fields, alert_channel)},
    {alert_rule, set, record_info(fields, alert_rule)},
    {alert_state, set, record_info(fields, alert_state)},
    {api_key, set, record_info(fields, api_key)},
    {user, set, record_info(fields, user)},
    {local_user, set, record_info(fields, local_user)},
    {login_attempt, set, record_info(fields, login_attempt)},
    {session, set, record_info(fields, session)},
    {oidc_request, set, record_info(fields, oidc_request)}
]).

-export([
    start_link/0,
    init/1,
    handle_call/3,
    handle_cast/2,
    handle_info/2,
    healthy/0,
    all/1,
    read/2,
    write/1,
    delete/2,
    transaction/1,
    setting/2,
    put_setting/2
]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

init([]) ->
    process_flag(trap_exit, true),
    ok = initialize_mnesia(),
    ok = create_tables(),
    ok = mnesia:wait_for_tables([Table || {Table, _, _} <- ?TABLES], 20000),
    ok = upgrade_tables(),
    ok = create_indexes(),
    ok = leveilleur_daily_stats:backfill(),
    ok = defaults(),
    ok = maybe_bootstrap(),
    {ok, #{}}.

handle_call(_Request, _From, State) -> {reply, ok, State}.
handle_cast(_Request, State) -> {noreply, State}.
handle_info(_Info, State) -> {noreply, State}.

healthy() ->
    Running = mnesia:system_info(is_running) =:= yes,
    Tables = lists:all(
        fun({Table, _, _}) -> lists:member(Table, mnesia:system_info(tables)) end,
        ?TABLES
    ),
    Running andalso Tables.

all(Table) ->
    mnesia:dirty_match_object(mnesia:table_info(Table, wild_pattern)).

read(Table, Key) ->
    case mnesia:dirty_read(Table, Key) of
        [Record] -> {ok, Record};
        [] -> {error, not_found}
    end.

write(Record) ->
    transaction(fun() -> mnesia:write(Record) end).

delete(Table, Key) ->
    transaction(fun() -> mnesia:delete(Table, Key, write) end).

transaction(Fun) ->
    case mnesia:transaction(Fun) of
        {atomic, ok} -> ok;
        {atomic, Result} -> {ok, Result};
        {aborted, Reason} -> {error, Reason}
    end.

setting(Key, Default) ->
    case read(settings, Key) of
        {ok, #settings{value = Value}} -> Value;
        {error, not_found} -> Default
    end.

put_setting(Key, Value) ->
    write(#settings{key = Key, value = Value}).

initialize_mnesia() ->
    MnesiaDir = application:get_env(mnesia, dir, filename:join(leveilleur_util:data_dir(), "mnesia")),
    ok = filelib:ensure_path(MnesiaDir),
    case mnesia:create_schema([node()]) of
        ok -> ok;
        {error, {_, {already_exists, _}}} -> ok;
        {error, {_, {already_exists, _, _}}} -> ok;
        {error, Reason} -> erlang:error({mnesia_schema, Reason})
    end,
    {ok, _} = application:ensure_all_started(mnesia),
    ok.

create_tables() ->
    lists:foreach(fun({Table, Type, Attributes}) ->
        Options = [
            {attributes, Attributes},
            {disc_copies, [node()]},
            {type, Type}
        ],
        case mnesia:create_table(Table, Options) of
            {atomic, ok} -> ok;
            {aborted, {already_exists, Table}} -> ok;
            {aborted, Reason} -> erlang:error({mnesia_table, Table, Reason})
        end
    end, ?TABLES).

%% Extends stored records after new fields are added to a record
%% definition. Only trailing fields are supported.
upgrade_tables() ->
    lists:foreach(fun({Table, _, Attributes}) ->
        case mnesia:table_info(Table, attributes) of
            Attributes -> ok;
            OldAttributes ->
                {atomic, ok} = mnesia:transform_table(
                    Table,
                    fun(Record) -> extend_record(Record, OldAttributes, Attributes) end,
                    Attributes
                ),
                ok
        end
    end, ?TABLES).

extend_record(Record, OldAttributes, Attributes) ->
    Added = length(Attributes) - length(OldAttributes),
    case Added > 0 of
        true ->
            Values = tl(tuple_to_list(Record)) ++ lists:duplicate(Added, undefined),
            list_to_tuple([element(1, Record) | Values]);
        false -> erlang:error({record_upgrade_unsupported, element(1, Record)})
    end.

create_indexes() ->
    lists:foreach(fun({Table, Field}) ->
        case mnesia:add_table_index(Table, Field) of
            {atomic, ok} -> ok;
            {aborted, {already_exists, Table, _}} -> ok;
            {aborted, Reason} -> erlang:error({mnesia_index, Table, Field, Reason})
        end
    end, [{alert_rule, monitor_id}, {alert_rule, channel_id}]).

defaults() ->
    ok = put_default(retention_hours, 24),
    ok = put_default(history_retention_days, 365),
    ok = upgrade_retention(),
    ok = put_default(wallboard_public, false),
    ok = put_default(public_url, default_public_url()),
    ok = put_default(sentry, default_sentry()),
    ok = clear_legacy_sentry_release(),
    case read(project, <<"default">>) of
        {ok, _} -> ok;
        {error, not_found} ->
            ok = write(#project{slug = <<"default">>, name = <<"Default">>, public = false}),
            ok
    end.

default_public_url() ->
    Value = leveilleur_util:binary(os:getenv("PUBLIC_URL", "")),
    leveilleur_validate:public_url(Value).

default_sentry() ->
    #{
        dsn => leveilleur_util:binary(os:getenv("SENTRY_DSN", "")),
        environment => leveilleur_util:binary(os:getenv("SENTRY_ENVIRONMENT", "production")),
        release => leveilleur_util:binary(os:getenv("SENTRY_RELEASE", "")),
        enabled => true
    }.

%% Older releases allowed less than 24 hours of results, and 0 days to keep the
%% Parquet history forever.
upgrade_retention() ->
    ok = put_setting(retention_hours, max(24, setting(retention_hours, 24))),
    case setting(history_retention_days, 365) of
        0 -> put_setting(history_retention_days, 365);
        _ -> ok
    end.

%% Older releases stored their own version as the Sentry release, so it went
%% stale after an upgrade. An empty release now follows the running version.
clear_legacy_sentry_release() ->
    case setting(sentry, #{}) of
        #{release := <<"leveilleur@0.1.0">>} = Sentry -> put_setting(sentry, Sentry#{release => <<>>});
        _ -> ok
    end.

put_default(Key, Value) ->
    case read(settings, Key) of
        {ok, _} -> ok;
        {error, not_found} -> put_setting(Key, Value)
    end.

maybe_bootstrap() ->
    case {leveilleur_credentials:user_count(), read(settings, bootstrap_hash)} of
        {0, {error, not_found}} ->
            {ok, Token} = leveilleur_credentials:init_oidc(),
            io:format(standard_io, "~nLe Veilleur one-time bootstrap token: ~s~nUse it at /welcome to register the first local administrator.~n~n", [Token]),
            ok;
        _ -> ok
    end.
