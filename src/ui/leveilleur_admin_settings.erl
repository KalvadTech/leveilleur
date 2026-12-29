-module(leveilleur_admin_settings).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([
    settings/1,
    smtp_input/1
]).

settings(Bindings) ->
    ?html({'div', [{class, <<"admin-stack">>}], [
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"OIDC">>]},
            {form, [{id, <<"oidc-form">>}, {class, <<"form-grid">>}, {az_submit, arizona_js:push_event(<<"save_oidc">>)}], [
                {'div', [{class, <<"field wide">>}], [
                    {label, [{for, <<"oidc-name">>}], [<<"Display name">>]},
                    {input, [{id, <<"oidc-name">>}, {name, <<"name">>}, {value, oidc(name, Bindings)}, {maxlength, 64}, {placeholder, <<"Single sign-on">>}]}
                ]},
                {'div', [{class, <<"field wide">>}], [
                    {label, [{for, <<"oidc-issuer">>}], [<<"Issuer URL">>]},
                    {input, [{id, <<"oidc-issuer">>}, {name, <<"issuer">>}, {type, <<"url">>}, {value, oidc(issuer, Bindings)}, {required, true}]}
                ]},
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"oidc-client-id">>}], [<<"Client ID">>]},
                    {input, [{id, <<"oidc-client-id">>}, {name, <<"client_id">>}, {value, oidc(client_id, Bindings)}, {required, true}]}
                ]},
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"oidc-client-secret">>}], [<<"Client secret">>]},
                    {input, [{id, <<"oidc-client-secret">>}, {name, <<"client_secret">>}, {type, <<"password">>}, {value, oidc(client_secret, Bindings)}]}
                ]},
                {'div', [{class, <<"field wide">>}], [
                    {label, [{for, <<"oidc-redirect">>}], [<<"Redirect URI">>]},
                    {input, [{id, <<"oidc-redirect">>}, {name, <<"redirect_uri">>}, {type, <<"url">>}, {value, oidc(redirect_uri, Bindings)}]}
                ]},
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"oidc-admin-group">>}], [<<"Admin group">>]},
                    {input, [{id, <<"oidc-admin-group">>}, {name, <<"admin_group">>}, {value, oidc(admin_group, Bindings)}, {placeholder, <<"admins">>}]}
                ]},
                {'div', [{class, <<"field wide">>}], [
                    {label, [{for, <<"oidc-scopes">>}], [<<"Scopes">>]},
                    {input, [{id, <<"oidc-scopes">>}, {name, <<"scopes">>}, {value, scopes_value(oidc(scopes, Bindings))}]}
                ]},
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save OIDC Settings">>]}
                ]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Local users">>]},
            {p, [{class, <<"muted">>}], [<<"Create accounts for use without OIDC. New accounts start read-only.">>]},
            {form, [{id, <<"local-user-form">>}, {class, <<"form-grid">>}, {az_submit, arizona_js:push_event(<<"create_local_user">>)}], [
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"local-new-username">>}], [<<"Username">>]},
                    {input, [{id, <<"local-new-username">>}, {name, <<"username">>}, {autocomplete, <<"off">>}, {minlength, 3}, {maxlength, 64}, {required, true}]}
                ]},
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"local-new-password">>}], [<<"Password (12 to 128 bytes)">>]},
                    {input, [{id, <<"local-new-password">>}, {name, <<"password">>}, {type, <<"password">>}, {autocomplete, <<"new-password">>}, {minlength, 12}, {maxlength, 128}, {required, true}]}
                ]},
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"local-new-password-confirmation">>}], [<<"Confirm password">>]},
                    {input, [{id, <<"local-new-password-confirmation">>}, {name, <<"password_confirmation">>}, {type, <<"password">>}, {autocomplete, <<"new-password">>}, {minlength, 12}, {maxlength, 128}, {required, true}]}
                ]},
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Create Local User">>]}
                ]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Users">>]},
            {p, [{class, <<"muted">>}], [<<"The first user is an admin. Later users start read-only. Role changes apply to active sessions immediately.">>]},
            {'div', [{class, <<"admin-list">>}], [?each(fun(User) ->
                {'div', [{class, <<"admin-row">>}], [
                    {'div', [{class, <<"admin-row-main">>}], [
                        {span, [{class, <<"avatar">>}], [user_initial(User#user.name)]},
                        {strong, [], [User#user.name]},
                        {span, [{class, <<"type-badge">>}], [user_provider(User)]},
                        {span, [{class, <<"muted">>}], [user_detail(User)]}
                    ]},
                    {select, [{name, <<"role">>}, {'aria-label', <<"User role">>}, {az_change, arizona_js:push_event(<<"update_role">>, #{<<"id">> => User#user.sub})}], [
                        {option, [{value, <<"user">>}, {selected, User#user.role =:= user}], [<<"Read only">>]},
                        {option, [{value, <<"admin">>}, {selected, User#user.role =:= admin}], [<<"Admin">>]}
                    ]}
                ]}
            end, ?get(users))]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"API keys">>]},
            {form, [{id, <<"api-key-form">>}, {class, <<"inline-form">>}, {az_submit, arizona_js:push_event(<<"create_api_key">>)}], [
                {input, [{id, <<"api-key-name">>}, {name, <<"name">>}, {placeholder, <<"Automation key name">>}, {required, true}]},
                {label, [], [{input, [{type, <<"checkbox">>}, {name, <<"scope_read">>}, {value, <<"true">>}, {checked, true}]}, <<" Read">>]},
                {label, [], [{input, [{type, <<"checkbox">>}, {name, <<"scope_write">>}, {value, <<"true">>}]}, <<" Write">>]},
                {label, [], [{input, [{type, <<"checkbox">>}, {name, <<"scope_admin">>}, {value, <<"true">>}]}, <<" Admin">>]},
                {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Create Key">>]}
            ]},
            case ?get(new_api_key, undefined) of
                undefined -> {pre, [{id, <<"api-key-result">>}, {class, <<"secret-result hidden">>}], []};
                Token -> {pre, [{id, <<"api-key-result">>}, {class, <<"secret-result">>}], [Token, <<"\n\nCopy this token now. It will not be shown again.">>]}
            end,
            {'div', [{class, <<"admin-list">>}], [?each(fun(Key) ->
                {'div', [{class, <<"admin-row">>}], [
                    {'div', [{class, <<"admin-row-main">>}], [
                        {strong, [], [Key#api_key.name]},
                        {span, [{class, <<"mono muted">>}], [iolist_to_binary(lists:join(<<", ">>, [leveilleur_util:binary(S) || S <- Key#api_key.scopes]))]}
                    ]},
                    {button, [{type, <<"button">>}, {class, <<"link-button danger">>}, {az_click, arizona_js:push_event(<<"request_delete">>, #{<<"type">> => <<"api_key">>, <<"id">> => Key#api_key.id, <<"label">> => Key#api_key.name})}], [<<"Delete">>]}
                ]}
            end, ?get(api_keys))]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Sentry">>]},
            {p, [{class, <<"muted">>}], [<<"Error reports are sanitized and sent in the background. Leave DSN empty to disable delivery.">>]},
            {form, [{id, <<"sentry-form">>}, {class, <<"form-grid">>}, {az_submit, arizona_js:push_event(<<"save_sentry">>)}], [
                {'div', [{class, <<"field wide">>}], [
                    {label, [{for, <<"sentry-dsn">>}], [<<"DSN">>]},
                    {input, [{id, <<"sentry-dsn">>}, {name, <<"dsn">>}, {type, <<"password">>}, {value, sentry(dsn, Bindings)}, {placeholder, <<"https://public-key@o0.ingest.sentry.io/0">>}]}
                ]},
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"sentry-environment">>}], [<<"Environment">>]},
                    {input, [{id, <<"sentry-environment">>}, {name, <<"environment">>}, {value, sentry(environment, Bindings)}, {required, true}]}
                ]},
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"sentry-release">>}], [<<"Release">>]},
                    {input, [{id, <<"sentry-release">>}, {name, <<"release">>}, {value, sentry(release, Bindings)}, {placeholder, <<"leveilleur@", (leveilleur_util:version())/binary>>}]},
                    {p, [{class, <<"muted">>}], [<<"Leave empty to use the running version.">>]}
                ]},
                ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"sentry-enabled">>, name => <<"enabled">>, label => <<"Enable Sentry delivery">>, checked => sentry(enabled, Bindings)}),
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save Sentry Settings">>]}
                ]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"General">>]},
            {form, [{id, <<"general-form">>}, {class, <<"admin-stack">>}, {az_submit, arizona_js:push_event(<<"save_general">>)}], [
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"setting-public-url">>}], [<<"Public URL">>]},
                    {input, [{id, <<"setting-public-url">>}, {name, <<"public_url">>}, {type, <<"url">>}, {value, maps:get(public_url, ?get(settings), <<>>)}, {placeholder, <<"https://watch.example.com">>}]},
                    {p, [{class, <<"muted">>}], [<<"Used for links in alert notifications.">>]}
                ]},
                ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"setting-wallboard-public">>, name => <<"wallboard_public">>, label => <<"Public wallboard">>, checked => maps:get(wallboard_public, ?get(settings), false)}),
                {'div', [{class, <<"field narrow">>}], [
                    {label, [{for, <<"setting-retention">>}], [<<"Check retention (hours)">>]},
                    {input, [{id, <<"setting-retention">>}, {name, <<"retention_hours">>}, {type, <<"number">>}, {min, 24}, {max, 8760}, {value, maps:get(retention_hours, ?get(settings), 24)}]},
                    {p, [{class, <<"muted">>}], [<<"Single checks older than this are deleted. More hours use more memory.">>]}
                ]},
                {'div', [{class, <<"field narrow">>}], [
                    {label, [{for, <<"setting-history-retention">>}], [<<"History retention (days)">>]},
                    {input, [{id, <<"setting-history-retention">>}, {name, <<"history_retention_days">>}, {type, <<"number">>}, {min, 1}, {max, 36500}, {value, maps:get(history_retention_days, ?get(settings), 365)}]},
                    {p, [{class, <<"muted">>}], [<<"Daily summaries older than this are deleted.">>]}
                ]},
                {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save General Settings">>]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"SMTP defaults">>]},
            {form, [{id, <<"smtp-form">>}, {class, <<"form-grid">>}, {az_submit, arizona_js:push_event(<<"save_smtp">>)}], [
                ?stateless(leveilleur_admin_ui, smtp_input, #{id => <<"smtp-relay">>, key => relay, label => <<"Relay">>, settings => ?get(settings)}),
                ?stateless(leveilleur_admin_ui, smtp_input, #{id => <<"smtp-port">>, key => port, label => <<"Port">>, settings => ?get(settings)}),
                ?stateless(leveilleur_admin_ui, smtp_input, #{id => <<"smtp-from">>, key => from, label => <<"From address">>, settings => ?get(settings)}),
                ?stateless(leveilleur_admin_ui, smtp_input, #{id => <<"smtp-to">>, key => to, label => <<"Default recipients">>, settings => ?get(settings)}),
                ?stateless(leveilleur_admin_ui, smtp_input, #{id => <<"smtp-username">>, key => username, label => <<"Username">>, settings => ?get(settings)}),
                ?stateless(leveilleur_admin_ui, smtp_input, #{id => <<"smtp-password">>, key => password, label => <<"Password">>, settings => ?get(settings)}),
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save SMTP Defaults">>]}
                ]}
            ]}
        ]}
    ]}).


user_initial(<<First/utf8, _/binary>>) -> string:uppercase(<<First/utf8>>);
user_initial(_) -> <<"U">>.

user_provider(#user{sub = <<"local:", _/binary>>}) -> <<"local">>;
user_provider(_) -> <<"oidc">>.

user_detail(#user{email = Email}) when is_binary(Email), byte_size(Email) > 0 -> Email;
user_detail(#user{sub = Sub}) -> Sub.

oidc(Key, Bindings) ->
    maps:get(Key, maps:get(oidc, ?get(settings), #{}), <<>>).

scopes_value(Scopes) when is_list(Scopes) -> iolist_to_binary(lists:join(<<" ">>, Scopes));
scopes_value(Value) -> Value.

sentry(Key, Bindings) ->
    maps:get(Key, maps:get(sentry, ?get(settings), #{}), <<>>).

smtp_input(Bindings) ->
    Id = ?get(id),
    Key = ?get(key),
    Label = ?get(label),
    Config = maps:get(smtp_defaults, ?get(settings), #{}),
    Value0 = maps:get(Key, Config, <<>>),
    Value = case Value0 of
        List when is_list(List) -> iolist_to_binary(lists:join(<<", ">>, [leveilleur_util:binary(V) || V <- List]));
        Int when is_integer(Int) -> integer_to_binary(Int);
        _ -> Value0
    end,
    ?html({'div', [{class, <<"field">>}], [
        {label, [{for, Id}], [Label]},
        {input, [{id, Id}, {name, leveilleur_util:binary(Key)}, {value, Value}]}
    ]}).
