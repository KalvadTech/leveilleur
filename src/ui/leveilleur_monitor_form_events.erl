-module(leveilleur_monitor_form_events).

-include("leveilleur.hrl").

-export([initial/1, handle/3, clear_toast/2]).

initial(MonitorId) ->
    case MonitorId of
        undefined -> default_state();
        _ ->
            case leveilleur_service:get_monitor(MonitorId) of
                {ok, Monitor} -> state_from_monitor(Monitor);
                {error, not_found} -> (default_state())#{toast => {error, <<"Monitor not found">>}}
            end
    end.

handle(Event, Payload, Bindings) ->
    case leveilleur_ui:authorization(Bindings) of
        admin -> authorized(Event, Payload, Bindings);
        user -> {leveilleur_ui:refresh_auth(Bindings), #{}, []};
        unauthorized -> {leveilleur_ui:refresh_auth(Bindings), #{}, [arizona_js:reload()]}
    end.

authorized(<<"dismiss_toast">>, _Payload, Bindings) ->
    {Bindings#{toast => undefined, toast_ref => undefined}, #{}, []};
authorized(<<"submit">>, Payload, Bindings) ->
    Type = monitor_type(leveilleur_ui_form:text(type, Payload, <<"http">>)),
    Form = form_from_payload(Payload),
    Rules = rules_from_payload(Payload, maps:get(rules, Bindings, [])),
    State = Bindings#{monitor_type => Type, form => Form, rules => Rules, probe_result => undefined},
    submit(leveilleur_ui_form:text(intent, Payload, <<"save">>), State);
authorized(_Event, _Payload, Bindings) ->
    {Bindings, #{}, []}.

clear_toast(Ref, Bindings) ->
    case maps:get(toast_ref, Bindings, undefined) of
        Ref -> Bindings#{toast => undefined, toast_ref => undefined};
        _ -> Bindings
    end.

submit(<<"test">>, Bindings) ->
    Input = monitor_input(Bindings),
    case leveilleur_service:test_probe(Input) of
        {ok, Result} -> {Bindings#{probe_result => Result}, #{}, []};
        {error, Reason} -> failure(Bindings, Reason)
    end;
submit(<<"add_rule">>, Bindings) ->
    Rules = maps:get(rules, Bindings),
    Channels = maps:get(channels, Bindings, []),
    {Bindings#{rules => Rules ++ [default_rule(Channels)]}, #{}, []};
submit(<<"remove_rule:", IndexBinary/binary>>, Bindings) ->
    Index = binary_to_integer(IndexBinary),
    Rules = maps:get(rules, Bindings),
    {Bindings#{rules => remove_at(Index, Rules)}, #{}, []};
submit(<<"type:", TypeBinary/binary>>, Bindings) ->
    {Bindings#{monitor_type => monitor_type(TypeBinary)}, #{}, []};
submit(_Intent, Bindings) ->
    Input = monitor_input(Bindings),
    Result = case maps:get(monitor_id, Bindings) of
        undefined -> leveilleur_service:create_monitor(Input);
        ExistingId -> leveilleur_service:update_monitor(ExistingId, Input)
    end,
    case Result of
        {ok, #monitor{id = SavedId}} ->
            {Bindings, #{}, [arizona_js:navigate(<<"/monitors/", SavedId/binary>>)]};
        {error, Reason} -> failure(Bindings, Reason)
    end.

default_state() ->
    #{
        monitor_type => http,
        form => default_form(),
        rules => [],
        probe_result => undefined,
        toast => undefined,
        toast_ref => undefined
    }.

state_from_monitor(#monitor{} = Monitor) ->
    Form0 = default_form(),
    Configs0 = maps:get(configs, Form0),
    Config = config_form(Monitor#monitor.type, Monitor#monitor.config),
    Form = Form0#{
        name => Monitor#monitor.name,
        project_slug => Monitor#monitor.project_slug,
        interval_ms => integer_to_binary(Monitor#monitor.interval_ms),
        timeout_ms => integer_to_binary(Monitor#monitor.timeout_ms),
        show_on_status_page => Monitor#monitor.show_on_status_page,
        enabled => Monitor#monitor.enabled,
        configs => Configs0#{Monitor#monitor.type => Config}
    },
    #{
        monitor_type => Monitor#monitor.type,
        form => Form,
        rules => [rule_form(Rule) || Rule <- leveilleur_service:list_alert_rules(Monitor#monitor.id)],
        probe_result => undefined,
        toast => undefined,
        toast_ref => undefined
    }.

default_form() ->
    #{
        name => <<>>,
        project_slug => <<"default">>,
        interval_ms => <<"30000">>,
        timeout_ms => <<"5000">>,
        show_on_status_page => true,
        enabled => true,
        configs => #{
            http => #{},
            tls_cert => #{},
            tcp => #{},
            dns => #{},
            leveilleur_node => #{}
        }
    }.

config_form(http, Config) ->
    #{
        url => maps:get(url, Config, <<>>),
        expected_status => status_text(maps:get(expected_status, Config, 200)),
        method => string:uppercase(leveilleur_util:binary(maps:get(method, Config, get))),
        body_contains => maps:get(body_contains, Config, <<>>),
        headers => leveilleur_ui_form:headers_text(maps:get(headers, Config, #{})),
        body => maps:get(body, Config, <<>>),
        follow_redirects => maps:get(follow_redirects, Config, false)
    };
config_form(tls_cert, Config) ->
    #{
        host => maps:get(host, Config, <<>>),
        resolve_to => optional_text(maps:get(resolve_to, Config, <<>>)),
        port => integer_to_binary(maps:get(port, Config, 443)),
        warn_days => integer_to_binary(maps:get(warn_days, Config, 14)),
        critical_days => integer_to_binary(maps:get(critical_days, Config, 3))
    };
config_form(tcp, Config) ->
    #{
        host => maps:get(host, Config, <<>>),
        port => integer_to_binary(maps:get(port, Config, 5432)),
        banner_contains => maps:get(banner_contains, Config, <<>>)
    };
config_form(dns, Config) ->
    #{
        name => maps:get(name, Config, <<>>),
        query_type => string:uppercase(leveilleur_util:binary(maps:get(query_type, Config, a))),
        expected => iolist_to_binary(lists:join(<<", ">>, maps:get(expected, Config, []))),
        server => optional_text(maps:get(server, Config, <<>>)),
        port => integer_to_binary(maps:get(port, Config, 53))
    };
config_form(leveilleur_node, Config) ->
    #{
        url => maps:get(url, Config, <<>>),
        api_key => secret_text(maps:get(api_key, Config, <<>>))
    }.

optional_text(undefined) -> <<>>;
optional_text(Value) -> Value.

secret_text(<<>>) -> <<>>;
secret_text(_) -> <<"********">>.

status_text(Value) when is_integer(Value) -> integer_to_binary(Value);
status_text(Value) when is_list(Value) -> iolist_to_binary(lists:join(<<",">>, [integer_to_binary(Item) || Item <- Value])).

rule_form(#alert_rule{} = Rule) ->
    #{
        key => Rule#alert_rule.id,
        channel_id => Rule#alert_rule.channel_id,
        trigger_on => iolist_to_binary(lists:join(<<",">>, [leveilleur_util:binary(Item) || Item <- Rule#alert_rule.trigger_on])),
        failure_threshold => integer_to_binary(Rule#alert_rule.failure_threshold),
        notify_recovery => Rule#alert_rule.notify_recovery,
        repeat_every_ms => integer_to_binary(Rule#alert_rule.repeat_every_ms)
    }.

form_from_payload(Payload) ->
    #{
        name => leveilleur_ui_form:text(name, Payload, <<>>),
        project_slug => leveilleur_ui_form:text(project_slug, Payload, <<"default">>),
        interval_ms => leveilleur_ui_form:text(interval_ms, Payload, <<"30000">>),
        timeout_ms => leveilleur_ui_form:text(timeout_ms, Payload, <<"5000">>),
        show_on_status_page => leveilleur_ui_form:checked(show_on_status_page, Payload),
        enabled => leveilleur_ui_form:checked(enabled, Payload),
        configs => #{
            http => #{
                url => leveilleur_ui_form:text(http_url, Payload, <<>>),
                expected_status => leveilleur_ui_form:text(http_expected_status, Payload, <<"200">>),
                method => leveilleur_ui_form:text(http_method, Payload, <<"GET">>),
                body_contains => leveilleur_ui_form:text(http_body_contains, Payload, <<>>),
                headers => leveilleur_ui_form:text(http_headers, Payload, <<>>),
                body => leveilleur_ui_form:text(http_body, Payload, <<>>),
                follow_redirects => leveilleur_ui_form:checked(http_follow_redirects, Payload)
            },
            tls_cert => #{
                host => leveilleur_ui_form:text(tls_host, Payload, <<>>),
                resolve_to => leveilleur_ui_form:text(tls_resolve_to, Payload, <<>>),
                port => leveilleur_ui_form:text(tls_port, Payload, <<"443">>),
                warn_days => leveilleur_ui_form:text(tls_warn_days, Payload, <<"14">>),
                critical_days => leveilleur_ui_form:text(tls_critical_days, Payload, <<"3">>)
            },
            tcp => #{
                host => leveilleur_ui_form:text(tcp_host, Payload, <<>>),
                port => leveilleur_ui_form:text(tcp_port, Payload, <<"5432">>),
                banner_contains => leveilleur_ui_form:text(tcp_banner_contains, Payload, <<>>)
            },
            dns => #{
                name => leveilleur_ui_form:text(dns_name, Payload, <<>>),
                query_type => leveilleur_ui_form:text(dns_query_type, Payload, <<"A">>),
                expected => leveilleur_ui_form:text(dns_expected, Payload, <<>>),
                server => leveilleur_ui_form:text(dns_server, Payload, <<>>),
                port => leveilleur_ui_form:text(dns_port, Payload, <<"53">>)
            },
            leveilleur_node => #{
                url => leveilleur_ui_form:text(node_url, Payload, <<>>),
                api_key => leveilleur_ui_form:text(node_api_key, Payload, <<>>)
            }
        }
    }.

rules_from_payload(Payload, ExistingRules) ->
    lists:map(fun({Index, Existing}) ->
        #{
            key => maps:get(key, Existing),
            channel_id => rule_text(Index, <<"channel">>, Payload, <<>>),
            trigger_on => rule_text(Index, <<"trigger">>, Payload, <<"down">>),
            failure_threshold => rule_text(Index, <<"threshold">>, Payload, <<"1">>),
            notify_recovery => leveilleur_ui_form:checked(rule_key(Index, <<"recovery">>), Payload),
            repeat_every_ms => rule_text(Index, <<"repeat">>, Payload, <<"0">>)
        }
    end, lists:zip(lists:seq(0, length(ExistingRules) - 1), ExistingRules)).

rule_text(Index, Suffix, Payload, Default) ->
    leveilleur_ui_form:text(rule_key(Index, Suffix), Payload, Default).

rule_key(Index, Suffix) ->
    <<"rule_", (integer_to_binary(Index))/binary, "_", Suffix/binary>>.

default_rule([]) -> default_rule(<<>>);
default_rule([#alert_channel{id = Id} | _]) -> default_rule(Id);

default_rule(ChannelId) ->
    #{
        key => integer_to_binary(erlang:unique_integer([positive])),
        channel_id => ChannelId,
        trigger_on => <<"down">>,
        failure_threshold => <<"1">>,
        notify_recovery => true,
        repeat_every_ms => <<"0">>
    }.

remove_at(Index, Rules) ->
    {Before, After} = lists:split(Index, Rules),
    case After of
        [] -> Rules;
        [_Removed | Rest] -> Before ++ Rest
    end.

monitor_input(Bindings) ->
    Type = maps:get(monitor_type, Bindings),
    Form = maps:get(form, Bindings),
    Config = maps:get(Type, maps:get(configs, Form)),
    #{
        <<"name">> => maps:get(name, Form),
        <<"project_slug">> => maps:get(project_slug, Form),
        <<"type">> => leveilleur_util:binary(Type),
        <<"config">> => monitor_config(Type, Config),
        <<"interval_ms">> => leveilleur_util:integer(maps:get(interval_ms, Form), 30000),
        <<"timeout_ms">> => leveilleur_util:integer(maps:get(timeout_ms, Form), 5000),
        <<"show_on_status_page">> => maps:get(show_on_status_page, Form),
        <<"enabled">> => maps:get(enabled, Form),
        <<"alert_rules">> => [rule_input(Rule) || Rule <- maps:get(rules, Bindings)]
    }.

monitor_config(http, Config) ->
    #{
        url => maps:get(url, Config),
        method => maps:get(method, Config),
        expected_status => expected_status(maps:get(expected_status, Config)),
        body_contains => maps:get(body_contains, Config),
        headers => leveilleur_ui_form:headers_map(maps:get(headers, Config)),
        body => maps:get(body, Config),
        content_type => <<"application/octet-stream">>,
        follow_redirects => maps:get(follow_redirects, Config)
    };
monitor_config(tls_cert, Config) ->
    #{
        host => maps:get(host, Config),
        resolve_to => maps:get(resolve_to, Config),
        port => leveilleur_util:integer(maps:get(port, Config), 443),
        warn_days => leveilleur_util:integer(maps:get(warn_days, Config), 14),
        critical_days => leveilleur_util:integer(maps:get(critical_days, Config), 3)
    };
monitor_config(tcp, Config) ->
    #{
        host => maps:get(host, Config),
        port => leveilleur_util:integer(maps:get(port, Config), 5432),
        banner_contains => maps:get(banner_contains, Config)
    };
monitor_config(dns, Config) ->
    #{
        name => maps:get(name, Config),
        query_type => maps:get(query_type, Config),
        expected => [string:trim(Item) || Item <- binary:split(maps:get(expected, Config), <<",">>, [global]), string:trim(Item) =/= <<>>],
        server => maps:get(server, Config),
        port => leveilleur_util:integer(maps:get(port, Config), 53)
    };
monitor_config(leveilleur_node, Config) ->
    #{url => maps:get(url, Config), api_key => maps:get(api_key, Config)}.

expected_status(Value) ->
    case [leveilleur_util:integer(string:trim(Item), 0) || Item <- binary:split(Value, <<",">>, [global, trim_all])] of
        [Single] -> Single;
        List -> List
    end.

rule_input(Rule) ->
    #{
        channel_id => maps:get(channel_id, Rule),
        trigger_on => binary:split(maps:get(trigger_on, Rule), <<",">>, [global, trim_all]),
        failure_threshold => leveilleur_util:integer(maps:get(failure_threshold, Rule), 1),
        notify_recovery => maps:get(notify_recovery, Rule),
        repeat_every_ms => leveilleur_util:integer(maps:get(repeat_every_ms, Rule), 0)
    }.

monitor_type(<<"tls_cert">>) -> tls_cert;
monitor_type(<<"tcp">>) -> tcp;
monitor_type(<<"dns">>) -> dns;
monitor_type(<<"leveilleur_node">>) -> leveilleur_node;
monitor_type(_) -> http.

failure(Bindings, Reason) ->
    Ref = make_ref(),
    _ = erlang:send_after(5000, self(), {clear_toast, Ref}),
    Message = leveilleur_ui_form:error_message(Reason),
    {Bindings#{toast => {error, Message}, toast_ref => Ref}, #{}, []}.
