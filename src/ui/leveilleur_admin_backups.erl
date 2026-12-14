-module(leveilleur_admin_backups).
-include_lib("arizona/include/arizona_stateless.hrl").

-export([backups/1, confirm_restore/1]).

backups(Bindings) ->
    Settings = maps:merge(leveilleur_backup_config:default(), maps:get(backup, ?get(settings), #{})),
    Status = ?get(backup),
    Form = ?get(backup_form, undefined),
    Operation = maps:get(operation, Status, idle),
    Busy = Operation =/= idle,
    ?html({'div', [{class, <<"admin-stack">>}], [
        {form, [{id, <<"backup-form">>}, {class, <<"admin-stack">>}, {az_submit, arizona_js:push_event(<<"save_backup">>)}], [
            {section, [{class, <<"panel">>}], [
                {h2, [], [<<"S3 storage">>]},
                {p, [{class, <<"muted">>}], [<<"Use an S3-compatible bucket. Secret fields keep their current value when left empty.">>]},
                {'div', [{class, <<"form-grid">>}], [
                    field(<<"backup-endpoint">>, <<"endpoint">>, <<"Endpoint">>, value(endpoint, Settings, Form), <<"text">>, <<"https://s3.eu-west-3.amazonaws.com">>, <<"wide">>),
                    field(<<"backup-region">>, <<"region">>, <<"Region">>, value(region, Settings, Form), <<"text">>, <<"eu-west-3">>, <<>>),
                    field(<<"backup-bucket">>, <<"bucket">>, <<"Bucket">>, value(bucket, Settings, Form), <<"text">>, <<"my-backups">>, <<>>),
                    field(<<"backup-prefix">>, <<"prefix">>, <<"Prefix">>, value(prefix, Settings, Form), <<"text">>, <<"leveilleur/production">>, <<>>),
                    field(<<"backup-access-key">>, <<"access_key_id">>, <<"Access key ID">>, value(access_key_id, Settings, Form), <<"password">>, <<>>, <<>>),
                    field(<<"backup-secret-key">>, <<"secret_access_key">>, <<"Secret access key">>, value(secret_access_key, Settings, Form), <<"password">>, <<>>, <<>>),
                    field(<<"backup-session-token">>, <<"session_token">>, <<"Session token (optional)">>, value(session_token, Settings, Form), <<"password">>, <<>>, <<"wide">>),
                    ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"backup-path-style">>, name => <<"path_style">>, label => <<"Use path-style S3 URLs">>, checked => boolean(path_style, Settings, Form)})
                ]}
            ]},
            {section, [{class, <<"panel">>}], [
                {h2, [], [<<"Schedule and retention">>]},
                {p, [{class, <<"muted">>}], [<<"Cron uses five fields and UTC: minute, hour, day of month, month, day of week.">>]},
                {'div', [{class, <<"form-grid">>}], [
                    field(<<"backup-cron">>, <<"cron">>, <<"Cron expression">>, value(cron, Settings, Form), <<"text">>, <<"0 2 * * *">>, <<>>),
                    field(<<"backup-retention">>, <<"retention_days">>, <<"Remote retention (days)">>, value(retention_days, Settings, Form), <<"number">>, <<"30">>, <<>>),
                    ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"backup-schedule-enabled">>, name => <<"schedule_enabled">>, label => <<"Enable scheduled backups">>, checked => boolean(schedule_enabled, Settings, Form)})
                ]},
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save Backup Settings">>]}
                ]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Backup status">>]},
            {'div', [{class, <<"admin-row">>}], [
                {'div', [{class, <<"admin-row-main">>}], [
                    {strong, [], [<<"Current operation">>]},
                    {span, [{class, <<"type-badge">>}], [leveilleur_util:binary(Operation)]},
                    {span, [{class, <<"muted">>}], [<<"Next run: ">>, text(maps:get(next_run_at, Status, undefined), <<"Not scheduled">>)]}
                ]}
            ]},
            result_row(<<"Last backup">>, maps:get(last_backup, Status, undefined)),
            result_row(<<"Last restore">>, maps:get(last_restore, Status, undefined)),
            result_row(<<"Last connection test">>, maps:get(last_test, Status, undefined)),
            {'div', [{class, <<"form-actions">>}], [
                {button, [{type, <<"button">>}, {class, <<"button primary">>}, {disabled, Busy}, {az_click, arizona_js:push_event(<<"backup_now">>)}], [<<"Back Up Now">>]},
                {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {disabled, Busy}, {az_click, arizona_js:push_event(<<"test_backup_connection">>)}], [<<"Test Connection">>]},
                {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {disabled, Busy}, {az_click, arizona_js:push_event(<<"refresh_backups">>)}], [<<"Refresh Archives">>]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Remote archives">>]},
            case maps:get(archives_error, Status, undefined) of
                undefined -> <<>>;
                Error -> {p, [{class, <<"danger">>}], [Error]}
            end,
            case maps:get(archives, Status, []) of
                [] -> {p, [{class, <<"muted">>}], [<<"No backup archives found.">>]};
                Archives -> {'div', [{class, <<"admin-list">>}], [?each(fun(Archive) -> archive_row(Archive, Busy) end, Archives)]}
            end
        ]}
    ]}).

