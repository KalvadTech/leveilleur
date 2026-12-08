-module(leveilleur_announcements).

-include("leveilleur.hrl").

-export([
    list_announcements/0,
    get_announcement/1,
    create_announcement/1,
    update_announcement/2,
    delete_announcement/1,
    active/2,
    incident_history/2
]).

list_announcements() ->
    lists:sort(fun(A, B) -> A#announcement.starts_at >= B#announcement.starts_at end, leveilleur_store:all(announcement)).

get_announcement(Id) -> leveilleur_store:read(announcement, Id).

create_announcement(Input) ->
    attempt(fun() ->
        Now = erlang:system_time(millisecond),
        Announcement = validate(Input, #announcement{id = leveilleur_util:id(), starts_at = Now, created_at = Now}),
        ok = leveilleur_store:write(Announcement),
        ok = notify_change(),
        {ok, Announcement}
    end).

update_announcement(Id, Input) ->
    attempt(fun() ->
        case get_announcement(Id) of
            {ok, Existing} ->
                Announcement = validate(Input, Existing),
                ok = leveilleur_store:write(Announcement),
                ok = notify_change(),
                {ok, Announcement};
            {error, not_found} -> {error, not_found}
        end
    end).

delete_announcement(Id) ->
    case get_announcement(Id) of
        {ok, _} ->
            ok = leveilleur_store:delete(announcement, Id),
            ok = notify_change(),
            ok;
        {error, not_found} -> {error, not_found}
    end.

active(Slug, Now) ->
    [
        leveilleur_dto:announcement(Announcement)
     || Announcement <- list_announcements(),
        in_scope(Announcement, Slug),
        Announcement#announcement.starts_at =< Now,
        active_end(Announcement#announcement.ends_at, Now)
    ].

incident_history(Slug, Days) ->
    Now = erlang:system_time(millisecond),
    Since = Now - Days * 86400000,
    Announcements = [
        leveilleur_dto:announcement(Announcement)
     || Announcement <- list_announcements(),
        in_scope(Announcement, Slug),
        is_integer(Announcement#announcement.ends_at),
        Announcement#announcement.ends_at >= Since,
        Announcement#announcement.ends_at =< Now
    ],
    Monitors = [
        Monitor
     || Monitor <- leveilleur_monitors:list_monitors(),
        Monitor#monitor.project_slug =:= Slug,
        Monitor#monitor.show_on_status_page
    ],
    Outages = lists:append([
        [
            #{
                <<"id">> => Monitor#monitor.id,
                <<"project_slug">> => Slug,
                <<"title">> => Monitor#monitor.name,
                <<"body">> => maps:get(reason, Period, <<>>),
                <<"severity">> => <<"down">>,
                <<"starts_at">> => maps:get(start, Period),
                <<"ends_at">> => maps:get(end_time, Period),
                <<"created_at">> => maps:get(start, Period)
            }
         || Period <- maps:get(downtime, leveilleur_history_stats:summary(Monitor#monitor.id, Days))
        ]
     || Monitor <- Monitors
    ]),
    Sorted = lists:sort(
        fun(A, B) -> maps:get(<<"starts_at">>, A) >= maps:get(<<"starts_at">>, B) end,
        Announcements ++ Outages
    ),
    lists:sublist(Sorted, 50).

in_scope(#announcement{project_slug = undefined}, _Slug) -> true;
in_scope(#announcement{project_slug = Slug}, Slug) -> true;
in_scope(_, _) -> false.

active_end(undefined, _Now) -> true;
active_end(EndsAt, Now) -> EndsAt > Now.

validate(Input, Existing) ->
    ProjectSlug = project_slug(leveilleur_util:get(project_slug, Input, Existing#announcement.project_slug)),
    StartsAt = timestamp(starts_at, Input, Existing#announcement.starts_at, true),
    EndsAt = timestamp(ends_at, Input, Existing#announcement.ends_at, false),
    case EndsAt =:= undefined orelse EndsAt > StartsAt of
        true -> ok;
        false -> invalid(<<"ends_at">>, <<"must be after starts_at">>)
    end,
    #announcement{
        id = Existing#announcement.id,
        project_slug = ProjectSlug,
        title = text(title, Input, Existing#announcement.title, true),
        body = text(body, Input, Existing#announcement.body, false),
        severity = severity(leveilleur_util:get(severity, Input, Existing#announcement.severity)),
        starts_at = StartsAt,
        ends_at = EndsAt,
        created_at = Existing#announcement.created_at
    }.

project_slug(undefined) -> undefined;
project_slug(null) -> undefined;
project_slug(<<>>) -> undefined;
project_slug(<<"all">>) -> undefined;
project_slug(Slug) when is_binary(Slug) ->
    case leveilleur_store:read(project, Slug) of
        {ok, _} -> Slug;
        {error, not_found} -> invalid(<<"project_slug">>, <<"project does not exist">>)
    end;
project_slug(_) -> invalid(<<"project_slug">>, <<"must name a project or all">>).

severity(info) -> info;
severity(warn) -> warn;
severity(down) -> down;
severity(<<"info">>) -> info;
severity(<<"warn">>) -> warn;
severity(<<"down">>) -> down;
severity(_) -> invalid(<<"severity">>, <<"use info, warn, or down">>).

timestamp(Key, Input, Default, Required) ->
    Value = leveilleur_util:get(Key, Input, Default),
    Field = leveilleur_util:binary(Key),
    case {Value, Required} of
        {undefined, false} -> undefined;
        {null, false} -> undefined;
        {<<>>, false} -> undefined;
        _ when is_integer(Value), Value >= 0 -> Value;
        _ when is_binary(Value) -> parse_timestamp(Value, Field);
        _ -> invalid(Field, <<"must be a UTC timestamp in milliseconds or RFC 3339 format">>)
    end.

parse_timestamp(Value, Field) ->
    try calendar:rfc3339_to_system_time(binary_to_list(with_timezone(Value)), [{unit, millisecond}]) of
        Timestamp when Timestamp >= 0 -> Timestamp;
        _ -> invalid(Field, <<"must be a valid UTC timestamp">>)
    catch
        _:_ -> invalid(Field, <<"must be a valid UTC timestamp">>)
    end.

with_timezone(<<Date:10/binary, Separator, Time:5/binary>>) when Separator =:= $T; Separator =:= $\s ->
    <<Date/binary, Separator, Time/binary, ":00Z">>;
with_timezone(Value) ->
    case re:run(Value, <<"(Z|[+-][0-9]{2}:[0-9]{2})$">>, [{capture, none}]) of
        match -> Value;
        nomatch -> <<Value/binary, "Z">>
    end.

text(Key, Input, Default, Required) ->
    Value = leveilleur_util:get(Key, Input, Default),
    Field = leveilleur_util:binary(Key),
    case is_binary(Value) of
        false -> invalid(Field, <<"must be a string">>);
        true ->
            Trimmed = string:trim(Value),
            case {Required, Trimmed} of
                {true, <<>>} -> invalid(Field, <<"is required">>);
                _ when byte_size(Trimmed) > 10000 -> invalid(Field, <<"is too long">>);
                _ -> Trimmed
            end
    end.

invalid(Field, Message) -> erlang:throw({invalid, Field, Message}).

attempt(Fun) ->
    try
        Fun()
    catch
        throw:{invalid, Field, Message} -> {error, {invalid, Field, Message}}
    end.

notify_change() ->
    arizona_pubsub:broadcast(leveilleur_config, config_changed),
    ok.
