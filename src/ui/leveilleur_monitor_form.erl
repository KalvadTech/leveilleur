-module(leveilleur_monitor_form).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([render/1]).

render(Bindings) ->
    Rules = lists:zip(lists:seq(0, length(?get(rules)) - 1), ?get(rules)),
    ?html({section, [{class, <<"panel">>}], [
        {form, [{id, <<"monitor-form">>}, {class, <<"admin-stack">>}, {az_submit, arizona_js:push_event(<<"submit">>)}], [
            {input, [{type, <<"hidden">>}, {name, <<"type">>}, {value, leveilleur_util:binary(?get(monitor_type))}]},
            {section, [], [
                {h3, [], [<<"1. Common settings">>]},
                {'div', [{class, <<"form-grid panel inset">>}], [
                    ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-name">>, name => <<"name">>, label => <<"Monitor Name">>, placeholder => <<"Stripe Webhook Ingest">>, type => <<"text">>, extra_class => <<"wide">>, value => form_text(name, Bindings, <<>>)}),
                    {'div', [{class, <<"field">>}], [
                        {label, [{for, <<"monitor-project">>}], [<<"Project">>]},
                        {select, [{id, <<"monitor-project">>}, {name, <<"project_slug">>}], [?each(fun(Project) ->
                            {option, [{value, Project#project.slug}, {selected, Project#project.slug =:= form_text(project_slug, Bindings, <<"default">>)}], [Project#project.name]}
                        end, ?get(projects))]}
                    ]},
                    ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-interval">>, name => <<"interval_ms">>, label => <<"Interval (ms)">>, placeholder => <<"30000">>, type => <<"number">>, extra_class => <<>>, value => form_text(interval_ms, Bindings, <<"30000">>)}),
                    ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-timeout">>, name => <<"timeout_ms">>, label => <<"Timeout (ms)">>, placeholder => <<"5000">>, type => <<"number">>, extra_class => <<>>, value => form_text(timeout_ms, Bindings, <<"5000">>)}),
                    ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"monitor-status-page">>, name => <<"show_on_status_page">>, label => <<"Show on project status page">>, checked => form_checked(show_on_status_page, Bindings, true)}),
                    ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"monitor-enabled">>, name => <<"enabled">>, label => <<"Enabled">>, checked => form_checked(enabled, Bindings, true)})
                ]}
            ]},
            {section, [], [
                {h3, [], [<<"2. Monitor type">>]},
                {'div', [{class, <<"type-grid">>}], [
                    type_card(<<"http">>, <<"HTTP">>, <<"HTTP / HTTPS">>, <<"Status, latency, and body">>, Bindings),
                    type_card(<<"tls_cert">>, <<"TLS">>, <<"TLS Certificate">>, <<"Expiry and chain health">>, Bindings),
                    type_card(<<"tcp">>, <<"TCP">>, <<"TCP Port">>, <<"Connection and banner checks">>, Bindings),
                    type_card(<<"dns">>, <<"DNS">>, <<"DNS Query">>, <<"Records and expected values">>, Bindings),
                    type_card(<<"leveilleur_node">>, <<"NODE">>, <<"Le Veilleur">>, <<"Remote instance health">>, Bindings)
                ]}
            ]},
            {section, [{class, <<"panel inset">>}], [
                {'div', [{id, <<"monitor-config-http">>}, {class, section_class(<<"http">>, Bindings)}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-http-url">>, name => <<"http_url">>, label => <<"Target URL">>, placeholder => <<"https://api.example.com/health">>, type => <<"url">>, extra_class => <<"wide">>, value => config_text(http, url, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-http-status">>, name => <<"http_expected_status">>, label => <<"Expected Status">>, placeholder => <<"200">>, type => <<"text">>, extra_class => <<>>, value => config_text(http, expected_status, Bindings, <<"200">>)}),
                        ?stateless(leveilleur_admin_components, select_field, #{id => <<"monitor-http-method">>, name => <<"http_method">>, label => <<"Method">>, values => [<<"GET">>, <<"HEAD">>, <<"POST">>, <<"PUT">>, <<"PATCH">>, <<"DELETE">>], value => config_text(http, method, Bindings, <<"GET">>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-http-body-contains">>, name => <<"http_body_contains">>, label => <<"Body Contains (optional)">>, placeholder => <<"status:ok">>, type => <<"text">>, extra_class => <<>>, value => config_text(http, body_contains, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, textarea_field, #{id => <<"monitor-http-headers">>, name => <<"http_headers">>, label => <<"Headers, one Name: value per line">>, placeholder => <<"Authorization: Bearer ...">>, value => config_text(http, headers, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, textarea_field, #{id => <<"monitor-http-body">>, name => <<"http_body">>, label => <<"Request body (optional)">>, placeholder => <<>>, value => config_text(http, body, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"monitor-http-follow">>, name => <<"http_follow_redirects">>, label => <<"Follow redirects">>, checked => config_checked(http, follow_redirects, Bindings)})
                    ]}
                ]},
                {'div', [{id, <<"monitor-config-tls_cert">>}, {class, section_class(<<"tls_cert">>, Bindings)}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-tls-host">>, name => <<"tls_host">>, label => <<"Hostname">>, placeholder => <<"checkout.example.com">>, type => <<"text">>, extra_class => <<"wide">>, value => config_text(tls_cert, host, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-tls-resolve">>, name => <<"tls_resolve_to">>, label => <<"Resolve to IP (optional)">>, placeholder => <<"10.2.10.10">>, type => <<"text">>, extra_class => <<>>, value => config_text(tls_cert, resolve_to, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-tls-port">>, name => <<"tls_port">>, label => <<"Port">>, placeholder => <<"443">>, type => <<"number">>, extra_class => <<>>, value => config_text(tls_cert, port, Bindings, <<"443">>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-tls-warn">>, name => <<"tls_warn_days">>, label => <<"Warn Threshold (Days)">>, placeholder => <<"14">>, type => <<"number">>, extra_class => <<>>, value => config_text(tls_cert, warn_days, Bindings, <<"14">>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-tls-critical">>, name => <<"tls_critical_days">>, label => <<"Critical Threshold (Days)">>, placeholder => <<"3">>, type => <<"number">>, extra_class => <<>>, value => config_text(tls_cert, critical_days, Bindings, <<"3">>)})
                    ]}
                ]},
                {'div', [{id, <<"monitor-config-tcp">>}, {class, section_class(<<"tcp">>, Bindings)}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-tcp-host">>, name => <<"tcp_host">>, label => <<"Hostname or IP">>, placeholder => <<"db.internal.example">>, type => <<"text">>, extra_class => <<"wide">>, value => config_text(tcp, host, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-tcp-port">>, name => <<"tcp_port">>, label => <<"Port">>, placeholder => <<"5432">>, type => <<"number">>, extra_class => <<>>, value => config_text(tcp, port, Bindings, <<"5432">>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-tcp-banner">>, name => <<"tcp_banner_contains">>, label => <<"Banner contains (optional)">>, placeholder => <<"SSH-2.0">>, type => <<"text">>, extra_class => <<>>, value => config_text(tcp, banner_contains, Bindings, <<>>)})
                    ]}
                ]},
                {'div', [{id, <<"monitor-config-dns">>}, {class, section_class(<<"dns">>, Bindings)}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-dns-name">>, name => <<"dns_name">>, label => <<"Query name">>, placeholder => <<"example.com">>, type => <<"text">>, extra_class => <<"wide">>, value => config_text(dns, name, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, select_field, #{id => <<"monitor-dns-type">>, name => <<"dns_query_type">>, label => <<"Query type">>, values => [<<"A">>, <<"AAAA">>, <<"CNAME">>, <<"MX">>, <<"NS">>, <<"TXT">>], value => config_text(dns, query_type, Bindings, <<"A">>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-dns-expected">>, name => <<"dns_expected">>, label => <<"Expected answers, comma separated">>, placeholder => <<"192.0.2.10, 192.0.2.11">>, type => <<"text">>, extra_class => <<>>, value => config_text(dns, expected, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-dns-server">>, name => <<"dns_server">>, label => <<"DNS server IP (optional)">>, placeholder => <<"10.0.0.2">>, type => <<"text">>, extra_class => <<>>, value => config_text(dns, server, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-dns-port">>, name => <<"dns_port">>, label => <<"DNS server port">>, placeholder => <<"53">>, type => <<"number">>, extra_class => <<>>, value => config_text(dns, port, Bindings, <<"53">>)})
                    ]}
                ]},
                {'div', [{id, <<"monitor-config-leveilleur_node">>}, {class, section_class(<<"leveilleur_node">>, Bindings)}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-node-url">>, name => <<"node_url">>, label => <<"Remote Le Veilleur URL">>, placeholder => <<"https://watch.customer.example">>, type => <<"url">>, extra_class => <<"wide">>, value => config_text(leveilleur_node, url, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"monitor-node-key">>, name => <<"node_api_key">>, label => <<"Read-only API key">>, placeholder => <<"lv_...">>, type => <<"password">>, extra_class => <<>>, value => config_text(leveilleur_node, api_key, Bindings, <<>>)})
                    ]},
                    {p, [{class, <<"muted">>}], [<<"The remote instance must be reachable from this node. Its API key never appears in read responses.">>]}
                ]}
            ]},
            {section, [], [
                {'div', [{class, <<"panel-heading">>}], [
                    {h3, [], [<<"3. Alert rules">>]},
                    {button, [{type, <<"submit">>}, {name, <<"intent">>}, {value, <<"add_rule">>}, {class, <<"button secondary">>}], [<<"+ Add Alert Rule">>]}
                ]},
                {'div', [{id, <<"alert-rules-container">>}, {class, <<"rule-editor">>}], [
                    ?each(fun({Index, Rule}) ->
                        {'div', [{class, <<"rule-editor-row">>}, {az_key, maps:get(key, Rule)}], [
                            {select, [{class, <<"rule-channel">>}, {name, rule_name(Index, <<"channel">>)}, {'aria-label', <<"Alert channel">>}], [
                                ?each(fun(Channel) ->
                                    {option, [{value, Channel#alert_channel.id}, {selected, Channel#alert_channel.id =:= maps:get(channel_id, Rule)}], [Channel#alert_channel.name]}
                                end, ?get(channels))
                            ]},
                            {select, [{class, <<"rule-trigger">>}, {name, rule_name(Index, <<"trigger">>)}, {'aria-label', <<"Trigger">>}], [
                                {option, [{value, <<"down">>}, {selected, maps:get(trigger_on, Rule) =:= <<"down">>}], [<<"Down">>]},
                                {option, [{value, <<"warn">>}, {selected, maps:get(trigger_on, Rule) =:= <<"warn">>}], [<<"Warn">>]},
                                {option, [{value, <<"down,warn">>}, {selected, maps:get(trigger_on, Rule) =:= <<"down,warn">>}], [<<"Down and Warn">>]}
                            ]},
                            {input, [{type, <<"number">>}, {class, <<"rule-threshold">>}, {name, rule_name(Index, <<"threshold">>)}, {min, 1}, {value, maps:get(failure_threshold, Rule)}, {'aria-label', <<"Failure threshold">>}]},
                            {label, [], [{input, [{type, <<"checkbox">>}, {class, <<"rule-recovery">>}, {name, rule_name(Index, <<"recovery">>)}, {value, <<"true">>}, {checked, maps:get(notify_recovery, Rule)}]}, <<" Recovery">>]},
                            {input, [{type, <<"number">>}, {class, <<"rule-repeat">>}, {name, rule_name(Index, <<"repeat">>)}, {min, 0}, {value, maps:get(repeat_every_ms, Rule)}, {title, <<"Repeat every ms, 0 disables">>}]},
                            {button, [{type, <<"submit">>}, {name, <<"intent">>}, {value, <<"remove_rule:", (integer_to_binary(Index))/binary>>}, {class, <<"icon-button">>}], [<<"Remove">>]}
                        ]}
                    end, Rules)]}
                ]},
            {'div', [{class, <<"form-actions">>}], [
                {'div', [{class, <<"inline-group">>}], [
                    {button, [{type, <<"submit">>}, {name, <<"intent">>}, {value, <<"test">>}, {class, <<"button secondary">>}], [<<"Test Probe">>]},
                    {output, [{id, <<"probe-result">>}, {class, <<"mono">>}], [probe_result(?get(probe_result, undefined))]}
                ]},
                {button, [{type, <<"submit">>}, {name, <<"intent">>}, {value, <<"save">>}, {class, <<"button primary">>}], [<<"Save Monitor">>]}
            ]}
        ]}
    ]}).

