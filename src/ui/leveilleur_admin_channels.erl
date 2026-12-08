-module(leveilleur_admin_channels).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([channels/1, notification_preview/1]).

channels(Bindings) ->
    Monitors = arizona_stream:to_list(?get(monitors, leveilleur_ui:stream([]))),
    ?html({'div', [{class, <<"admin-stack">>}], [
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Alert channel editor">>]},
            {form, [{id, <<"channel-form">>}, {class, <<"admin-stack">>}, {az_submit, arizona_js:push_event(<<"save_channel">>)}], [
                {'div', [{class, <<"form-grid">>}], [
                    ?stateless(leveilleur_admin_components, field, #{id => <<"channel-name">>, name => <<"name">>, label => <<"Name">>, placeholder => <<"Ops ntfy">>, type => <<"text">>, extra_class => <<>>, value => form_text(name, Bindings, <<>>)}),
                    ?stateless(leveilleur_admin_components, select_field, #{id => <<"channel-medium">>, name => <<"medium">>, label => <<"Medium">>, values => [<<"ntfy">>, <<"email">>, <<"webhook">>], value => form_text(medium, Bindings, <<"ntfy">>), change => arizona_js:push_event(<<"channel_medium">>)})
                ]},
                {'div', [{id, <<"channel-config-ntfy">>}, {class, section_class(<<"ntfy">>, Bindings)}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-ntfy-url">>, name => <<"ntfy_url">>, label => <<"Topic URL">>, placeholder => <<"https://ntfy.example.com/ops">>, type => <<"url">>, extra_class => <<"wide">>, value => form_text(ntfy_url, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-ntfy-token">>, name => <<"ntfy_token">>, label => <<"Bearer token (optional)">>, placeholder => <<>>, type => <<"password">>, extra_class => <<>>, value => form_text(ntfy_token, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-ntfy-priority">>, name => <<"ntfy_priority">>, label => <<"Priority">>, placeholder => <<"default">>, type => <<"text">>, extra_class => <<>>, value => form_text(ntfy_priority, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-ntfy-tags">>, name => <<"ntfy_tags">>, label => <<"Tags">>, placeholder => <<"warning">>, type => <<"text">>, extra_class => <<>>, value => form_text(ntfy_tags, Bindings, <<>>)})
                    ]}
                ]},
                {'div', [{id, <<"channel-config-email">>}, {class, section_class(<<"email">>, Bindings)}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-relay">>, name => <<"email_relay">>, label => <<"SMTP relay">>, placeholder => <<"smtp.example.com">>, type => <<"text">>, extra_class => <<>>, value => form_text(email_relay, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-port">>, name => <<"email_port">>, label => <<"Port">>, placeholder => <<"587">>, type => <<"number">>, extra_class => <<>>, value => form_text(email_port, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-from">>, name => <<"email_from">>, label => <<"From">>, placeholder => <<"watch@example.com">>, type => <<"email">>, extra_class => <<>>, value => form_text(email_from, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-to">>, name => <<"email_to">>, label => <<"Recipients, comma separated">>, placeholder => <<"ops@example.com">>, type => <<"text">>, extra_class => <<>>, value => form_text(email_to, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-username">>, name => <<"email_username">>, label => <<"Username (optional)">>, placeholder => <<>>, type => <<"text">>, extra_class => <<>>, value => form_text(email_username, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-password">>, name => <<"email_password">>, label => <<"Password (optional)">>, placeholder => <<>>, type => <<"password">>, extra_class => <<>>, value => form_text(email_password, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, select_field, #{id => <<"channel-email-tls">>, name => <<"email_tls">>, label => <<"STARTTLS">>, values => [<<"if_available">>, <<"always">>, <<"never">>], value => form_text(email_tls, Bindings, <<"if_available">>)}),
                        ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"channel-email-ssl">>, name => <<"email_ssl">>, label => <<"Implicit TLS">>, checked => form_checked(email_ssl, Bindings)})
                    ]}
                ]},
                {'div', [{id, <<"channel-config-webhook">>}, {class, section_class(<<"webhook">>, Bindings)}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-webhook-url">>, name => <<"webhook_url">>, label => <<"Webhook URL">>, placeholder => <<"https://hooks.example.com/leveilleur">>, type => <<"url">>, extra_class => <<"wide">>, value => form_text(webhook_url, Bindings, <<>>)}),
                        ?stateless(leveilleur_admin_components, textarea_field, #{id => <<"channel-webhook-headers">>, name => <<"webhook_headers">>, label => <<"Headers, one Name: value per line">>, placeholder => <<"X-Api-Key: ...">>, value => form_text(webhook_headers, Bindings, <<>>)})
                    ]}
                ]},
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save Channel">>]},
                    {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {az_click, arizona_js:push_event(<<"reset_channel">>)}], [<<"Reset">>]}
                ]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Reusable channels">>]},
            {'div', [{class, <<"admin-list">>}], [?each(fun(Channel) ->
                {'div', [{class, <<"admin-row">>}], [
                    {'div', [{class, <<"admin-row-main">>}], [
                        {strong, [], [Channel#alert_channel.name]},
                        {span, [{class, <<"type-badge">>}], [leveilleur_util:binary(Channel#alert_channel.medium)]}
                    ]},
                    {'div', [{class, <<"row-actions">>}], [
                        {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"preview_channel">>, #{<<"id">> => Channel#alert_channel.id})}], [<<"Preview">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"test_channel">>, #{<<"id">> => Channel#alert_channel.id})}], [<<"Send Test">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"edit_channel">>, #{<<"id">> => Channel#alert_channel.id})}], [<<"Edit">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button danger">>}, {az_click, arizona_js:push_event(<<"request_delete">>, #{<<"type">> => <<"channel">>, <<"id">> => Channel#alert_channel.id, <<"label">> => Channel#alert_channel.name})}], [<<"Delete">>]}
                    ]}
                ]}
            end, ?get(channels))]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Notification preview">>]},
            {p, [{class, <<"muted">>}], [<<"Render the exact alert templates without sending a notification.">>]},
            {form, [{id, <<"channel-preview-form">>}, {class, <<"form-grid">>}, {az_submit, arizona_js:push_event(<<"preview_channel">>)}], [
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"preview-channel">>}], [<<"Channel">>]},
                    {select, [{id, <<"preview-channel">>}, {name, <<"channel_id">>}], [
                        ?each(fun(Channel) ->
                            {option, [{value, Channel#alert_channel.id}, {selected, Channel#alert_channel.id =:= preview_text(channel_id, Bindings, <<>>)}], [Channel#alert_channel.name]}
                        end, ?get(channels))
                    ]}
                ]},
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"preview-monitor">>}], [<<"Monitor">>]},
                    {select, [{id, <<"preview-monitor">>}, {name, <<"monitor_id">>}], [
                        ?each(fun(Monitor) ->
                            {option, [{value, maps:get(id, Monitor)}, {selected, maps:get(id, Monitor) =:= preview_text(monitor_id, Bindings, <<>>)}], [maps:get(name, Monitor)]}
                        end, Monitors)
                    ]}
                ]},
                ?stateless(leveilleur_admin_components, select_field, #{id => <<"preview-kind">>, name => <<"kind">>, label => <<"Event">>, values => [<<"alert">>, <<"recovery">>, <<"test">>], value => preview_text(kind, Bindings, <<"alert">>)}),
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button secondary">>}], [<<"Render Preview">>]}
                ]}
            ]},
            ?stateless(leveilleur_admin_channels, notification_preview, #{preview => ?get(preview, undefined)})
        ]}
    ]}).

