-module(leveilleur_admin_events).

-include("leveilleur.hrl").

-export([handle/3, refresh/1, clear_toast/2]).

handle(Event, Payload, Bindings) ->
    case leveilleur_ui:authorization(Bindings) of
        admin -> authorized(Event, Payload, Bindings);
        user -> {leveilleur_ui:refresh_auth(Bindings), #{}, []};
        unauthorized -> {leveilleur_ui:refresh_auth(Bindings), #{}, [arizona_js:reload()]}
    end.

authorized(<<"dismiss_toast">>, _Payload, Bindings) ->
    {Bindings#{toast => undefined, toast_ref => undefined}, #{}, []};
authorized(<<"request_delete">>, #{<<"type">> := Type, <<"id">> := Id, <<"label">> := Label}, Bindings) ->
    State = Bindings#{confirm_delete => {Type, Id, Label}},
    {State, #{}, [arizona_js:show_modal(<<"#confirm-delete">>)]};
authorized(<<"cancel_delete">>, _Payload, Bindings) ->
    {Bindings#{confirm_delete => undefined}, #{}, [arizona_js:close_modal(<<"#confirm-delete">>)]};
authorized(<<"confirm_delete">>, #{<<"type">> := Type, <<"id">> := Id}, Bindings) ->
    Result = delete(Type, Id),
    close_dialog(finish(Result, Bindings#{confirm_delete => undefined}, <<"Deleted">>));
authorized(<<"toggle_monitor">>, #{<<"id">> := Id}, Bindings) ->
    Result = case leveilleur_service:get_monitor(Id) of
        {ok, #monitor{enabled = true}} -> leveilleur_service:pause_monitor(Id);
        {ok, #monitor{enabled = false}} -> leveilleur_service:resume_monitor(Id);
        {error, not_found} = Error -> Error
    end,
    finish(Result, Bindings, <<"Monitor updated">>);
authorized(<<"edit_project">>, #{<<"id">> := Slug}, Bindings) ->
    case leveilleur_service:get_project(Slug) of
        {ok, Project} ->
            Form = #{
                slug => Project#project.slug,
                name => Project#project.name,
                public => Project#project.public,
                display_mode => leveilleur_util:binary(Project#project.display_mode)
            },
            State = Bindings#{editing_project => Slug, project_form => Form},
            {State, #{}, [arizona_js:scroll_to(<<"#project-form">>)]};
        {error, not_found} -> failure(Bindings, not_found)
    end;
authorized(<<"reset_project">>, _Payload, Bindings) ->
    {reset_project(Bindings), #{}, []};
authorized(<<"save_project">>, Payload, Bindings) ->
    Input = Payload#{<<"public">> => leveilleur_ui_form:checked(public, Payload)},
    Result = case maps:get(editing_project, Bindings, undefined) of
        undefined -> leveilleur_service:create_project(Input);
        Slug -> leveilleur_service:update_project(Slug, Input)
    end,
    case Result of
        {ok, _} -> success(reset_project(Bindings), <<"Project saved">>);
        {error, Reason} -> failure(Bindings#{project_form => Input}, Reason)
    end;
authorized(<<"channel_medium">>, #{<<"value">> := Medium}, Bindings) ->
    Form = maps:get(channel_form, Bindings, #{}),
    {Bindings#{channel_form => Form#{medium => Medium}}, #{}, []};
authorized(<<"edit_channel">>, #{<<"id">> := Id}, Bindings) ->
    case leveilleur_service:get_alert_channel(Id) of
        {ok, Channel} ->
            State = Bindings#{editing_channel => Id, channel_form => channel_form(Channel)},
            {State, #{}, [arizona_js:scroll_to(<<"#channel-form">>)]};
        {error, not_found} -> failure(Bindings, not_found)
    end;
authorized(<<"reset_channel">>, _Payload, Bindings) ->
    {reset_channel(Bindings), #{}, []};
authorized(<<"save_channel">>, Payload, Bindings) ->
    Input = #{
        <<"name">> => leveilleur_ui_form:text(name, Payload, <<>>),
        <<"medium">> => leveilleur_ui_form:text(medium, Payload, <<"ntfy">>),
        <<"config">> => channel_config(Payload)
    },
    Result = case maps:get(editing_channel, Bindings, undefined) of
        undefined -> leveilleur_service:create_alert_channel(Input);
        Id -> leveilleur_service:update_alert_channel(Id, Input)
    end,
    case Result of
        {ok, _} -> success(reset_channel(Bindings), <<"Channel saved">>);
        {error, Reason} -> failure(Bindings#{channel_form => Payload}, Reason)
    end;
authorized(<<"preview_channel">>, Payload, Bindings) ->
    ChannelId = case leveilleur_ui_form:text(channel_id, Payload, <<>>) of
        <<>> -> leveilleur_ui_form:text(id, Payload, <<>>);
        Value -> Value
    end,
    MonitorId = preview_monitor_id(Payload, Bindings),
    Kind = leveilleur_ui_form:text(kind, Payload, <<"alert">>),
    Form = #{channel_id => ChannelId, monitor_id => MonitorId, kind => Kind},
    case leveilleur_service:preview_alert_channel(ChannelId, Kind, MonitorId) of
        {ok, Preview} -> {Bindings#{preview => Preview, preview_form => Form}, #{}, []};
        {error, Reason} -> failure(Bindings#{preview_form => Form}, Reason)
    end;
authorized(<<"close_preview">>, _Payload, Bindings) ->
    {Bindings#{preview => undefined}, #{}, []};
authorized(<<"test_channel">>, #{<<"id">> := Id}, Bindings) ->
    finish(leveilleur_service:test_alert_channel(Id), Bindings, <<"Test notification sent">>);
authorized(<<"edit_maintenance">>, #{<<"id">> := Id}, Bindings) ->
    case leveilleur_service:get_maintenance_window(Id) of
        {ok, Window} ->
            Form = #{
                target => maps:get(<<"target">>, leveilleur_dto:maintenance_window(Window)),
                weekdays => Window#maintenance_window.weekdays,
                start_minute => Window#maintenance_window.start_minute,
                end_minute => Window#maintenance_window.end_minute,
                timezone => Window#maintenance_window.timezone
            },
            State = Bindings#{editing_maintenance => Id, maintenance_form => Form},
            {State, #{}, [arizona_js:scroll_to(<<"#maintenance-form">>)]};
        {error, not_found} -> failure(Bindings, not_found)
    end;
authorized(<<"reset_maintenance">>, _Payload, Bindings) ->
    {reset_maintenance(Bindings), #{}, []};
authorized(<<"save_maintenance">>, Payload, Bindings) ->
    Weekdays = [Day || Day <- lists:seq(1, 7), leveilleur_ui_form:checked(<<"weekday_", (integer_to_binary(Day))/binary>>, Payload)],
    Input = #{
        <<"target">> => leveilleur_ui_form:text(target, Payload, <<>>),
        <<"weekdays">> => Weekdays,
        <<"start_minute">> => time_minutes(start_minute, Payload),
        <<"end_minute">> => time_minutes(end_minute, Payload),
        <<"timezone">> => leveilleur_ui_form:text(timezone, Payload, <<"UTC">>)
    },
    Result = case maps:get(editing_maintenance, Bindings, undefined) of
        undefined -> leveilleur_service:create_maintenance_window(Input);
        Id -> leveilleur_service:update_maintenance_window(Id, Input)
    end,
    case Result of
        {ok, _} -> success(reset_maintenance(Bindings), <<"Maintenance window saved">>);
        {error, Reason} -> failure(Bindings#{maintenance_form => Input#{weekdays => Weekdays}}, Reason)
    end;
authorized(<<"edit_announcement">>, #{<<"id">> := Id}, Bindings) ->
    case leveilleur_service:get_announcement(Id) of
        {ok, Announcement} ->
            Form = #{
                project_slug => case Announcement#announcement.project_slug of
                    undefined -> <<"all">>;
                    Slug -> Slug
                end,
                title => Announcement#announcement.title,
                body => Announcement#announcement.body,
                severity => leveilleur_util:binary(Announcement#announcement.severity),
                starts_at => Announcement#announcement.starts_at,
                ends_at => Announcement#announcement.ends_at
            },
            State = Bindings#{editing_announcement => Id, announcement_form => Form},
            {State, #{}, [arizona_js:scroll_to(<<"#announcement-form">>)]};
        {error, not_found} -> failure(Bindings, not_found)
    end;
authorized(<<"reset_announcement">>, _Payload, Bindings) ->
    {reset_announcement(Bindings), #{}, []};
authorized(<<"save_announcement">>, Payload, Bindings) ->
    Input = #{
        <<"project_slug">> => leveilleur_ui_form:text(project_slug, Payload, <<"all">>),
        <<"title">> => leveilleur_ui_form:text(title, Payload, <<>>),
        <<"body">> => leveilleur_ui_form:text(body, Payload, <<>>),
        <<"severity">> => leveilleur_ui_form:text(severity, Payload, <<"info">>),
        <<"starts_at">> => leveilleur_ui_form:text(starts_at, Payload, <<>>),
        <<"ends_at">> => leveilleur_ui_form:text(ends_at, Payload, <<>>)
    },
    Result = case maps:get(editing_announcement, Bindings, undefined) of
        undefined -> leveilleur_service:create_announcement(Input);
        Id -> leveilleur_service:update_announcement(Id, Input)
    end,
    case Result of
        {ok, _} -> success(reset_announcement(Bindings), <<"Announcement saved">>);
        {error, Reason} -> failure(Bindings#{announcement_form => Input}, Reason)
    end;
authorized(<<"save_oidc">>, Payload, Bindings) ->
    finish(leveilleur_service:update_setting(oidc, Payload), Bindings, <<"OIDC settings saved">>);
authorized(<<"create_local_user">>, Payload, Bindings) ->
    Username = leveilleur_ui_form:text(username, Payload, <<>>),
    Password = leveilleur_ui_form:text(password, Payload, <<>>),
    Confirmation = leveilleur_ui_form:text(password_confirmation, Payload, <<>>),
    case Password =:= Confirmation of
        false -> failure(Bindings, {invalid, <<"password_confirmation">>, <<"passwords do not match">>});
        true -> reset_after_save(leveilleur_service:create_local_user(Username, Password), Bindings, <<"Local user created">>, <<"#local-user-form">>)
    end;
authorized(<<"update_role">>, #{<<"id">> := Sub, <<"value">> := Role}, Bindings) ->
    finish(leveilleur_service:update_user_role(Sub, Role), Bindings, <<"User role updated">>);
authorized(<<"create_api_key">>, Payload, Bindings) ->
    Name = leveilleur_ui_form:text(name, Payload, <<>>),
    Scopes = [Scope || {Key, Scope} <- [{scope_read, read}, {scope_write, write}, {scope_admin, admin}],
        leveilleur_ui_form:checked(Key, Payload)],
    case leveilleur_service:create_api_key(Name, Scopes) of
        {ok, _Key, Token} -> add_effect(success(Bindings#{new_api_key => Token}, <<"API key created">>), arizona_js:reset_form(<<"#api-key-form">>));
        {error, Reason} -> failure(Bindings, Reason)
    end;
authorized(<<"save_sentry">>, Payload, Bindings) ->
    Input = Payload#{<<"enabled">> => leveilleur_ui_form:checked(enabled, Payload)},
    finish(leveilleur_service:update_setting(sentry, Input), Bindings, <<"Sentry settings saved">>);
authorized(<<"save_general">>, Payload, Bindings) ->
    Public = leveilleur_ui_form:checked(wallboard_public, Payload),
    case leveilleur_service:update_setting(wallboard_public, Public) of
        {ok, _} ->
            Hours = leveilleur_ui_form:integer(retention_hours, Payload, 24),
            finish(leveilleur_service:update_setting(retention_hours, Hours), Bindings, <<"General settings saved">>);
        {error, Reason} -> failure(Bindings, Reason)
    end;
authorized(<<"save_smtp">>, Payload, Bindings) ->
    finish(leveilleur_service:update_setting(smtp_defaults, smtp_input(Payload)), Bindings, <<"SMTP defaults saved">>);
authorized(_Event, _Payload, Bindings) ->
    {Bindings, #{}, []}.

refresh(Bindings0) ->
    Bindings = leveilleur_ui:refresh_auth(Bindings0),
    Items = leveilleur_ui:items(),
    Bindings#{
        monitors => arizona_stream:reset(maps:get(monitors, Bindings), Items),
        counts => leveilleur_ui:counts(Items),
        projects => leveilleur_service:list_projects(),
        channels => leveilleur_service:list_alert_channels(),
        maintenance_windows => leveilleur_service:list_maintenance_windows(),
        announcements => leveilleur_service:list_announcements(),
        settings => leveilleur_dto:settings(leveilleur_service:settings()),
        users => leveilleur_service:list_users(),
        api_keys => leveilleur_service:list_api_keys()
    }.

clear_toast(Ref, Bindings) ->
    case maps:get(toast_ref, Bindings, undefined) of
        Ref -> Bindings#{toast => undefined, toast_ref => undefined};
        _ -> Bindings
    end.

finish({ok, _}, Bindings, Message) -> success(Bindings, Message);
finish(ok, Bindings, Message) -> success(Bindings, Message);
finish({error, Reason}, Bindings, _Message) -> failure(Bindings, Reason).

success(Bindings, Message) ->
    notify(refresh(Bindings), success, Message).

failure(Bindings, Reason) ->
    notify(Bindings, error, leveilleur_ui_form:error_message(Reason)).

notify(Bindings, Kind, Message) ->
    Ref = make_ref(),
    _ = erlang:send_after(5000, self(), {clear_toast, Ref}),
    {Bindings#{toast => {Kind, Message}, toast_ref => Ref}, #{}, []}.

close_dialog({Bindings, Resets, Effects}) ->
    {Bindings, Resets, [arizona_js:close_modal(<<"#confirm-delete">>) | Effects]}.

reset_after_save({ok, _}, Bindings, Message, Selector) ->
    add_effect(success(Bindings, Message), arizona_js:reset_form(Selector));
reset_after_save({error, Reason}, Bindings, _Message, _Selector) ->
    failure(Bindings, Reason).

add_effect({Bindings, Resets, Effects}, Effect) ->
    {Bindings, Resets, Effects ++ [Effect]}.

reset_project(Bindings) ->
    Bindings#{editing_project => undefined, project_form => #{}}.

reset_channel(Bindings) ->
    Bindings#{editing_channel => undefined, channel_form => #{medium => <<"ntfy">>}}.

reset_maintenance(Bindings) ->
    Bindings#{editing_maintenance => undefined, maintenance_form => #{timezone => <<"UTC">>}}.

reset_announcement(Bindings) ->
    Bindings#{editing_announcement => undefined, announcement_form => #{starts_at => erlang:system_time(millisecond)}}.

preview_monitor_id(Payload, Bindings) ->
    case leveilleur_ui_form:text(monitor_id, Payload, <<>>) of
        <<>> ->
            Items = arizona_stream:to_list(maps:get(monitors, Bindings, leveilleur_ui:stream([]))),
            case Items of
                [First | _] -> maps:get(id, First);
                [] -> <<>>
            end;
        Value -> Value
    end.

time_minutes(Key, Payload) ->
    case leveilleur_ui_form:value(Key, Payload, 0) of
        Value when is_integer(Value) -> Value;
        Value ->
            case binary:split(Value, <<":">>) of
                [Hour, Minute] -> leveilleur_util:integer(Hour, 0) * 60 + leveilleur_util:integer(Minute, 0);
                _ -> leveilleur_util:integer(Value, 0)
            end
    end.

delete(<<"monitor">>, Id) -> leveilleur_service:delete_monitor(Id);
delete(<<"project">>, Id) -> leveilleur_service:delete_project(Id);
delete(<<"channel">>, Id) -> leveilleur_service:delete_alert_channel(Id);
delete(<<"maintenance">>, Id) -> leveilleur_service:delete_maintenance_window(Id);
delete(<<"announcement">>, Id) -> leveilleur_service:delete_announcement(Id);
delete(<<"api_key">>, Id) -> leveilleur_service:delete_api_key(Id);
delete(_, _) -> {error, not_found}.

channel_form(#alert_channel{name = Name, medium = Medium, config = Config}) ->
    Base = #{name => Name, medium => leveilleur_util:binary(Medium)},
    lists:foldl(fun({Key, Prefix}, Acc) ->
        case maps:get(Key, Config, undefined) of
            undefined -> Acc;
            Value -> Acc#{form_key(Prefix, Key) => form_value(Key, Value)}
        end
    end, Base, [{Key, Medium} || Key <- maps:keys(Config)]).

form_key(Prefix, Key) ->
    binary_to_atom(<<(leveilleur_util:binary(Prefix))/binary, "_", (leveilleur_util:binary(Key))/binary>>, utf8).

form_value(headers, Value) -> leveilleur_ui_form:headers_text(Value);
form_value(password, _Value) -> <<"********">>;
form_value(token, _Value) -> <<"********">>;
form_value(_Key, Value) when is_list(Value) -> iolist_to_binary(lists:join(<<", ">>, [leveilleur_util:binary(Item) || Item <- Value]));
form_value(_Key, Value) -> leveilleur_util:binary(Value).

channel_config(Payload) ->
    case leveilleur_ui_form:text(medium, Payload, <<"ntfy">>) of
        <<"email">> -> #{
            relay => leveilleur_ui_form:text(email_relay, Payload, <<>>),
            port => leveilleur_ui_form:integer(email_port, Payload, 587),
            from => leveilleur_ui_form:text(email_from, Payload, <<>>),
            to => leveilleur_ui_form:text(email_to, Payload, <<>>),
            username => leveilleur_ui_form:text(email_username, Payload, <<>>),
            password => leveilleur_ui_form:text(email_password, Payload, <<>>),
            tls => leveilleur_ui_form:text(email_tls, Payload, <<"if_available">>),
            ssl => leveilleur_ui_form:checked(email_ssl, Payload)
        };
        <<"webhook">> -> #{
            url => leveilleur_ui_form:text(webhook_url, Payload, <<>>),
            headers => leveilleur_ui_form:headers_map(leveilleur_ui_form:text(webhook_headers, Payload, <<>>))
        };
        _ -> #{
            url => leveilleur_ui_form:text(ntfy_url, Payload, <<>>),
            token => leveilleur_ui_form:text(ntfy_token, Payload, <<>>),
            priority => leveilleur_ui_form:text(ntfy_priority, Payload, <<"default">>),
            tags => leveilleur_ui_form:text(ntfy_tags, Payload, <<>>)
        }
    end.

smtp_input(Payload) ->
    maps:fold(fun(Key, Value, Acc) ->
        case Key of
            _ when Value =:= <<>> -> Acc;
            <<"port">> -> Acc#{port => leveilleur_util:integer(Value, 587)};
            <<"to">> -> Acc#{to => leveilleur_ui_form:comma_list(Value)};
            _ -> Acc#{Key => Value}
        end
    end, #{}, Payload).