form_text(Key, Bindings, Default) ->
    leveilleur_ui_form:text(Key, ?get(form, #{}), Default).

form_checked(Key, Bindings, Default) ->
    Form = ?get(form, #{}),
    case maps:is_key(Key, Form) orelse maps:is_key(atom_to_binary(Key), Form) of
        true -> leveilleur_ui_form:checked(Key, Form);
        false -> Default
    end.

config_text(Type, Key, Bindings, Default) ->
    Config = maps:get(Type, maps:get(configs, ?get(form, #{}), #{}), #{}),
    leveilleur_ui_form:text(Key, Config, Default).

config_checked(Type, Key, Bindings) ->
    Config = maps:get(Type, maps:get(configs, ?get(form, #{}), #{}), #{}),
    leveilleur_ui_form:checked(Key, Config).

section_class(Type, Bindings) ->
    case leveilleur_util:binary(?get(monitor_type)) of
        Type -> <<>>;
        _ -> <<"hidden">>
    end.

type_card(Value, Badge, Title, Subtitle, Bindings) ->
    {button, [
        {type, <<"submit">>},
        {name, <<"intent">>},
        {value, <<"type:", Value/binary>>},
        {class, case leveilleur_util:binary(?get(monitor_type)) =:= Value of true -> <<"type-card active">>; false -> <<"type-card">> end}
    ], [
        {span, [{class, <<"type-badge">>}], [Badge]},
        {strong, [], [Title]},
        {span, [{class, <<"muted">>}], [Subtitle]}
    ]}.

rule_name(Index, Suffix) ->
    <<"rule_", (integer_to_binary(Index))/binary, "_", Suffix/binary>>.

probe_result(undefined) -> <<>>;
probe_result(Result) ->
    Status = string:uppercase(maps:get(<<"status">>, Result)),
    [Status, <<" / ">>, integer_to_binary(maps:get(<<"latency_ms">>, Result)), <<"ms / ">>, maps:get(<<"reason">>, Result)].
