-module(leveilleur_cli).

-export([init_oidc/0, api_key_create/2, backup_create/1, backup_restore/1]).

init_oidc() ->
    {ok, Token} = leveilleur_store:init_oidc(),
    {ok, binary_to_list(Token)}.

api_key_create(Name, Scopes) ->
    NameBinary = leveilleur_util:binary(Name),
    ScopesBinary = leveilleur_util:binary(Scopes),
    case leveilleur_service:create_api_key(NameBinary, ScopesBinary) of
        {ok, _Key, Token} -> {ok, binary_to_list(Token)};
        {error, Reason} -> {error, Reason}
    end.

backup_create(<<>>) ->
    backup_result(leveilleur_backup:create());
backup_create(Destination) ->
    backup_result(leveilleur_backup:create(Destination)).

backup_restore(Archive) ->
    backup_result(leveilleur_backup:restore(Archive)).

backup_result({ok, Path}) -> {ok, binary_to_list(leveilleur_util:binary(Path))};
backup_result(Error) -> Error.
