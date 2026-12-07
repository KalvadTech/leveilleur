-module(leveilleur_store).


-export([
    start_link/0,
    init/1,
    handle_call/3,
    handle_cast/2,
    handle_info/2,
    healthy/0,
    all/1,
    read/2,
    write/1,
    delete/2,
    transaction/1,
    setting/2,
    put_setting/2,
    create_session/1,
    session/1,
    delete_session/1,
    new_oidc_request/1,
    consume_oidc_request/1,
    init_oidc/0,
    consume_bootstrap/1,
    create_api_key/2,
    authenticate_api_key/1,
    ensure_user/1,
    user_count/0,
    local_user/1,
    local_auth_configured/0,
    register_local_user/3,
    login_allowed/1,
    record_login_result/2,
    save_result/5,
    history/3,
    latest_statuses/0
]).


start_link() -> leveilleur_mnesia:start_link().

init(A1) -> leveilleur_mnesia:init(A1).

handle_call(A1, A2, A3) -> leveilleur_mnesia:handle_call(A1, A2, A3).

handle_cast(A1, A2) -> leveilleur_mnesia:handle_cast(A1, A2).

handle_info(A1, A2) -> leveilleur_mnesia:handle_info(A1, A2).

healthy() -> leveilleur_mnesia:healthy().

all(A1) -> leveilleur_mnesia:all(A1).

read(A1, A2) -> leveilleur_mnesia:read(A1, A2).

write(A1) -> leveilleur_mnesia:write(A1).

delete(A1, A2) -> leveilleur_mnesia:delete(A1, A2).

transaction(A1) -> leveilleur_mnesia:transaction(A1).

setting(A1, A2) -> leveilleur_mnesia:setting(A1, A2).

put_setting(A1, A2) -> leveilleur_mnesia:put_setting(A1, A2).

create_session(A1) -> leveilleur_sessions:create_session(A1).

session(A1) -> leveilleur_sessions:session(A1).

delete_session(A1) -> leveilleur_sessions:delete_session(A1).

new_oidc_request(A1) -> leveilleur_sessions:new_oidc_request(A1).

consume_oidc_request(A1) -> leveilleur_sessions:consume_oidc_request(A1).

init_oidc() -> leveilleur_credentials:init_oidc().

consume_bootstrap(A1) -> leveilleur_credentials:consume_bootstrap(A1).

create_api_key(A1, A2) -> leveilleur_credentials:create_api_key(A1, A2).

authenticate_api_key(A1) -> leveilleur_credentials:authenticate_api_key(A1).

ensure_user(A1) -> leveilleur_credentials:ensure_user(A1).

user_count() -> leveilleur_credentials:user_count().

local_user(A1) -> leveilleur_credentials:local_user(A1).

local_auth_configured() -> leveilleur_credentials:local_auth_configured().

register_local_user(A1, A2, A3) -> leveilleur_credentials:register_local_user(A1, A2, A3).

login_allowed(A1) -> leveilleur_credentials:login_allowed(A1).

record_login_result(A1, A2) -> leveilleur_credentials:record_login_result(A1, A2).

save_result(A1, A2, A3, A4, A5) -> leveilleur_history:save_result(A1, A2, A3, A4, A5).

history(A1, A2, A3) -> leveilleur_history:history(A1, A2, A3).

latest_statuses() -> leveilleur_history:latest_statuses().
