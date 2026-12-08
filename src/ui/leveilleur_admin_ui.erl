-module(leveilleur_admin_ui).


-export([
    monitors/1,
    projects/1,
    channels/1,
    maintenance/1,
    announcements/1,
    settings/1,
    smtp_input/1
]).


monitors(A1) -> leveilleur_admin_monitors:monitors(A1).

projects(A1) -> leveilleur_admin_projects:projects(A1).

channels(A1) -> leveilleur_admin_channels:channels(A1).

maintenance(A1) -> leveilleur_admin_maintenance:maintenance(A1).

announcements(A1) -> leveilleur_admin_announcements:announcements(A1).

settings(A1) -> leveilleur_admin_settings:settings(A1).

smtp_input(A1) -> leveilleur_admin_settings:smtp_input(A1).
