-module(leveilleur_auth_live_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

live_authorization_test_() ->
    {setup, fun setup/0, fun cleanup/1,
        {inorder, [
            {"valid admin session", fun valid_session/0},
            {"logout rejects cached admin events", fun logout_revocation/0},
            {"logout ends a page refreshed after it", fun refreshed_before_revocation/0},
            {"another session's logout keeps the page", fun other_revocation/0},
            {"demotion ends the page", fun role_change/0},
            {"expiry rejects cached admin events", fun expired_session/0}
        ]}}.

valid_session() ->
    Bindings = new_session(),
    ?assertEqual(admin, leveilleur_ui:authorization(Bindings)).

logout_revocation() ->
    Bindings = new_session(),
    SessionId = maps:get(session_id, Bindings),
    ok = mnesia:dirty_delete(session, SessionId),
    {Bindings, #{}, []} = leveilleur_ui:auth_info({session_revoked, SessionId}, Bindings),
    ?assertEqual([arizona_js:reload()], ended()),
    ?assertEqual(unauthorized, leveilleur_ui:authorization(Bindings)),
    Payload = #{<<"slug">> => <<"after-logout">>, <<"name">> => <<"After logout">>},
    {_, #{}, []} = leveilleur_admin_events:handle(<<"save_project">>, Payload, Bindings),
    ?assertEqual([arizona_js:reload()], ended()),
    ?assertEqual([], mnesia:dirty_read(project, <<"after-logout">>)).

refreshed_before_revocation() ->
    Bindings = new_session(),
    SessionId = maps:get(session_id, Bindings),
    ok = mnesia:dirty_delete(session, SessionId),
    Refreshed = leveilleur_ui:refresh_auth(Bindings),
    ?assertEqual(false, maps:get(admin, Refreshed)),
    {_, #{}, []} = leveilleur_ui:auth_info({session_revoked, SessionId}, Refreshed),
    ?assertEqual([arizona_js:reload()], ended()).

other_revocation() ->
    Bindings = new_session(),
    {Bindings, #{}, []} = leveilleur_ui:auth_info({session_revoked, <<"other">>}, Bindings),
    ?assertEqual(none, ended()).

role_change() ->
    Bindings = new_session(),
    Subject = maps:get(subject, Bindings),
    [User] = mnesia:dirty_read(user, Subject),
    ok = mnesia:dirty_write(User#user{role = user}),
    {Bindings, #{}, []} = leveilleur_ui:auth_info({role_changed, Subject}, Bindings),
    ?assertEqual([arizona_js:reload()], ended()),
    ?assertEqual(user, leveilleur_ui:authorization(Bindings)),
    ?assertEqual(false, maps:get(admin, leveilleur_ui:refresh_auth(Bindings))).

expired_session() ->
    Bindings = new_session(),
    SessionId = maps:get(session_id, Bindings),
    [Session] = mnesia:dirty_read(session, SessionId),
    ok = mnesia:dirty_write(Session#session{expires_at = 0}),
    ?assertEqual(unauthorized, leveilleur_ui:authorization(Bindings)),
    Payload = #{<<"slug">> => <<"expired">>, <<"name">> => <<"Expired">>},
    {_, #{}, []} = leveilleur_admin_events:handle(<<"save_project">>, Payload, Bindings),
    ?assertEqual([arizona_js:reload()], ended()),
    ?assertEqual([], mnesia:dirty_read(project, <<"expired">>)).

ended() ->
    receive
        {arizona_live_disconnect, Effects} -> Effects
    after 0 -> none
    end.

new_session() ->
    Token = <<"test-session-token">>,
    Id = leveilleur_util:hash_token(Token),
    Subject = <<"local:admin">>,
    ok = mnesia:dirty_write(#user{sub = Subject, name = <<"Admin">>, role = admin, created_at = 0}),
    ok = mnesia:dirty_write(#session{
        id = Id,
        claims = #{<<"sub">> => Subject, <<"name">> => <<"Admin">>, <<"role">> => admin},
        csrf = <<"csrf">>,
        expires_at = erlang:system_time(millisecond) + 60000
    }),
    leveilleur_ui_data:session([{<<"lv_session">>, Token}]).

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-auth-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    Tables = [
        {session, set, record_info(fields, session)},
        {user, set, record_info(fields, user)},
        {project, set, record_info(fields, project)}
    ],
    lists:foreach(
        fun({Table, Type, Attributes}) ->
            {atomic, ok} = mnesia:create_table(Table, [
                {attributes, Attributes},
                {ram_copies, [node()]},
                {type, Type}
            ])
        end,
        Tables
    ),
    ok = mnesia:wait_for_tables([Table || {Table, _, _} <- Tables], 5000),
    {PreviousDir, Dir}.

cleanup({PreviousDir, Dir}) ->
    _ = application:stop(mnesia),
    case PreviousDir of
        undefined -> application:unset_env(mnesia, dir);
        {ok, Value} -> application:set_env(mnesia, dir, Value)
    end,
    _ = file:del_dir_r(Dir),
    ok.
