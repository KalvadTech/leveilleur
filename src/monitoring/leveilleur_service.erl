-module(leveilleur_service).


-export([
    list_projects/0,
    get_project/1,
    create_project/1,
    update_project/2,
    delete_project/1,
    list_monitors/0,
    get_monitor/1,
    create_monitor/1,
    update_monitor/2,
    delete_monitor/1,
    pause_monitor/1,
    resume_monitor/1,
    check_now/1,
    test_probe/1,
    history/3,
    history_summary/2,
    monitor_details/1,
    list_alert_channels/0,
    get_alert_channel/1,
    create_alert_channel/1,
    update_alert_channel/2,
    delete_alert_channel/1,
    test_alert_channel/1,
    preview_alert_channel/3,
    list_alert_rules/0,
    list_alert_rules/1,
    get_alert_rule/1,
    create_alert_rule/1,
    update_alert_rule/2,
    delete_alert_rule/1,
    list_maintenance_windows/0,
    get_maintenance_window/1,
    create_maintenance_window/1,
    update_maintenance_window/2,
    delete_maintenance_window/1,
    list_announcements/0,
    get_announcement/1,
    create_announcement/1,
    update_announcement/2,
    delete_announcement/1,
    active_announcements/2,
    incident_history/2,
    status_summary/0,
    active_incidents/0,
    settings/0,
    update_setting/2,
    bootstrap_oidc/2,
    list_users/0,
    create_local_user/2,
    update_user_role/2,
    list_api_keys/0,
    create_api_key/2,
    delete_api_key/1
]).


list_projects() -> leveilleur_projects:list_projects().

get_project(A1) -> leveilleur_projects:get_project(A1).

create_project(A1) -> leveilleur_projects:create_project(A1).

update_project(A1, A2) -> leveilleur_projects:update_project(A1, A2).

delete_project(A1) -> leveilleur_projects:delete_project(A1).

list_monitors() -> leveilleur_monitors:list_monitors().

get_monitor(A1) -> leveilleur_monitors:get_monitor(A1).

create_monitor(A1) -> leveilleur_monitors:create_monitor(A1).

update_monitor(A1, A2) -> leveilleur_monitors:update_monitor(A1, A2).

delete_monitor(A1) -> leveilleur_monitors:delete_monitor(A1).

pause_monitor(A1) -> leveilleur_monitors:pause_monitor(A1).

resume_monitor(A1) -> leveilleur_monitors:resume_monitor(A1).

check_now(A1) -> leveilleur_monitors:check_now(A1).

test_probe(A1) -> leveilleur_monitors:test_probe(A1).

history(A1, A2, A3) -> leveilleur_monitors:history(A1, A2, A3).

history_summary(A1, A2) -> leveilleur_history_stats:summary(A1, A2).

monitor_details(A1) -> leveilleur_monitors:monitor_details(A1).

list_alert_channels() -> leveilleur_alerts:list_alert_channels().

get_alert_channel(A1) -> leveilleur_alerts:get_alert_channel(A1).

create_alert_channel(A1) -> leveilleur_alerts:create_alert_channel(A1).

update_alert_channel(A1, A2) -> leveilleur_alerts:update_alert_channel(A1, A2).

delete_alert_channel(A1) -> leveilleur_alerts:delete_alert_channel(A1).

test_alert_channel(A1) -> leveilleur_alerts:test_alert_channel(A1).

preview_alert_channel(A1, A2, A3) -> leveilleur_alerts:preview_alert_channel(A1, A2, A3).

list_alert_rules() -> leveilleur_alerts:list_alert_rules().

list_alert_rules(A1) -> leveilleur_alerts:list_alert_rules(A1).

get_alert_rule(A1) -> leveilleur_alerts:get_alert_rule(A1).

create_alert_rule(A1) -> leveilleur_alerts:create_alert_rule(A1).

update_alert_rule(A1, A2) -> leveilleur_alerts:update_alert_rule(A1, A2).

delete_alert_rule(A1) -> leveilleur_alerts:delete_alert_rule(A1).

list_maintenance_windows() -> leveilleur_maintenance:list_maintenance_windows().

get_maintenance_window(A1) -> leveilleur_maintenance:get_maintenance_window(A1).

create_maintenance_window(A1) -> leveilleur_maintenance:create_maintenance_window(A1).

update_maintenance_window(A1, A2) -> leveilleur_maintenance:update_maintenance_window(A1, A2).

delete_maintenance_window(A1) -> leveilleur_maintenance:delete_maintenance_window(A1).

list_announcements() -> leveilleur_announcements:list_announcements().

get_announcement(A1) -> leveilleur_announcements:get_announcement(A1).

create_announcement(A1) -> leveilleur_announcements:create_announcement(A1).

update_announcement(A1, A2) -> leveilleur_announcements:update_announcement(A1, A2).

delete_announcement(A1) -> leveilleur_announcements:delete_announcement(A1).

active_announcements(A1, A2) -> leveilleur_announcements:active(A1, A2).

incident_history(A1, A2) -> leveilleur_announcements:incident_history(A1, A2).

status_summary() -> leveilleur_accounts:status_summary().

active_incidents() -> leveilleur_accounts:active_incidents().

settings() -> leveilleur_accounts:settings().

update_setting(A1, A2) -> leveilleur_accounts:update_setting(A1, A2).

bootstrap_oidc(A1, A2) -> leveilleur_accounts:bootstrap_oidc(A1, A2).

list_users() -> leveilleur_accounts:list_users().

create_local_user(A1, A2) -> leveilleur_accounts:create_local_user(A1, A2).

update_user_role(A1, A2) -> leveilleur_accounts:update_user_role(A1, A2).

list_api_keys() -> leveilleur_accounts:list_api_keys().

create_api_key(A1, A2) -> leveilleur_accounts:create_api_key(A1, A2).

delete_api_key(A1) -> leveilleur_accounts:delete_api_key(A1).
