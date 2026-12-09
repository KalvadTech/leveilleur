-module(leveilleur_oidc_admin_group_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

admin_group_role_test_() ->
    {setup, fun setup/0, fun cleanup/1,
        {inorder, [
            {"first user becomes admin regardless of group", fun first_user/0},
            {"new group member is elevated", fun new_group_member/0},
            {"new non-member stays read-only", fun new_non_member/0},
            {"invalid admin_group type is rejected", fun invalid_admin_group_type/0},
            {"invalid scopes type is rejected", fun invalid_scopes_type/0},
            {"group membership elevates to group-derived admin", fun elevation/0},
            {"group removal demotes group-derived admin", fun demotion_on_removal/0},
            {"clearing the setting demotes group-derived admin", fun demotion_on_clear/0},
            {"manual roles are unaffected by group membership", fun manual_roles/0},
            {"the last admin is never demoted", fun last_admin/0}
        ]}}.

first_user() ->
    ok = set_admin_group(<<"admins">>),
    delete_all_users(),
    {ok, First} = leveilleur_credentials:ensure_user(claims(<<"oidc:first">>, [])),
    ?assertEqual(admin, First#user.role),
    ?assertEqual(manual, First#user.role_source).

new_group_member() ->
    {ok, Member} = leveilleur_credentials:ensure_user(claims(<<"oidc:member">>, [<<"admins">>])),
    ?assertEqual(admin, Member#user.role),
    ?assertEqual(group, Member#user.role_source).

new_non_member() ->
    {ok, User} = leveilleur_credentials:ensure_user(claims(<<"oidc:plain">>, [<<"dev">>])),
    ?assertEqual(user, User#user.role),
    ?assertEqual(manual, User#user.role_source).

invalid_admin_group_type() ->
    ?assertMatch(
        {error, {invalid, <<"admin_group">>, _}},
        leveilleur_accounts:update_setting(oidc, oidc_payload(#{<<"admin_group">> => #{}}))
    ).

invalid_scopes_type() ->
    ?assertMatch(
        {error, {invalid, <<"scopes">>, _}},
        leveilleur_accounts:update_setting(oidc, oidc_payload(#{<<"scopes">> => #{}}))
    ),
    ?assertMatch(
        {error, {invalid, <<"scopes">>, _}},
        leveilleur_accounts:update_setting(
            oidc, oidc_payload(#{<<"scopes">> => [#{}, <<"openid">>]})
        )
    ).

elevation() ->
    ok = set_admin_group(<<"admins">>),
    seed_user(<<"oidc:alice">>, user, manual),
    {ok, Alice} = leveilleur_credentials:ensure_user(
        claims(<<"oidc:alice">>, [<<"dev">>, <<"admins">>])
    ),
    ?assertEqual(admin, Alice#user.role),
    ?assertEqual(group, Alice#user.role_source),
    assert_stored(<<"oidc:alice">>, admin, group).

demotion_on_removal() ->
    ok = set_admin_group(<<"admins">>),
    seed_user(<<"oidc:alice">>, admin, group),
    seed_user(<<"oidc:other-admin">>, admin, manual),
    {ok, Alice} = leveilleur_credentials:ensure_user(claims(<<"oidc:alice">>, [<<"dev">>])),
    ?assertEqual(user, Alice#user.role),
    assert_stored(<<"oidc:alice">>, user, group).

demotion_on_clear() ->
    ok = set_admin_group(<<"admins">>),
    seed_user(<<"oidc:alice">>, admin, group),
    seed_user(<<"oidc:other-admin">>, admin, manual),
    ok = set_admin_group(<<>>),
    {ok, Alice} = leveilleur_credentials:ensure_user(claims(<<"oidc:alice">>, [<<"admins">>])),
    ?assertEqual(user, Alice#user.role),
    assert_stored(<<"oidc:alice">>, user, group).

manual_roles() ->
    ok = set_admin_group(<<"admins">>),
    seed_user(<<"oidc:manual-admin">>, admin, manual),
    {ok, Admin} = leveilleur_credentials:ensure_user(
        claims(<<"oidc:manual-admin">>, [<<"admins">>])
    ),
    ?assertEqual(admin, Admin#user.role),
    ?assertEqual(manual, Admin#user.role_source),
    {ok, AdminAfterRemoval} = leveilleur_credentials:ensure_user(
        claims(<<"oidc:manual-admin">>, [])
    ),
    ?assertEqual(admin, AdminAfterRemoval#user.role),
    ?assertEqual(manual, AdminAfterRemoval#user.role_source),
    seed_user(<<"oidc:manual-user">>, user, manual),
    {ok, User} = leveilleur_credentials:ensure_user(claims(<<"oidc:manual-user">>, [])),
    ?assertEqual(user, User#user.role),
    ?assertEqual(manual, User#user.role_source).

last_admin() ->
    ok = set_admin_group(<<"admins">>),
    delete_all_users(),
    seed_user(<<"oidc:alice">>, admin, group),
    {ok, Alice} = leveilleur_credentials:ensure_user(claims(<<"oidc:alice">>, [])),
    ?assertEqual(admin, Alice#user.role),
    ?assertEqual(manual, Alice#user.role_source),
    assert_stored(<<"oidc:alice">>, admin, manual).

oidc_payload(Overrides) ->
    maps:merge(
        #{
            <<"issuer">> => <<"https://idp.example.com">>,
            <<"client_id">> => <<"leveilleur">>
        },
        Overrides
    ).

claims(Sub, Groups) ->
    #{<<"sub">> => Sub, <<"name">> => Sub, <<"groups">> => Groups}.

set_admin_group(Group) ->
    Config = #{
        issuer => <<"https://idp.example.com">>, client_id => <<"leveilleur">>, admin_group => Group
    },
    ok = leveilleur_store:put_setting(oidc, Config).

seed_user(Sub, Role, Source) ->
    ok = mnesia:dirty_write(#user{
        sub = Sub, name = Sub, role = Role, role_source = Source, created_at = 0
    }).

delete_all_users() ->
    lists:foreach(fun(Sub) -> ok = mnesia:dirty_delete(user, Sub) end, mnesia:dirty_all_keys(user)).

assert_stored(Sub, Role, Source) ->
    [User] = mnesia:dirty_read(user, Sub),
    ?assertEqual(Role, User#user.role),
    ?assertEqual(Source, User#user.role_source).

setup() ->
    Dir = filename:join(
        "/tmp", "leveilleur-admin-group-" ++ integer_to_list(erlang:unique_integer([positive]))
    ),
    PreviousDir = application:get_env(mnesia, dir),
    ok = filelib:ensure_path(Dir),
    ok = application:set_env(mnesia, dir, Dir),
    ok = mnesia:create_schema([node()]),
    {ok, _} = application:ensure_all_started(mnesia),
    Tables = [
        {settings, set, record_info(fields, settings)},
        {user, set, record_info(fields, user)}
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
