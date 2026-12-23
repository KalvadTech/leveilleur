-module(leveilleur_badges).

-include("leveilleur.hrl").

-export([project/2, monitor/2, render/1]).

project(Slug, Metric) ->
    case leveilleur_service:get_project(Slug) of
        {ok, Project} ->
            Items = leveilleur_ui:items(Slug),
            Badge = badge(Project#project.name, Items, Metric),
            {ok, Project#project.public, Badge};
        {error, not_found} -> {error, not_found}
    end.

monitor(Id, Metric) ->
    case leveilleur_service:get_monitor(Id) of
        {ok, Monitor} ->
            case leveilleur_service:get_project(Monitor#monitor.project_slug) of
                {ok, Project} ->
                    Item = leveilleur_dto:monitor(Monitor),
                    Badge = monitor_badge(Monitor#monitor.name, Item, Metric),
                    Public = Project#project.public andalso Monitor#monitor.show_on_status_page,
                    {ok, Public, Badge};
                {error, not_found} -> {error, not_found}
            end;
        {error, not_found} -> {error, not_found}
    end.

badge(Label, Items, uptime) ->
    Value = uptime_value(Items),
    Color = case Value of
        <<"no data">> -> color(pending);
        _ -> color(health(Items))
    end,
    #{label => Label, value => Value, color => Color};
badge(Label, Items, _Status) ->
    Status = health(Items),
    #{label => Label, value => health_value(Status), color => color(Status)}.

monitor_badge(Label, Item, uptime) ->
    Value = case maps:get(<<"uptime_24h">>, Item) of
        null -> <<"no data">>;
        Uptime -> iolist_to_binary(io_lib:format("~.1f%", [Uptime]))
    end,
    #{label => Label, value => Value, color => status_color(maps:get(<<"status">>, Item))};
monitor_badge(Label, Item, _Status) ->
    Status = leveilleur_util:status_atom(maps:get(<<"status">>, Item)),
    #{label => Label, value => maps:get(<<"status">>, Item), color => color(Status)}.

health([]) -> pending;
health(Items) ->
    Statuses = [maps:get(status, Item) || Item <- Items],
    case lists:member(down, Statuses) of
        true -> down;
        false ->
            case lists:member(warn, Statuses) of
                true -> warn;
                false ->
                    case lists:member(up, Statuses) of
                        true -> up;
                        false -> pending
                    end
            end
    end.

health_value(down) -> <<"outage">>;
health_value(warn) -> <<"degraded">>;
health_value(up) -> <<"operational">>;
health_value(pending) -> <<"no data">>.

uptime_value(Items) ->
    Since = erlang:system_time(millisecond) - 86400000,
    Results = lists:append([monitor_history(maps:get(id, Item), Since) || Item <- Items]),
    case Results of
        [] -> <<"no data">>;
        _ ->
            Up = length([ok || Result <- Results, maps:get(<<"status">>, Result) =/= <<"down">>]),
            iolist_to_binary(io_lib:format("~.1f%", [Up * 100 / length(Results)]))
    end.

monitor_history(Id, Since) ->
    [leveilleur_dto:result(Result) || Result <- leveilleur_history_archive:range(Id, Since, 1000000)].

status_color(<<"down">>) -> color(down);
status_color(<<"warn">>) -> color(warn);
status_color(<<"up">>) -> color(up);
status_color(_) -> color(pending).

color(down) -> <<"#d87575">>;
color(warn) -> <<"#d5a75c">>;
color(up) -> <<"#78b89d">>;
color(pending) -> <<"#7a8186">>.

render(#{label := Label0, value := Value, color := Color}) ->
    Label = shorten(Label0),
    Left = max(60, string:length(Label) * 7 + 12),
    Right = max(64, string:length(Value) * 7 + 12),
    Width = Left + Right,
    Title = arizona_html:escape(iolist_to_binary([Label, <<": ">>, Value])),
    iolist_to_binary([
        <<"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"">>, integer_to_binary(Width),
        <<"\" height=\"20\" role=\"img\" aria-label=\"">>, Title, <<"\"><title>">>, Title,
        <<"</title><rect width=\"">>, integer_to_binary(Left), <<"\" height=\"20\" fill=\"#1c1f21\"/><rect x=\"">>,
        integer_to_binary(Left), <<"\" width=\"">>, integer_to_binary(Right), <<"\" height=\"20\" fill=\"">>, Color,
        <<"\"/><g fill=\"#f1f3f2\" font-family=\"monospace\" font-size=\"11\"><text x=\"6\" y=\"14\">">>,
        arizona_html:escape(Label), <<"</text><text x=\"">>, integer_to_binary(Left + 6), <<"\" y=\"14\">">>,
        arizona_html:escape(Value), <<"</text></g></svg>">>
    ]).

shorten(Value) ->
    Text = leveilleur_util:binary(Value),
    case string:length(Text) > 40 of
        true -> iolist_to_binary([string:slice(Text, 0, 37), <<"...">>]);
        false -> Text
    end.
