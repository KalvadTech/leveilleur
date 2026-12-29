-record(settings, {key, value}).
-record(project, {slug, name, public = false, display_mode = grid}).
-record(monitor, {
    id,
    project_slug = <<"default">>,
    name,
    type = http,
    config = #{},
    interval_ms = 30000,
    timeout_ms = 5000,
    show_on_status_page = true,
    enabled = true
}).
-record(check_result, {key, status, latency_ms, reason, metrics = #{}}).
%% The key is {MonitorId, Day}, with Day counted from the Unix epoch in UTC.
%% first_ms and min_ms start as atoms, which sort after every number.
-record(daily_stats, {
    key,
    first_ms = undefined,
    checks = 0,
    down = 0,
    warn = 0,
    sum_ms = 0,
    min_ms = undefined,
    max_ms = 0,
    histogram = #{},
    downtime = []
}).
-record(monitor_status, {
    monitor_id, status = pending, latency_ms, reason, metrics = #{}, checked_at
}).
-record(alert_channel, {id, name, medium, config = #{}}).
-record(alert_rule, {
    id,
    monitor_id,
    channel_id,
    trigger_on = [down],
    failure_threshold = 1,
    notify_recovery = true,
    repeat_every_ms = 0
}).
-record(alert_state, {
    rule_id,
    status = pending,
    failure_count = 0,
    active = false,
    last_notification_ms = 0
}).
-record(api_key, {id, name, hash, scopes, created_at}).
-record(user, {
    sub, email, name, picture, role = user, role_source = manual, created_at, last_login
}).
-record(local_user, {username, password_hash}).
-record(login_attempt, {key, failures = 0, window_started = 0, locked_until = 0}).
-record(session, {id, claims = #{}, csrf, expires_at}).
-record(oidc_request, {state, nonce, verifier, next, expires_at}).
