-module(leveilleur_maintenance).

-include("leveilleur.hrl").

-export([
    list_maintenance_windows/0,
    get_maintenance_window/1,
    create_maintenance_window/1,
    update_maintenance_window/2,
    delete_maintenance_window/1,
    active/2,
    active_window/3,
    scheduled/2,
    local_parts/2
]).

list_maintenance_windows() ->
    lists:sort(fun(A, B) -> scope_label(A) =< scope_label(B) end, leveilleur_store:all(maintenance_window)).

get_maintenance_window(Id) ->
    leveilleur_store:read(maintenance_window, Id).

create_maintenance_window(Input) ->
    attempt(fun() ->
        Window = validate(Input, #maintenance_window{id = leveilleur_util:id()}),
        ok = leveilleur_store:write(Window),
        ok = notify_change(),
        {ok, Window}
    end).

update_maintenance_window(Id, Input) ->
    attempt(fun() ->
        case get_maintenance_window(Id) of
            {ok, Existing} ->
                Window = validate(Input, Existing),
                ok = leveilleur_store:write(Window),
                ok = notify_change(),
                {ok, Window};
            {error, not_found} -> {error, not_found}
        end
    end).

delete_maintenance_window(Id) ->
    case get_maintenance_window(Id) of
        {ok, _} ->
            ok = leveilleur_store:delete(maintenance_window, Id),
            ok = notify_change(),
            ok;
        {error, not_found} -> {error, not_found}
    end.

active(Monitor, NowMs) ->
    lists:any(fun(Window) -> active_window(Window, Monitor, NowMs) end, list_maintenance_windows()).

active_window(Window, Monitor, NowMs) ->
    scope_matches(Window, Monitor) andalso scheduled(Window, NowMs).

scheduled(#maintenance_window{weekdays = Weekdays, start_minute = Start, end_minute = End, timezone = Timezone}, NowMs) ->
    {Weekday, Minute} = local_parts(NowMs, Timezone),
    lists:member(Weekday, Weekdays) andalso in_window(Minute, Start, End).

local_parts(TimeMs, <<"UTC">>) ->
    {{Year, Month, Day}, {Hour, Minute, _}} = calendar:system_time_to_universal_time(TimeMs div 1000, second),
    {calendar:day_of_the_week(Year, Month, Day), Hour * 60 + Minute};
local_parts(TimeMs, Timezone) ->
    Key = {maintenance_local, Timezone, TimeMs div 60000},
    case persistent_term:get(Key, undefined) of
        undefined ->
            Seconds = TimeMs div 1000,
            Command = "TZ='" ++ binary_to_list(Timezone) ++ "' date -d @" ++ integer_to_list(Seconds) ++ " '+%u %H %M'",
            [Weekday, Hour, Minute] = string:tokens(string:trim(os:cmd(Command)), " "),
            Parts = {list_to_integer(Weekday), list_to_integer(Hour) * 60 + list_to_integer(Minute)},
            persistent_term:put(Key, Parts),
            Parts;
        Parts -> Parts
    end.

in_window(Minute, Start, End) when Start < End -> Minute >= Start andalso Minute < End;
in_window(Minute, Start, End) when Start > End -> Minute >= Start orelse Minute < End;
in_window(_, _, _) -> false.

scope_matches(#maintenance_window{monitor_id = Id}, #monitor{id = Id}) when is_binary(Id) -> true;
scope_matches(#maintenance_window{project_slug = Slug}, #monitor{project_slug = Slug}) when is_binary(Slug) -> true;
scope_matches(_, _) -> false.

validate(Input, Existing) ->
    {MonitorId, ProjectSlug} = target(Input, Existing),
    Window = #maintenance_window{
        id = Existing#maintenance_window.id,
        monitor_id = MonitorId,
        project_slug = ProjectSlug,
        weekdays = weekdays(leveilleur_util:get(weekdays, Input, Existing#maintenance_window.weekdays)),
        start_minute = minute(start_minute, Input, Existing#maintenance_window.start_minute),
        end_minute = minute(end_minute, Input, Existing#maintenance_window.end_minute),
        timezone = timezone(leveilleur_util:get(timezone, Input, Existing#maintenance_window.timezone))
    },
    case Window#maintenance_window.start_minute =:= Window#maintenance_window.end_minute of
        true -> invalid(<<"end_minute">>, <<"start and end must differ">>);
        false -> Window
    end.

target(Input, Existing) ->
    Target = leveilleur_util:get(target, Input, default_target(Existing)),
    case Target of
        <<"monitor:", Id/binary>> ->
            case leveilleur_store:read(monitor, Id) of
                {ok, _} -> {Id, undefined};
                {error, not_found} -> invalid(<<"target">>, <<"monitor does not exist">>)
            end;
        <<"project:", Slug/binary>> ->
            case leveilleur_store:read(project, Slug) of
                {ok, _} -> {undefined, Slug};
                {error, not_found} -> invalid(<<"target">>, <<"project does not exist">>)
            end;
        _ -> invalid(<<"target">>, <<"choose a monitor or project">>)
    end.

default_target(#maintenance_window{monitor_id = Id}) when is_binary(Id) -> <<"monitor:", Id/binary>>;
default_target(#maintenance_window{project_slug = Slug}) when is_binary(Slug) -> <<"project:", Slug/binary>>;
default_target(_) -> undefined.

weekdays(Value) when is_list(Value) ->
    Unique = lists:usort(Value),
    case Unique =/= [] andalso lists:all(fun(Day) -> is_integer(Day) andalso Day >= 1 andalso Day =< 7 end, Unique) of
        true -> Unique;
        false -> invalid(<<"weekdays">>, <<"choose at least one weekday">>)
    end;
weekdays(_) -> invalid(<<"weekdays">>, <<"must be a list of weekday numbers">>).

minute(Key, Input, Default) ->
    Value = leveilleur_util:get(Key, Input, Default),
    case is_integer(Value) andalso Value >= 0 andalso Value < 1440 of
        true -> Value;
        false -> invalid(leveilleur_util:binary(Key), <<"must be between 0 and 1439">>)
    end.

timezone(Value) when is_binary(Value) ->
    case re:run(Value, <<"^[A-Za-z0-9_+/-]+$">>, [{capture, none}]) of
        match ->
            try local_parts(0, Value) of
                _ -> Value
            catch
                _:_ -> invalid(<<"timezone">>, <<"unknown IANA timezone">>)
            end;
        nomatch -> invalid(<<"timezone">>, <<"use an IANA timezone such as Europe/Paris">>)
    end;
timezone(_) -> invalid(<<"timezone">>, <<"must be a string">>).

invalid(Field, Message) -> erlang:throw({invalid, Field, Message}).

attempt(Fun) ->
    try
        Fun()
    catch
        throw:{invalid, Field, Message} -> {error, {invalid, Field, Message}}
    end.

notify_change() ->
    leveilleur_scheduler:sync(),
    arizona_pubsub:broadcast(leveilleur_config, config_changed),
    ok.

scope_label(#maintenance_window{monitor_id = Id}) when is_binary(Id) -> Id;
scope_label(#maintenance_window{project_slug = Slug}) -> Slug.
