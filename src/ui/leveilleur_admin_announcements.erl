-module(leveilleur_admin_announcements).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([announcements/1]).

announcements(Bindings) ->
    ?html({'div', [{class, <<"admin-stack">>}], [
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Announcement editor">>]},
            {p, [{class, <<"muted">>}], [<<"Publish a global or project notice. Times are UTC. Active notices appear on the project status page.">>]},
            {form, [{id, <<"announcement-form">>}, {class, <<"form-grid">>}, {az_submit, arizona_js:push_event(<<"save_announcement">>)}], [
                ?stateless(leveilleur_admin_components, field, #{id => <<"announcement-title">>, name => <<"title">>, label => <<"Title">>, placeholder => <<"Database maintenance">>, type => <<"text">>, extra_class => <<"wide">>, value => form_text(title, Bindings, <<>>)}),
                {'div', [{class, <<"field">>}], [
                    {label, [{for, <<"announcement-project">>}], [<<"Scope">>]},
                    {select, [{id, <<"announcement-project">>}, {name, <<"project_slug">>}], [
                        {option, [{value, <<"all">>}, {selected, form_text(project_slug, Bindings, <<"all">>) =:= <<"all">>}], [<<"All projects">>]},
                        ?each(fun(Project) ->
                            {option, [{value, Project#project.slug}, {selected, Project#project.slug =:= form_text(project_slug, Bindings, <<"all">>)}], [Project#project.name]}
                        end, ?get(projects))
                    ]}
                ]},
                ?stateless(leveilleur_admin_components, select_field, #{id => <<"announcement-severity">>, name => <<"severity">>, label => <<"Severity">>, values => [<<"info">>, <<"warn">>, <<"down">>], value => form_text(severity, Bindings, <<"info">>)}),
                ?stateless(leveilleur_admin_components, field, #{id => <<"announcement-starts">>, name => <<"starts_at">>, label => <<"Start (UTC)">>, placeholder => <<"2026-01-01T12:00">>, type => <<"datetime-local">>, extra_class => <<>>, value => form_time(starts_at, Bindings)}),
                ?stateless(leveilleur_admin_components, field, #{id => <<"announcement-ends">>, name => <<"ends_at">>, label => <<"End (UTC, optional)">>, placeholder => <<"2026-01-01T14:00">>, type => <<"datetime-local">>, extra_class => <<>>, value => form_time(ends_at, Bindings)}),
                ?stateless(leveilleur_admin_components, textarea_field, #{id => <<"announcement-body">>, name => <<"body">>, label => <<"Details">>, placeholder => <<"What is affected, and what users should know.">>, value => form_text(body, Bindings, <<>>)}),
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save Announcement">>]},
                    {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {az_click, arizona_js:push_event(<<"reset_announcement">>)}], [<<"Reset">>]}
                ]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Announcements">>]},
            {'div', [{class, <<"admin-list">>}], [?each(fun(Announcement) ->
                Severity = Announcement#announcement.severity,
                {'div', [{class, <<"admin-row">>}], [
                    {'div', [{class, <<"admin-row-main">>}], [
                        {strong, [], [Announcement#announcement.title]},
                        {span, [{class, <<"status-label ", (status_class(Severity))/binary>>}], [leveilleur_util:binary(Severity)]},
                        {span, [{class, <<"mono muted">>}], [scope_label(Announcement)]},
                        {span, [{class, <<"type-badge">>}], [state_label(Announcement)]},
                        {span, [{class, <<"mono muted">>}], [leveilleur_util:iso8601(Announcement#announcement.starts_at)]}
                    ]},
                    {'div', [{class, <<"row-actions">>}], [
                        {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"edit_announcement">>, #{<<"id">> => Announcement#announcement.id})}], [<<"Edit">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button danger">>}, {az_click, arizona_js:push_event(<<"request_delete">>, #{<<"type">> => <<"announcement">>, <<"id">> => Announcement#announcement.id, <<"label">> => Announcement#announcement.title})}], [<<"Delete">>]}
                    ]}
                ]}
            end, ?get(announcements))]}
        ]}
    ]}).

form_text(Key, Bindings, Default) ->
    leveilleur_ui_form:text(Key, ?get(form, #{}), Default).

form_time(Key, Bindings) ->
    case leveilleur_ui_form:value(Key, ?get(form, #{}), undefined) of
        undefined when Key =:= ends_at -> <<>>;
        undefined -> datetime_input(erlang:system_time(millisecond));
        null -> <<>>;
        Value when is_integer(Value) -> datetime_input(Value);
        Value -> Value
    end.

datetime_input(Timestamp) ->
    {{Year, Month, Day}, {Hour, Minute, _}} = calendar:system_time_to_universal_time(Timestamp, millisecond),
    iolist_to_binary(io_lib:format("~4..0B-~2..0B-~2..0BT~2..0B:~2..0B", [Year, Month, Day, Hour, Minute])).

scope_label(#announcement{project_slug = undefined}) -> <<"All projects">>;
scope_label(#announcement{project_slug = Slug}) -> Slug.

state_label(Announcement) ->
    Now = erlang:system_time(millisecond),
    case {Announcement#announcement.starts_at > Now, Announcement#announcement.ends_at} of
        {true, _} -> <<"Scheduled">>;
        {false, EndsAt} when is_integer(EndsAt), EndsAt =< Now -> <<"Ended">>;
        _ -> <<"Active">>
    end.

status_class(info) -> <<"pending">>;
status_class(warn) -> <<"warn">>;
status_class(down) -> <<"down">>.
