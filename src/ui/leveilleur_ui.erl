-module(leveilleur_ui).


-export([
    items/0,
    items/1,
    counts/0,
    counts/1,
    stream/1,
    details/1,
    session/1,
    authorization/1,
    refresh_auth/1,
    auth_info/2,
    end_page/1,
    live_session/1,
    topbar/1,
    monitor_card/1,
    status_row/1,
    uptime_card/1,
    ticks/1,
    tick/1,
    toast/1
]).


items() -> leveilleur_ui_data:items().

items(A1) -> leveilleur_ui_data:items(A1).

counts() -> leveilleur_ui_data:counts().

counts(A1) -> leveilleur_ui_data:counts(A1).

stream(A1) -> leveilleur_ui_data:stream(A1).

details(A1) -> leveilleur_ui_data:details(A1).

session(A1) -> leveilleur_ui_data:session(A1).

authorization(A1) -> leveilleur_ui_data:authorization(A1).

refresh_auth(A1) -> leveilleur_ui_data:refresh_auth(A1).

auth_info(A1, A2) -> leveilleur_ui_data:auth_info(A1, A2).

end_page(A1) -> leveilleur_ui_data:end_page(A1).

live_session(A1) -> leveilleur_ui_data:live_session(A1).

topbar(A1) -> leveilleur_ui_components:topbar(A1).

monitor_card(A1) -> leveilleur_ui_components:monitor_card(A1).

status_row(A1) -> leveilleur_ui_components:status_row(A1).

uptime_card(A1) -> leveilleur_ui_components:uptime_card(A1).

ticks(A1) -> leveilleur_ui_components:ticks(A1).

tick(A1) -> leveilleur_ui_components:tick(A1).

toast(A1) -> leveilleur_ui_components:toast(A1).
