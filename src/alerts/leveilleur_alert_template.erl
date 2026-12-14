-module(leveilleur_alert_template).

-export([subject/1, title/1, text/1, markdown/1, html/1]).

-ifdef(TEST).
-include_lib("eunit/include/eunit.hrl").
-endif.

subject(Event) ->
    header_value(<<"[Le Veilleur] ", (title(Event))/binary>>).

title(#{kind := alert, monitor_name := Name, status := Status}) ->
    header_value(<<(status_label(Status))/binary, ": ", Name/binary>>);
title(#{kind := recovery, monitor_name := Name}) ->
    header_value(<<"RECOVERED: ", Name/binary>>);
title(_) ->
    <<"TEST NOTIFICATION: Le Veilleur">>.

text(Event) ->
    iolist_to_binary([
        title(Event), <<"\n\n">>,
        event_reason(Event), <<"\n\n">>,
        <<"Details\n">>,
        <<"Project: ">>, event_project(Event), <<"\n">>,
        <<"Status: ">>, status_label(maps:get(status, Event, up)), <<"\n">>,
        <<"Latency: ">>, latency(Event), <<"\n">>,
        <<"Checked at: ">>, checked_at(Event), <<"\n">>,
        <<"Monitor ID: ">>, monitor_id(Event), <<"\n">>,
        text_link(Event), <<"\n">>,
        <<"Sent by Le Veilleur">>
    ]).

markdown(Event) ->
    Plain = text(Event),
    Title = title(Event),
    Rest0 = binary:part(Plain, byte_size(Title), byte_size(Plain) - byte_size(Title)),
    Rest = markdown_link(Event, Rest0),
    iolist_to_binary([
        <<"**">>, Title, <<"**">>,
        binary:replace(Rest, <<"Details\n">>, <<"**Details**\n">>)
    ]).

html(Event) ->
    Color = status_color(Event),
    iolist_to_binary([
        "<!doctype html><html lang=\"en\"><body style=\"margin:0;padding:0;background:#f4f4f4;font-family:'Noto Sans','Segoe UI',Arial,sans-serif;color:#1a1a1a;\">",
        "<table role=\"presentation\" width=\"100%\" cellpadding=\"0\" cellspacing=\"0\" style=\"background:#f4f4f4;padding:28px 12px;\"><tr><td align=\"center\">",
        "<table role=\"presentation\" width=\"560\" cellpadding=\"0\" cellspacing=\"0\" style=\"width:560px;max-width:100%;background:#ffffff;border:1px solid #d4d4d4;\">",
        "<tr><td style=\"padding:18px 24px;background:#141414;border-bottom:4px solid ", Color, ";\">",
        "<span style=\"font-size:14px;font-weight:700;letter-spacing:2px;color:#ececec;\">LE VEILLEUR</span>",
        "<span style=\"float:right;font-size:11px;letter-spacing:1px;color:#aeaeae;\">MONITORING ALERT</span></td></tr>",
        "<tr><td style=\"padding:26px 24px 10px;\">",
        "<div style=\"font-size:12px;font-weight:700;letter-spacing:1px;color:", Color, ";\">", status_heading(Event), "</div>",
        "<h1 style=\"margin:8px 0 12px;font-size:24px;line-height:32px;font-weight:650;color:#141414;\">", html_escape(event_name(Event)), "</h1>",
        "<p style=\"margin:0 0 22px;font-size:15px;line-height:24px;color:#444444;\">", html_escape(event_reason(Event)), "</p>",
        detail_row(<<"Project">>, event_project(Event)),
        detail_row(<<"Status">>, status_label(maps:get(status, Event, up))),
        detail_row(<<"Latency">>, latency(Event)),
        detail_row(<<"Checked at">>, checked_at(Event)),
        detail_row(<<"Monitor ID">>, monitor_id(Event)),
        html_link(Event),
        "</td></tr><tr><td style=\"padding:18px 24px;border-top:1px solid #e4e4e4;font-size:12px;line-height:18px;color:#717171;\">",
        "This is an automated message from Le Veilleur.",
        "</td></tr></table></td></tr></table></body></html>"
    ]).

text_link(Event) ->
    case maps:get(url, Event, undefined) of
        undefined -> <<>>;
        Url -> [link_label(Event), <<": ">>, Url, <<"\n">>]
    end.

markdown_link(Event, Rest) ->
    case maps:get(url, Event, undefined) of
        undefined -> Rest;
        Url ->
            Label = link_label(Event),
            Plain = iolist_to_binary([Label, <<": ">>, Url]),
            Link = iolist_to_binary(["[", Label, "](", Url, ")"]),
            binary:replace(Rest, Plain, Link)
    end.

html_link(Event) ->
    case maps:get(url, Event, undefined) of
        undefined -> <<>>;
        Url -> [
            "<div style=\"margin-top:18px;\"><a href=\"", html_escape(Url),
            "\" style=\"color:#175cd3;font-size:14px;font-weight:700;\">",
            link_label(Event), "</a></div>"
        ]
    end.

link_label(#{kind := test}) -> <<"Open Le Veilleur">>;
link_label(_) -> <<"View monitor">>.

detail_row(Label, Value) ->
    iolist_to_binary([
        "<table role=\"presentation\" width=\"100%\" cellpadding=\"0\" cellspacing=\"0\" style=\"border-top:1px solid #e4e4e4;\"><tr>",
        "<td width=\"130\" style=\"padding:10px 0;font-size:12px;color:#717171;\">", Label, "</td>",
        "<td style=\"padding:10px 0;font-size:13px;font-family:Consolas,'Courier New',monospace;color:#242424;\">", html_escape(Value), "</td></tr></table>"
    ]).

status_heading(#{kind := recovery}) -> <<"RECOVERED">>;
status_heading(#{kind := test}) -> <<"TEST NOTIFICATION">>;
status_heading(#{status := Status}) -> status_label(Status);
status_heading(_) -> <<"NOTIFICATION">>.

status_color(#{kind := recovery}) -> <<"#18794e">>;
status_color(#{kind := test}) -> <<"#175cd3">>;
status_color(#{status := down}) -> <<"#b42318">>;
status_color(#{status := warn}) -> <<"#b54708">>;
status_color(_) -> <<"#18794e">>.

status_label(Status) -> string:uppercase(leveilleur_util:binary(Status)).

event_name(Event) -> maps:get(monitor_name, Event, <<"Le Veilleur test">>).
event_reason(Event) -> maps:get(reason, Event, <<"test notification">>).
event_project(Event) -> maps:get(project_slug, Event, <<"default">>).
monitor_id(Event) -> maps:get(monitor_id, Event, <<"test">>).

latency(Event) ->
    case maps:get(latency_ms, Event, undefined) of
        undefined -> <<"Not measured">>;
        Value -> iolist_to_binary([leveilleur_util:binary(Value), <<" ms">>])
    end.

checked_at(Event) ->
    leveilleur_util:iso8601(maps:get(checked_at, Event, erlang:system_time(millisecond))).

header_value(Value) ->
    binary:replace(binary:replace(Value, <<"\r">>, <<" ">>, [global]), <<"\n">>, <<" ">>, [global]).

html_escape(Value) ->
    text_to_html(leveilleur_util:binary(Value)).

text_to_html(Value) ->
    Amp = binary:replace(Value, <<"&">>, <<"&amp;">>, [global]),
    Lt = binary:replace(Amp, <<"<">>, <<"&lt;">>, [global]),
    Gt = binary:replace(Lt, <<">">>, <<"&gt;">>, [global]),
    Quote = binary:replace(Gt, <<"\"">>, <<"&quot;">>, [global]),
    binary:replace(Quote, <<"'">>, <<"&#39;">>, [global]).

-ifdef(TEST).

alert_template_test_() ->
    [
        {"alert title and text", fun alert_text/0},
        {"recovery presentation", fun recovery_text/0},
        {"HTML escapes dynamic values", fun escaped_html/0},
        {"test event has complete details", fun test_event/0},
        {"notification links", fun notification_links/0}
    ].

notification_links() ->
    Url = <<"https://watch.example.com/monitors/monitor-1">>,
    Event = (alert_event())#{url => Url},
    ?assertNotEqual(nomatch, binary:match(text(Event), <<"View monitor: ", Url/binary>>)),
    ?assertNotEqual(nomatch, binary:match(markdown(Event), <<"[View monitor](", Url/binary, ")">>)),
    ?assertNotEqual(nomatch, binary:match(html(Event), <<"href=\"", Url/binary, "\"">>)),
    TestEvent = #{kind => test, checked_at => 0, url => <<"https://watch.example.com">>},
    ?assertNotEqual(nomatch, binary:match(text(TestEvent), <<"Open Le Veilleur: https://watch.example.com">>)).

alert_text() ->
    Event = alert_event(),
    ?assertEqual(<<"[Le Veilleur] DOWN: Billing API">>, subject(Event)),
    Body = text(Event),
    ?assertNotEqual(nomatch, binary:match(Body, <<"DOWN: Billing API">>)),
    ?assertNotEqual(nomatch, binary:match(markdown(Event), <<"**DOWN: Billing API**">>)),
    ?assertNotEqual(nomatch, binary:match(Body, <<"expected HTTP 200, got 500">>)),
    ?assertNotEqual(nomatch, binary:match(Body, <<"Project: billing">>)),
    ?assertNotEqual(nomatch, binary:match(Body, <<"Latency: 42 ms">>)).

recovery_text() ->
    Event = (alert_event())#{kind => recovery, status => up},
    ?assertEqual(<<"RECOVERED: Billing API">>, title(Event)),
    ?assertNotEqual(nomatch, binary:match(html(Event), <<"#18794e">>)).

escaped_html() ->
    Event = (alert_event())#{monitor_name => <<"Billing <API>">>, reason => <<"expected <ok> & \"up\"">>},
    Html = html(Event),
    ?assertNotEqual(nomatch, binary:match(Html, <<"Billing &lt;API&gt;">>)),
    ?assertNotEqual(nomatch, binary:match(Html, <<"expected &lt;ok&gt; &amp; &quot;up&quot;">>)),
    ?assertEqual(nomatch, binary:match(Html, <<"Billing <API>">>)).

test_event() ->
    Event = #{kind => test, checked_at => 0},
    ?assertEqual(<<"TEST NOTIFICATION: Le Veilleur">>, title(Event)),
    ?assertNotEqual(nomatch, binary:match(text(Event), <<"Not measured">>)),
    ?assertNotEqual(nomatch, binary:match(text(Event), <<"1970-01-01T00:00:00.000Z">>)).

alert_event() ->
    #{
        kind => alert,
        monitor_id => <<"monitor-1">>,
        monitor_name => <<"Billing API">>,
        project_slug => <<"billing">>,
        status => down,
        reason => <<"expected HTTP 200, got 500">>,
        latency_ms => 42,
        checked_at => 0
    }.

-endif.
