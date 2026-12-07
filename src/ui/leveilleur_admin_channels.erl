-module(leveilleur_admin_channels).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([
    channels/1
]).

channels(Bindings) ->
    ?html({'div', [{class, <<"admin-stack">>}], [
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Alert channel editor">>]},
            {form, [{id, <<"channel-form">>}, {'data-form', <<"channel">>}, {class, <<"admin-stack">>}], [
                {input, [{type, <<"hidden">>}, {id, <<"channel-id">>}]},
                {'div', [{class, <<"form-grid">>}], [
                    ?stateless(leveilleur_admin_components, field, #{id => <<"channel-name">>, name => <<"name">>, label => <<"Name">>, placeholder => <<"Ops ntfy">>, type => <<"text">>, extra_class => <<>>}),
                    ?stateless(leveilleur_admin_components, select_field, #{id => <<"channel-medium">>, label => <<"Medium">>, values => [<<"ntfy">>, <<"email">>, <<"webhook">>]})
                ]},
                {'div', [{id, <<"channel-config-ntfy">>}, {'data-channel-section', <<"ntfy">>}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-ntfy-url">>, name => <<"url">>, label => <<"Topic URL">>, placeholder => <<"https://ntfy.example.com/ops">>, type => <<"url">>, extra_class => <<"wide">>}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-ntfy-token">>, name => <<"token">>, label => <<"Bearer token (optional)">>, placeholder => <<>>, type => <<"password">>, extra_class => <<>>}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-ntfy-priority">>, name => <<"priority">>, label => <<"Priority">>, placeholder => <<"default">>, type => <<"text">>, extra_class => <<>>}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-ntfy-tags">>, name => <<"tags">>, label => <<"Tags">>, placeholder => <<"warning">>, type => <<"text">>, extra_class => <<>>})
                    ]}
                ]},
                {'div', [{id, <<"channel-config-email">>}, {'data-channel-section', <<"email">>}, {class, <<"hidden">>}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-relay">>, name => <<"relay">>, label => <<"SMTP relay">>, placeholder => <<"smtp.example.com">>, type => <<"text">>, extra_class => <<>>}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-port">>, name => <<"port">>, label => <<"Port">>, placeholder => <<"587">>, type => <<"number">>, extra_class => <<>>}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-from">>, name => <<"from">>, label => <<"From">>, placeholder => <<"watch@example.com">>, type => <<"email">>, extra_class => <<>>}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-to">>, name => <<"to">>, label => <<"Recipients, comma separated">>, placeholder => <<"ops@example.com">>, type => <<"text">>, extra_class => <<>>}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-username">>, name => <<"username">>, label => <<"Username (optional)">>, placeholder => <<>>, type => <<"text">>, extra_class => <<>>}),
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-email-password">>, name => <<"password">>, label => <<"Password (optional)">>, placeholder => <<>>, type => <<"password">>, extra_class => <<>>}),
                        ?stateless(leveilleur_admin_components, select_field, #{id => <<"channel-email-tls">>, label => <<"STARTTLS">>, values => [<<"if_available">>, <<"always">>, <<"never">>]}),
                        ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"channel-email-ssl">>, label => <<"Implicit TLS">>, checked => false})
                    ]}
                ]},
                {'div', [{id, <<"channel-config-webhook">>}, {'data-channel-section', <<"webhook">>}, {class, <<"hidden">>}], [
                    {'div', [{class, <<"form-grid">>}], [
                        ?stateless(leveilleur_admin_components, field, #{id => <<"channel-webhook-url">>, name => <<"url">>, label => <<"Webhook URL">>, placeholder => <<"https://hooks.example.com/leveilleur">>, type => <<"url">>, extra_class => <<"wide">>}),
                        ?stateless(leveilleur_admin_components, textarea_field, #{id => <<"channel-webhook-headers">>, label => <<"Headers, one Name: value per line">>, placeholder => <<"X-Api-Key: ...">>})
                    ]}
                ]},
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save Channel">>]},
                    {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {'data-action', <<"new-channel">>}], [<<"Reset">>]}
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
                        {button, [{type, <<"button">>}, {class, <<"link-button">>}, {'data-action', <<"test-channel">>}, {'data-id', Channel#alert_channel.id}], [<<"Send Test">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button">>}, {'data-action', <<"edit-channel">>}, {'data-id', Channel#alert_channel.id}], [<<"Edit">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button danger">>}, {'data-action', <<"delete-channel">>}, {'data-id', Channel#alert_channel.id}], [<<"Delete">>]}
                    ]}
                ]}
            end, ?get(channels))]}
        ]}
    ]}).
