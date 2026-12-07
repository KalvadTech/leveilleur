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
                leveilleur_admin_components:field(<<"project-slug">>, <<"slug">>, <<"Slug">>, <<"billing-api">>, <<"text">>, <<>>),
                leveilleur_admin_components:field(<<"project-name">>, <<"name">>, <<"Name">>, <<"Billing API">>, <<"text">>, <<>>),
                leveilleur_admin_components:select_field(<<"project-display">>, <<"Default display">>, [<<"grid">>, <<"list">>, <<"uptime_bars">>]),
                leveilleur_admin_components:checkbox_field(<<"project-public">>, <<"Public status page">>, false),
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
