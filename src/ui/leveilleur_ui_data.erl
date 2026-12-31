-module(leveilleur_ui_data).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([
    items/0,
    items/1,
    counts/0,
    counts/1,
    stream/1,
    details/1,
    session/1,
    live_session/1,
    authorization/1,
    refresh_auth/1,
    auth_info/2,
    end_page/1
]).

items() -> sorted_items(leveilleur_service:list_monitors(), false).

items(ProjectSlug) ->
    Monitors = [M || M <- leveilleur_service:list_monitors(),
        M#monitor.project_slug =:= ProjectSlug,
        M#monitor.show_on_status_page],
    sorted_items(Monitors, true).

counts() -> counts(items()).

counts(Items) ->
    lists:foldl(fun(#{status := Status}, Acc) ->
        maps:update_with(Status, fun(N) -> N + 1 end, 1, Acc)
    end, #{down => 0, warn => 0, up => 0}, Items).

stream(Items) ->
    arizona_stream:new(fun(#{id := Id}) -> Id end, Items).

details(Id) ->
    case leveilleur_service:monitor_details(Id) of
        {ok, #{monitor := Monitor, history := History, rules := Rules} = Details} ->
            Uptime = maps:get(uptime_24h, Details, leveilleur_dto:uptime(Id)),
            Latency = maps:get(latency_24h, Details, #{}),
            Checks = maps:get(checks_24h, Details, length(History)),
            Item = item(Monitor, false),
            TickData = [tick_from_result(Result) || Result <- History],
            Padded = lists:duplicate(max(0, 30 - length(TickData)), #{status => pending, title => <<"No check">>}) ++ TickData,
            {ok, Item#{
                history => Padded,
                logs => lists:sublist(lists:reverse(History), 10),
                rules => [rule_detail(Rule) || Rule <- Rules],
                target => target(Monitor),
                interval_ms => Monitor#monitor.interval_ms,
                timeout_ms => Monitor#monitor.timeout_ms,
                sla => #{uptime => Uptime, latency => Latency, checks => Checks}
            }};
        {error, not_found} -> {error, not_found}
    end.

session(Cookies) ->
    case leveilleur_auth:session_from_cookies(Cookies) of
        {ok, Session} ->
            Claims = Session#session.claims,
            Name = maps:get(<<"name">>, Claims, maps:get(<<"sub">>, Claims, <<"User">>)),
            #{
                authenticated => true,
                admin => leveilleur_auth:role(Session) =:= admin,
                csrf => Session#session.csrf,
                user_name => Name,
                avatar => initial(Name),
                auth_cookies => Cookies,
                session_id => Session#session.id,
                session_expires_at => Session#session.expires_at,
                subject => maps:get(<<"sub">>, Claims, undefined)
            };
        {error, unauthorized} ->
            #{
                authenticated => false,
                admin => false,
                csrf => <<>>,
                user_name => <<>>,
                avatar => <<>>,
                auth_cookies => Cookies,
                session_id => undefined,
                session_expires_at => undefined,
                subject => undefined
            }
    end.

live_session(#{id := ViewId} = Bindings) ->
    Session = session(maps:get(cookies, Bindings, [])),
    case {arizona_live:connected(), Session} of
        {true, #{session_id := Id, session_expires_at := ExpiresAt}} when Id =/= undefined ->
            Left = max(0, ExpiresAt - erlang:system_time(millisecond)),
            _ = arizona_live:send_after(ViewId, Left, {session_revoked, Id}),
            Session;
        _ -> Session
    end.

authorization(Bindings) ->
    case maps:get(auth_cookies, Bindings, undefined) of
        undefined ->
            case maps:get(admin, Bindings, false) of
                true -> admin;
                false -> user
            end;
        Cookies ->
            case leveilleur_auth:session_from_cookies(Cookies) of
                {ok, Session} ->
                    case leveilleur_auth:role(Session) of
                        admin -> admin;
                        _ -> user
                    end;
                {error, unauthorized} -> unauthorized
            end
    end.

refresh_auth(Bindings) ->
    case maps:get(auth_cookies, Bindings, undefined) of
        undefined -> Bindings;
        Cookies ->
            case session(Cookies) of
                %% The page is still to be ended by a session_revoked with its ID.
                #{authenticated := false} = Session ->
                    maps:merge(Bindings, maps:remove(session_id, Session));
                Session -> maps:merge(Bindings, Session)
            end
    end.

auth_info({session_revoked, Id}, Bindings) ->
    case maps:get(session_id, Bindings, undefined) of
        Id -> end_page(Bindings);
        _ -> {Bindings, #{}, []}
    end;
auth_info({role_changed, Subject}, Bindings) ->
    case maps:get(subject, Bindings, undefined) of
        Subject -> end_page(Bindings);
        _ -> {Bindings, #{}, []}
    end;
auth_info(_Info, Bindings) ->
    {Bindings, #{}, []}.

end_page(Bindings) ->
    ok = arizona_live:disconnect(self(), [arizona_js:reload()]),
    {Bindings, #{}, []}.

sorted_items(Monitors, WithHistory) ->
    Items = [item(Monitor, WithHistory) || Monitor <- Monitors],
    lists:sort(fun(A, B) ->
        Rank = {status_rank(maps:get(status, A)), maps:get(name, A)},
        Other = {status_rank(maps:get(status, B)), maps:get(name, B)},
        Rank =< Other
    end, Items).

item(Monitor, WithHistory) ->
    Status = case leveilleur_store:read(monitor_status, Monitor#monitor.id) of
        {ok, Current} -> Current;
        {error, not_found} -> #monitor_status{monitor_id = Monitor#monitor.id}
    end,
    ActualStatus = case Monitor#monitor.enabled of true -> Status#monitor_status.status; false -> paused end,
    Base = #{
        id => Monitor#monitor.id,
        name => Monitor#monitor.name,
        project => Monitor#monitor.project_slug,
        type => Monitor#monitor.type,
        host => host(Monitor),
        status => ActualStatus,
        enabled => Monitor#monitor.enabled,
        metric => metric(Monitor#monitor.type, ActualStatus, Status),
        reason => Status#monitor_status.reason
    },
    case WithHistory of
        false -> Base;
        true ->
            {ok, Results} = leveilleur_service:history(Monitor#monitor.id, 45, 0),
            Ticks = [tick_from_result(Result) || Result <- lists:reverse(Results)],
            Base#{
                uptime => leveilleur_dto:uptime(Monitor#monitor.id),
                history => lists:duplicate(max(0, 45 - length(Ticks)), #{status => pending, title => <<"No check">>}) ++ Ticks
            }
    end.

tick_from_result(Result) ->
    #{
        status => leveilleur_util:status_atom(maps:get(<<"status">>, Result)),
        title => iolist_to_binary([
            maps:get(<<"timestamp">>, Result), <<" | ">>,
            maps:get(<<"reason">>, Result), <<" | ">>,
            integer_to_binary(maps:get(<<"latency_ms">>, Result)), <<"ms">>
        ])
    }.

rule_detail(Rule) ->
    ChannelName = case leveilleur_service:get_alert_channel(Rule#alert_rule.channel_id) of
        {ok, Channel} -> Channel#alert_channel.name;
        {error, not_found} -> <<"Deleted channel">>
    end,
    #{
        channel => ChannelName,
        trigger => iolist_to_binary(lists:join(<<" + ">>, [leveilleur_util:binary(S) || S <- Rule#alert_rule.trigger_on])),
        threshold => Rule#alert_rule.failure_threshold
    }.

host(Monitor) ->
    case Monitor#monitor.type of
        http -> url_host(maps:get(url, Monitor#monitor.config));
        leveilleur_node -> url_host(maps:get(url, Monitor#monitor.config));
        tls_cert -> host_port(Monitor#monitor.config);
        tcp -> host_port(Monitor#monitor.config);
        dns -> maps:get(name, Monitor#monitor.config)
    end.

host_port(Config) ->
    <<(maps:get(host, Config))/binary, ":", (integer_to_binary(maps:get(port, Config)))/binary>>.

url_host(Url) ->
    case uri_string:parse(Url) of
        #{host := Host} -> Host;
        _ -> Url
    end.

target(Monitor) ->
    case Monitor#monitor.type of
        http -> maps:get(url, Monitor#monitor.config);
        leveilleur_node -> maps:get(url, Monitor#monitor.config);
        tls_cert -> host(Monitor);
        tcp -> host(Monitor);
        dns -> host(Monitor)
    end.

metric(_Type, paused, _Status) -> <<"Paused">>;
metric(_Type, pending, _Status) -> <<"Pending">>;
metric(tls_cert, _Actual, Status) ->
    Days = maps:get(days_remaining, Status#monitor_status.metrics, 0),
    [integer_to_binary(Days), <<"d left">>];
metric(leveilleur_node, _Actual, Status) ->
    Metrics = Status#monitor_status.metrics,
    [integer_to_binary(maps:get(remote_down, Metrics, 0)), <<" down / ">>,
        integer_to_binary(maps:get(remote_warn, Metrics, 0)), <<" warn">>];
metric(tcp, down, Status) -> Status#monitor_status.reason;
metric(tcp, _Actual, Status) -> [integer_to_binary(Status#monitor_status.latency_ms), <<"ms">>];
metric(dns, down, Status) -> Status#monitor_status.reason;
metric(dns, _Actual, Status) ->
    [integer_to_binary(maps:get(answer_count, Status#monitor_status.metrics, 0)), <<" answers">>];
metric(http, down, Status) ->
    case maps:get(status_code, Status#monitor_status.metrics, undefined) of
        undefined -> Status#monitor_status.reason;
        Code -> integer_to_binary(Code)
    end;
metric(http, _Actual, Status) -> [integer_to_binary(Status#monitor_status.latency_ms), <<"ms">>].

status_rank(down) -> 0;
status_rank(warn) -> 1;
status_rank(up) -> 2;
status_rank(pending) -> 3;
status_rank(paused) -> 4.

initial(<<First/utf8, _/binary>>) -> string:uppercase(<<First/utf8>>);
initial(_) -> <<"U">>.
