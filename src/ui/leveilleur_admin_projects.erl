-module(leveilleur_admin_projects).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([projects/1]).

projects(Bindings) ->
    ?html({'div', [{class, <<"admin-stack">>}], [
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Project editor">>]},
            {form, [{id, <<"project-form">>}, {class, <<"form-grid">>}, {az_submit, arizona_js:push_event(<<"save_project">>)}], [
                ?stateless(leveilleur_admin_components, field, #{id => <<"project-slug">>, name => <<"slug">>, label => <<"Slug">>, placeholder => <<"billing-api">>, type => <<"text">>, extra_class => <<>>, value => form_text(slug, Bindings, <<>>), disabled => ?get(editing, undefined) =/= undefined}),
                ?stateless(leveilleur_admin_components, field, #{id => <<"project-name">>, name => <<"name">>, label => <<"Name">>, placeholder => <<"Billing API">>, type => <<"text">>, extra_class => <<>>, value => form_text(name, Bindings, <<>>)}),
                ?stateless(leveilleur_admin_components, select_field, #{id => <<"project-display">>, name => <<"display_mode">>, label => <<"Default display">>, values => [<<"grid">>, <<"list">>, <<"uptime_bars">>], value => form_text(display_mode, Bindings, <<"grid">>)}),
                ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"project-public">>, name => <<"public">>, label => <<"Public status page">>, checked => form_checked(public, Bindings)}),
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save Project">>]},
                    {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {az_click, arizona_js:push_event(<<"reset_project">>)}], [<<"Reset">>]}
                ]}
            ]}
        ]},
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Projects">>]},
            {'div', [{class, <<"admin-list">>}], [?each(fun(Project) ->
                {'div', [{class, <<"admin-row">>}], [
                    {'div', [{class, <<"admin-row-main">>}], [
                        {strong, [], [Project#project.name]},
                        {span, [{class, <<"mono muted">>}], [Project#project.slug]},
                        {span, [{class, <<"type-badge">>}], [leveilleur_util:binary(Project#project.display_mode)]},
                        case Project#project.public of
                            true -> {span, [{class, <<"status-label up">>}], [<<"PUBLIC">>]};
                            false -> <<>>
                        end
                    ]},
                    {'div', [{class, <<"row-actions">>}], [
                        {a, [{href, <<"/status/", (Project#project.slug)/binary>>}, {class, <<"link-button">>}, {az_navigate, true}], [<<"Open">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button">>}, {az_click, arizona_js:push_event(<<"edit_project">>, #{<<"id">> => Project#project.slug})}], [<<"Edit">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button danger">>}, {az_click, arizona_js:push_event(<<"request_delete">>, #{<<"type">> => <<"project">>, <<"id">> => Project#project.slug, <<"label">> => Project#project.name})}], [<<"Delete">>]}
                    ]}
                ]}
            end, ?get(projects))]}
        ]}
    ]}).

form_text(Key, Bindings, Default) ->
    leveilleur_ui_form:text(Key, ?get(form, #{}), Default).

form_checked(Key, Bindings) ->
    leveilleur_ui_form:checked(Key, ?get(form, #{})).