notification_preview(Bindings) ->
    ?html(case ?get(preview, undefined) of
        undefined -> <<>>;
        Preview ->
            {'div', [{class, <<"notification-preview">>}], [
                {'div', [{class, <<"section-heading">>}], [
                    {'div', [], [
                        {h3, [], [maps:get(<<"channel_name">>, Preview)]},
                        {p, [{class, <<"mono muted">>}], [case maps:get(<<"medium">>, Preview) of
                            <<"email">> -> maps:get(<<"subject">>, Preview);
                            _ -> maps:get(<<"title">>, Preview)
                        end]}
                    ]},
                    {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"close_preview">>)}], [<<"Close">>]}
                ]},
                case maps:get(<<"medium">>, Preview) of
                    <<"email">> ->
                        {'div', [], [
                            {'div', [{class, <<"alert-preview-frame">>}], [?raw(maps:get(<<"html">>, Preview))]},
                            {details, [], [
                                {summary, [], [<<"Text version">>]},
                                {pre, [{class, <<"notification-source">>}], [maps:get(<<"text">>, Preview)]}
                            ]}
                        ]};
                    <<"ntfy">> ->
                        {pre, [{class, <<"notification-source">>}], [maps:get(<<"markdown">>, Preview)]};
                    <<"webhook">> ->
                        {pre, [{class, <<"notification-source">>}], [maps:get(<<"json">>, Preview)]}
                end,
                {p, [{class, <<"muted">>}], [<<"Preview only. No notification was sent.">>]}
            ]}
    end).

preview_text(Key, Bindings, Default) ->
    leveilleur_ui_form:text(Key, ?get(preview_form, #{}), Default).

form_text(Key, Bindings, Default) ->
    leveilleur_ui_form:text(Key, ?get(form, #{}), Default).

form_checked(Key, Bindings) ->
    leveilleur_ui_form:checked(Key, ?get(form, #{})).

section_class(Medium, Bindings) ->
    case form_text(medium, Bindings, <<"ntfy">>) of
        Medium -> <<>>;
        _ -> <<"hidden">>
    end.
