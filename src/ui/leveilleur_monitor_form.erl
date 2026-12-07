-module(leveilleur_monitor_form).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([render/1]).

render(Bindings) ->
    ?html({section, [{class, <<"panel">>}], [
        {form, [{id, <<"monitor-form">>}, {'data-form', <<"monitor">>}, {class, <<"admin-stack">>}], [
            {input, [{type, <<"hidden">>}, {id, <<"monitor-id">>}]},
            {section, [], [
                {h3, [], [<<"1. Common settings">>]},
                {'div', [{class, <<"form-grid panel inset">>}], [
                    field(<<"monitor-name">>, <<"name">>, <<"Monitor Name">>, <<"Stripe Webhook Ingest">>, <<"text">>, <<"wide">>),
                    {'div', [{class, <<"field">>}], [
                        {label, [{for, <<"monitor-project">>}], [<<"Project">>]},
                        {select, [{id, <<"monitor-project">>}, {name, <<"project_slug">>}], [?each(fun project_option/1, ?get(projects))]}
                    ]},
                    field(<<"monitor-interval">>, <<"interval_ms">>, <<"Interval (ms)">>, <<"30000">>, <<"number">>, <<>>),
                    field(<<"monitor-timeout">>, <<"timeout_ms">>, <<"Timeout (ms)">>, <<"5000">>, <<"number">>, <<>>),
                    checkbox_field(<<"monitor-status-page">>, <<"Show on project status page">>, true),
                    checkbox_field(<<"monitor-enabled">>, <<"Enabled">>, true)
                ]}
            ]},
            {section, [], [
                {h3, [], [<<"2. Monitor type">>]},
                {'div', [{class, <<"type-grid">>}], [
                    type_card(<<"http">>, <<"HTTP">>, <<"HTTP / HTTPS">>, <<"Status, latency, and body">>, true),
                    type_card(<<"tls_cert">>, <<"TLS">>, <<"TLS Certificate">>, <<"Expiry and chain health">>, false),
                    type_card(<<"leveilleur_node">>, <<"NODE">>, <<"Le Veilleur">>, <<"Remote instance health">>, false),
                    {'div', [{class, <<"type-card disabled">>}], [
                        {span, [{class, <<"type-badge">>}], [<<"TCP">>]},
                        {strong, [], [<<"TCP Port">>]},
                        {span, [{class, <<"muted">>}], [<<"Soon">>]}
                    ]}
                ]}
            ]},
            {section, [{class, <<"panel inset">>}], [
                {'div', [{id, <<"monitor-config-http">>}, {'data-config-section', <<"http">>}], [
                    {'div', [{class, <<"form-grid">>}], [
                        field(<<"monitor-http-url">>, <<"url">>, <<"Target URL">>, <<"https://api.example.com/health">>, <<"url">>, <<"wide">>),
                        field(<<"monitor-http-status">>, <<"expected_status">>, <<"Expected Status">>, <<"200">>, <<"text">>, <<>>),
                        select_field(<<"monitor-http-method">>, <<"Method">>, [<<"GET">>, <<"HEAD">>, <<"POST">>, <<"PUT">>, <<"PATCH">>, <<"DELETE">>]),
                        field(<<"monitor-http-body-contains">>, <<"body_contains">>, <<"Body Contains (optional)">>, <<"status:ok">>, <<"text">>, <<>>),
                        textarea_field(<<"monitor-http-headers">>, <<"Headers, one Name: value per line">>, <<"Authorization: Bearer ...">>),
                        textarea_field(<<"monitor-http-body">>, <<"Request body (optional)">>, <<>>),
                        checkbox_field(<<"monitor-http-follow">>, <<"Follow redirects">>, false)
                    ]}
                ]},
                {'div', [{id, <<"monitor-config-tls_cert">>}, {'data-config-section', <<"tls_cert">>}, {class, <<"hidden">>}], [
                    {'div', [{class, <<"form-grid">>}], [
                        field(<<"monitor-tls-host">>, <<"host">>, <<"Hostname">>, <<"checkout.example.com">>, <<"text">>, <<"wide">>),
                        field(<<"monitor-tls-resolve">>, <<"resolve_to">>, <<"Resolve to IP (optional)">>, <<"10.2.10.10">>, <<"text">>, <<>>),
                        field(<<"monitor-tls-port">>, <<"port">>, <<"Port">>, <<"443">>, <<"number">>, <<>>),
                        field(<<"monitor-tls-warn">>, <<"warn_days">>, <<"Warn Threshold (Days)">>, <<"14">>, <<"number">>, <<>>),
                        field(<<"monitor-tls-critical">>, <<"critical_days">>, <<"Critical Threshold (Days)">>, <<"3">>, <<"number">>, <<>>)
                    ]}
                ]},
                {'div', [{id, <<"monitor-config-leveilleur_node">>}, {'data-config-section', <<"leveilleur_node">>}, {class, <<"hidden">>}], [
                    {'div', [{class, <<"form-grid">>}], [
                        field(<<"monitor-node-url">>, <<"url">>, <<"Remote Le Veilleur URL">>, <<"https://watch.customer.example">>, <<"url">>, <<"wide">>),
                        field(<<"monitor-node-key">>, <<"api_key">>, <<"Read-only API key">>, <<"lv_...">>, <<"password">>, <<>>)
                    ]},
                    {p, [{class, <<"muted">>}], [<<"The remote instance must be reachable from this node. Its API key never appears in read responses.">>]}
                ]}
            ]},
            {section, [], [
                {'div', [{class, <<"panel-heading">>}], [
                    {h3, [], [<<"3. Alert rules">>]},
                    {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {'data-action', <<"add-rule">>}], [<<"+ Add Alert Rule">>]}
                ]},
                {'div', [{id, <<"alert-rules-container">>}, {class, <<"rule-editor">>}], []},
                {template, [{id, <<"alert-rule-template">>}], [
                    {'div', [{class, <<"rule-editor-row">>}], [
                        {select, [{class, <<"rule-channel">>}, {'aria-label', <<"Alert channel">>}], [?each(fun channel_option/1, ?get(channels))]},
                        {select, [{class, <<"rule-trigger">>}, {'aria-label', <<"Trigger">>}], [
                            {option, [{value, <<"down">>}], [<<"Down">>]},
                            {option, [{value, <<"warn">>}], [<<"Warn">>]},
                            {option, [{value, <<"down,warn">>}], [<<"Down and Warn">>]}
                        ]},
                        {input, [{type, <<"number">>}, {class, <<"rule-threshold">>}, {min, 1}, {value, 1}, {'aria-label', <<"Failure threshold">>}]},
                        {label, [], [{input, [{type, <<"checkbox">>}, {class, <<"rule-recovery">>}, {checked, true}]}, <<" Recovery">>]},
                        {input, [{type, <<"number">>}, {class, <<"rule-repeat">>}, {min, 0}, {value, 0}, {title, <<"Repeat every ms, 0 disables">>}]},
                        {button, [{type, <<"button">>}, {class, <<"icon-button">>}, {'data-action', <<"remove-rule">>}], [<<"Remove">>]}
                    ]}
                ]}
            ]},
            {'div', [{class, <<"form-actions">>}], [
                {'div', [{class, <<"inline-group">>}], [
                    {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {'data-action', <<"test-probe">>}], [<<"Test Probe">>]},
                    {output, [{id, <<"probe-result">>}, {class, <<"mono">>}], []}
                ]},
                {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save Monitor">>]}
            ]}
        ]}
    ]}).

