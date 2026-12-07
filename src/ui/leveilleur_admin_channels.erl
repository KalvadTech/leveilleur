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
                    leveilleur_admin_components:field(<<"channel-name">>, <<"name">>, <<"Name">>, <<"Ops ntfy">>, <<"text">>, <<>>),
                    leveilleur_admin_components:select_field(<<"channel-medium">>, <<"Medium">>, [<<"ntfy">>, <<"email">>, <<"webhook">>])
                ]},
                {'div', [{id, <<"channel-config-ntfy">>}, {'data-channel-section', <<"ntfy">>}], [
                    {'div', [{class, <<"form-grid">>}], [
                        leveilleur_admin_components:field(<<"channel-ntfy-url">>, <<"url">>, <<"Topic URL">>, <<"https://ntfy.example.com/ops">>, <<"url">>, <<"wide">>),
                        leveilleur_admin_components:field(<<"channel-ntfy-token">>, <<"token">>, <<"Bearer token (optional)">>, <<>>, <<"password">>, <<>>),
                        leveilleur_admin_components:field(<<"channel-ntfy-priority">>, <<"priority">>, <<"Priority">>, <<"default">>, <<"text">>, <<>>),
                        leveilleur_admin_components:field(<<"channel-ntfy-tags">>, <<"tags">>, <<"Tags">>, <<"warning">>, <<"text">>, <<>>)
                    ]}
                ]},
                {'div', [{id, <<"channel-config-email">>}, {'data-channel-section', <<"email">>}, {class, <<"hidden">>}], [
                    {'div', [{class, <<"form-grid">>}], [
                        leveilleur_admin_components:field(<<"channel-email-relay">>, <<"relay">>, <<"SMTP relay">>, <<"smtp.example.com">>, <<"text">>, <<>>),
                        leveilleur_admin_components:field(<<"channel-email-port">>, <<"port">>, <<"Port">>, <<"587">>, <<"number">>, <<>>),
                        leveilleur_admin_components:field(<<"channel-email-from">>, <<"from">>, <<"From">>, <<"watch@example.com">>, <<"email">>, <<>>),
                        leveilleur_admin_components:field(<<"channel-email-to">>, <<"to">>, <<"Recipients, comma separated">>, <<"ops@example.com">>, <<"text">>, <<>>),
                        leveilleur_admin_components:field(<<"channel-email-username">>, <<"username">>, <<"Username (optional)">>, <<>>, <<"text">>, <<>>),
                        leveilleur_admin_components:field(<<"channel-email-password">>, <<"password">>, <<"Password (optional)">>, <<>>, <<"password">>, <<>>),
                        leveilleur_admin_components:select_field(<<"channel-email-tls">>, <<"STARTTLS">>, [<<"if_available">>, <<"always">>, <<"never">>]),
                        leveilleur_admin_components:checkbox_field(<<"channel-email-ssl">>, <<"Implicit TLS">>, false)
                    ]}
                ]},
                {'div', [{id, <<"channel-config-webhook">>}, {'data-channel-section', <<"webhook">>}, {class, <<"hidden">>}], [
                    {'div', [{class, <<"form-grid">>}], [
                        leveilleur_admin_components:field(<<"channel-webhook-url">>, <<"url">>, <<"Webhook URL">>, <<"https://hooks.example.com/leveilleur">>, <<"url">>, <<"wide">>),
                        leveilleur_admin_components:textarea_field(<<"channel-webhook-headers">>, <<"Headers, one Name: value per line">>, <<"X-Api-Key: ...">>)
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
