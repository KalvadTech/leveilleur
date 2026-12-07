-module(leveilleur_admin_projects).
-include_lib("arizona/include/arizona_stateless.hrl").

-include("leveilleur.hrl").

-export([
    projects/1
]).

projects(Bindings) ->
    ?html({'div', [{class, <<"admin-stack">>}], [
        {section, [{class, <<"panel">>}], [
            {h2, [], [<<"Project editor">>]},
            {form, [{id, <<"project-form">>}, {'data-form', <<"project">>}, {class, <<"form-grid">>}], [
                ?stateless(leveilleur_admin_components, field, #{id => <<"project-slug">>, name => <<"slug">>, label => <<"Slug">>, placeholder => <<"billing-api">>, type => <<"text">>, extra_class => <<>>}),
                ?stateless(leveilleur_admin_components, field, #{id => <<"project-name">>, name => <<"name">>, label => <<"Name">>, placeholder => <<"Billing API">>, type => <<"text">>, extra_class => <<>>}),
                ?stateless(leveilleur_admin_components, select_field, #{id => <<"project-display">>, label => <<"Default display">>, values => [<<"grid">>, <<"list">>, <<"uptime_bars">>]}),
                ?stateless(leveilleur_admin_components, checkbox_field, #{id => <<"project-public">>, label => <<"Public status page">>, checked => false}),
                {'div', [{class, <<"form-actions">>}], [
                    {button, [{type, <<"submit">>}, {class, <<"button primary">>}], [<<"Save Project">>]},
                    {button, [{type, <<"button">>}, {class, <<"button secondary">>}, {'data-action', <<"new-project">>}], [<<"Reset">>]}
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
                        public_label(Project#project.public)
                    ]},
                    {'div', [{class, <<"row-actions">>}], [
                        {a, [{href, <<"/status/", (Project#project.slug)/binary>>}, {class, <<"link-button">>}], [<<"Open">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button">>}, {'data-action', <<"edit-project">>}, {'data-id', Project#project.slug}], [<<"Edit">>]},
                        {button, [{type, <<"button">>}, {class, <<"link-button danger">>}, {'data-action', <<"delete-project">>}, {'data-id', Project#project.slug}], [<<"Delete">>]}
                    ]}
                ]}
            end, ?get(projects))]}
        ]}
    ]}).

public_label(Public) ->
    case Public of
        true -> {span, [{class, <<"status-label up">>}], [<<"PUBLIC">>]};
        false -> <<>>
    end.