type_card(Value, Badge, Title, Subtitle, Active) ->
    {button, [{type, <<"button">>}, {class, case Active of true -> <<"type-card active">>; false -> <<"type-card">> end}, {'data-monitor-type', Value}], [
        {span, [{class, <<"type-badge">>}], [Badge]},
        {strong, [], [Title]},
        {span, [{class, <<"muted">>}], [Subtitle]}
    ]}.

field(Id, Name, Label, Placeholder, Type, ExtraClass) ->
    {'div', [{class, <<"field ", ExtraClass/binary>>}], [
        {label, [{for, Id}], [Label]},
        {input, [{id, Id}, {name, Name}, {type, Type}, {placeholder, Placeholder}]}
    ]}.

select_field(Id, Label, Values) ->
    {'div', [{class, <<"field">>}], [
        {label, [{for, Id}], [Label]},
        {select, [{id, Id}], [?each(fun option/1, Values)]}
    ]}.

option(Value) ->
    {option, [{value, Value}], [Value]}.

textarea_field(Id, Label, Placeholder) ->
    {'div', [{class, <<"field wide">>}], [
        {label, [{for, Id}], [Label]},
        {textarea, [{id, Id}, {placeholder, Placeholder}, {rows, 3}], []}
    ]}.

checkbox_field(Id, Label, Checked) ->
    {label, [{class, <<"checkbox-field">>}], [
        {input, [{id, Id}, {type, <<"checkbox">>}, {checked, Checked}]},
        {span, [], [Label]}
    ]}.

project_option(Project) ->
    {option, [{value, Project#project.slug}], [Project#project.name]}.

channel_option(Channel) ->
    {option, [{value, Channel#alert_channel.id}], [Channel#alert_channel.name]}.
