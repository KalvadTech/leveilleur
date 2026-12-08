-module(leveilleur_projects).

-include("leveilleur.hrl").

-export([
    list_projects/0,
    get_project/1,
    create_project/1,
    update_project/2,
    delete_project/1
]).

list_projects() ->
    lists:sort(fun(A, B) -> A#project.name =< B#project.name end, leveilleur_store:all(project)).

get_project(Slug) -> leveilleur_store:read(project, Slug).

create_project(Input) ->
    attempt(fun() ->
        Project = leveilleur_validate:project(Input, undefined),
        case get_project(Project#project.slug) of
            {ok, _} -> {error, {in_use, <<"project slug already exists">>}};
            {error, not_found} ->
                ok = leveilleur_store:write(Project),
                ok = notify_change(),
                {ok, Project}
        end
    end).

update_project(Slug, Input) ->
    attempt(fun() ->
        case get_project(Slug) of
            {ok, Existing} ->
                Project = leveilleur_validate:project(Input, Existing),
                ok = leveilleur_store:write(Project),
                ok = notify_change(),
                {ok, Project};
            {error, not_found} -> {error, not_found}
        end
    end).

delete_project(Slug) ->
    case get_project(Slug) of
        {ok, _} ->
            case [M || M <- leveilleur_monitors:list_monitors(), M#monitor.project_slug =:= Slug] of
                [] ->
                    Announcements = [A || A <- leveilleur_announcements:list_announcements(), A#announcement.project_slug =:= Slug],
                    ok = leveilleur_store:transaction(fun() ->
                        lists:foreach(fun(A) -> ok = mnesia:delete(announcement, A#announcement.id, write) end, Announcements),
                        ok = mnesia:delete(project, Slug, write)
                    end),
                    ok = notify_change(),
                    ok;
                _ -> {error, {in_use, <<"move or delete the project's monitors first">>}}
            end;
        {error, not_found} -> {error, not_found}
    end.

attempt(Fun) ->
    try
        Fun()
    catch
        throw:{invalid, Field, Message} -> {error, {invalid, Field, Message}}
    end.
notify_change() ->
    leveilleur_scheduler:sync(),
    arizona_pubsub:broadcast(leveilleur_config, config_changed),
    ok.