confirm_restore(Bindings) ->
    ?html({dialog, [{id, <<"confirm-restore">>}, {class, <<"confirm-dialog">>}], [
        case ?get(confirm_restore, undefined) of
            undefined -> <<>>;
            Key ->
                {'div', [{class, <<"admin-stack">>}], [
                    {h2, [], [<<"Confirm restore">>]},
                    {p, [], [<<"Restore this archive? Current monitoring data will be replaced and the service will disconnect briefly.">>]},
                    {pre, [{class, <<"break-all">>}], [Key]},
                    {'div', [{class, <<"form-actions">>}], [
                        {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {az_click, arizona_js:push_event(<<"cancel_restore">>)}], [<<"Cancel">>]},
                        {button, [{type, <<"button">>}, {class, <<"button danger-button">>}, {az_click, arizona_js:push_event(<<"confirm_restore">>, #{<<"key">> => Key})}], [<<"Restore Archive">>]}
                    ]}
                ]}
        end
    ]}).

archive_row(Archive, Busy) ->
    ?html({'div', [{class, <<"admin-row">>}], [
        {'div', [{class, <<"admin-row-main">>}], [
            {'div', [], [
                {strong, [{class, <<"mono break-all">>}], [maps:get(name, Archive)]},
                {'div', [{class, <<"muted">>}], [
                    text(maps:get(created_at, Archive, <<>>), <<"-">>),
                    <<" | Version ">>, text(maps:get(application_version, Archive, <<>>), <<"-">>),
                    <<" | ">>, format_size(maps:get(size, Archive, 0)),
                    <<" | SHA-256 ">>, short_sha(maps:get(sha256, Archive, <<>>))
                ]}
            ]}
        ]},
        {button, [{type, <<"button">>}, {class, <<"button danger-button">>}, {disabled, Busy}, {az_click, arizona_js:push_event(<<"request_restore">>, #{<<"key">> => maps:get(key, Archive)})}], [<<"Restore">>]}
    ]}).

result_row(Label, Result) ->
    ?html({'div', [{class, <<"admin-row">>}], [
        {'div', [{class, <<"admin-row-main">>}], [
            {strong, [], [Label]},
            case Result of
                undefined -> {span, [{class, <<"muted">>}], [<<"No runs yet">>]};
                _ ->
                    {span, [{class, case maps:get(status, Result) of ok -> <<"up-text">>; _ -> <<"danger">> end}], [
                        result_text(Result)
                    ]}
            end
        ]}
    ]}).

result_text(Result) ->
    Time = text(maps:get(finished_at, Result, undefined), <<>>),
    case maps:get(status, Result) of
        ok ->
            Detail = case Result of
                #{remote := #{name := Name}} -> <<" - ", Name/binary>>;
                #{safety := Safety} -> <<" - Pre-restore copy: ", Safety/binary>>;
                _ -> <<>>
            end,
            <<"Succeeded at ", Time/binary, Detail/binary>>;
        _ -> <<"Failed at ", Time/binary, " - ", (maps:get(error, Result, <<"Unknown error">>))/binary>>
    end.

field(Id, Name, Label, Value, Type, Placeholder, Class) ->
    ?stateless(leveilleur_admin_components, field, #{
        id => Id,
        name => Name,
        label => Label,
        value => Value,
        type => Type,
        placeholder => Placeholder,
        extra_class => Class
    }).

value(Key, Settings, Form) when is_map(Form) ->
    case maps:get(leveilleur_util:binary(Key), Form, undefined) of
        undefined -> maps:get(Key, Settings);
        Value -> Value
    end;
value(Key, Settings, _Form) -> maps:get(Key, Settings).

boolean(Key, Settings, Form) when is_map(Form) ->
    case maps:is_key(leveilleur_util:binary(Key), Form) of
        true -> leveilleur_ui_form:checked(Key, Form);
        false -> maps:get(Key, Settings)
    end;
boolean(Key, Settings, _Form) -> maps:get(Key, Settings).

text(undefined, Default) -> Default;
text(<<>>, Default) -> Default;
text(Value, _Default) -> leveilleur_util:binary(Value).

format_size(Size) when Size >= 1073741824 -> <<(integer_to_binary(Size div 1073741824))/binary, " GiB">>;
format_size(Size) when Size >= 1048576 -> <<(integer_to_binary(Size div 1048576))/binary, " MiB">>;
format_size(Size) when Size >= 1024 -> <<(integer_to_binary(Size div 1024))/binary, " KiB">>;
format_size(Size) -> <<(integer_to_binary(Size))/binary, " B">>.

short_sha(<<First:12/binary, _/binary>>) -> First;
short_sha(<<>>) -> <<"-">>;
short_sha(Value) -> Value.
