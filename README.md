![Le Veilleur banner](.github/assets/leveilleur-banner.jpg)

# Le Veilleur

Le Veilleur is a self-hosted uptime monitor written in pure Erlang/OTP. It runs as one OTP release with one HTTP listener. It has no external database and no application config files.

## Features

- HTTP, TLS certificate, TCP, DNS, and remote Le Veilleur monitors.
- Live wallboard with status counts, filters, and WebSocket updates.
- Monitor details with 24h availability, latency stats, and check history.
- Seven and 30-day history with daily availability, latency, and downtime periods.
- Local username/password authentication, optional OIDC with PKCE, and role management.
- REST API and MCP on the same Roadrunner listener.
- Mnesia for configuration, 24h of single checks, and a year of daily summaries.
- Email, ntfy, and webhook alerts with thresholds, recovery, and repeat rules. Failed deliveries are retried after 30 seconds, 2 minutes, and 10 minutes.
- Alert, recovery, and test previews with rendered email HTML, ntfy Markdown, and webhook JSON.
- Project health and uptime SVG badges.
- Sentry error reporting with sanitized events.
- Small non-root Docker image with a health check.
- S3 backups with cron scheduling, retention, and WebUI restore.

## Run

```bash
docker build -t leveilleur .
docker run -d --name leveilleur \
  -p 8080:8080 \
  -v leveilleur_data:/data \
  --restart unless-stopped \
  leveilleur
```

Open `http://localhost:8080/welcome`.

Read the one-time bootstrap token:

```bash
docker logs leveilleur
```

Register the first local administrator with a username and password. OIDC is optional and can be configured later in **Admin > Settings**.

The first user is an admin. Later users start read-only and can be promoted by an admin.

OIDC users can also get admin access through group membership: set **Admin group** in **Admin > Settings > OIDC** to the identity-provider group name (for example `admins`). Members of that group become admin at login. When they leave the group, or when the setting is cleared, they become read-only at the next login. Manual promotions are not affected by group membership.

## Run locally

Use Erlang/OTP 29 or newer, rebar3, and a C build toolchain. No `/data` directory is needed:

```bash
DATA_DIR="$PWD/_data" rebar3 shell
```

Open `http://localhost:8080/welcome`. The bootstrap token is printed in the shell. Configuration and history are stored in `./_data`, which is ignored by Git. Stop the application with `q().`.

To use another port:

```bash
PORT=9090 DATA_DIR="$PWD/_data" rebar3 shell
```

## Environment

- `PORT`: HTTP port, default `8080`.
- `PUBLIC_URL`: optional initial public URL used for notification links and the OIDC redirect URI, for example `https://watch.example.com`.
- `DATA_DIR`: persistent data directory, default `/data`.
- `LOG_LEVEL`: `debug`, `info`, `notice`, `warning`, or `error`, default `info`.
- `SENTRY_DSN`: optional initial Sentry DSN.
- `SENTRY_ENVIRONMENT`: initial environment, default `production`.
- `SENTRY_RELEASE`: optional fixed release name. When unset, Sentry uses `leveilleur@` and the running version.
- `VERSION`: build version put in static file URLs, default `dev`. Letters, digits, `.`, `_`, and `-` only, up to 64 characters. Files under the current version are cached for a year. Any other version, including `dev`, is checked again on each load. The published images set it to the git commit SHA.

Sentry and OIDC settings are stored in Mnesia after startup. Runtime application configuration is not read from YAML, TOML, or JSON files.

Set the public URL in **Admin > Settings > General**. Alert and recovery notifications link to the monitor details page. Test notifications link to the public URL itself. Email, ntfy, and webhook previews include the same links. Leave it empty to omit notification links.

The OIDC redirect URI is the **Redirect URI** OIDC setting when set. Otherwise it is the public URL followed by `/auth/oidc/callback`. When both are empty, it is built from the request: the scheme from `X-Forwarded-Proto` and the host exactly as the client sent it in `Host`.

## CLI

Generate a new recovery token and print it once:

```bash
docker exec leveilleur /opt/leveilleur/bin/leveilleur-cli init-oidc
```

Create an API key:

```bash
docker exec leveilleur \
  /opt/leveilleur/bin/leveilleur-cli api-key create automation read,write
```

An admin key can also include the `admin` scope. API keys are shown once. Only hashes are stored.

The CLI talks to the node over Erlang distribution. Distribution and epmd listen on `127.0.0.1` only. The node creates a random cookie in `$HOME/.erlang.cookie` on first start, and the CLI reads the same file. Set `RELX_COOKIE` to use a fixed cookie instead. Outside Docker, set `RELX_COOKIE` or create the cookie file before the first `bin/leveilleur daemon`, because the start script pings the node with the cookie it finds at startup.

## Releases

Version tags trigger the release workflow. It runs formatting, lint, compile, tests, xref, Dialyzer, and the release build before publishing to GHCR.

Update the version in `rebar.config` and `src/leveilleur.app.src`, then create and push a signed tag:

```bash
git tag -s v0.1.0 -m "v0.1.0"
git push origin v0.1.0
```

The workflow fails if the tag does not match both version strings. It builds `linux/amd64` and `linux/arm64` images on native runners, starts each one and checks `/healthz`, the CLI, and a backup, then pushes. It publishes `ghcr.io/kalvadtech/leveilleur:v0.1.0` and updates `ghcr.io/kalvadtech/leveilleur:latest`.

Every push to `main` runs the same workflow, without the version check, and updates `ghcr.io/kalvadtech/leveilleur:main`. Use it to try unreleased changes, not for production.

```bash
docker pull ghcr.io/kalvadtech/leveilleur:v0.1.0
```

## Backup and restore

Create an online-consistent backup of Mnesia:

```bash
docker exec leveilleur \
  /opt/leveilleur/bin/leveilleur-cli backup create
```

The command prints the archive path, normally `/data/backups/leveilleur-backup-TIMESTAMP-ID.tar.gz`. Copy this file to separate storage. An optional directory argument changes the destination.

Restore an archive while the container is running:

```bash
docker exec leveilleur \
  /opt/leveilleur/bin/leveilleur-cli backup restore \
  /data/backups/leveilleur-backup-TIMESTAMP-ID.tar.gz
```

Restore stops the application briefly, replaces Mnesia, and starts the application again. The command prints a `/data/pre-restore-TIMESTAMP-ID` path. This directory contains the previous data for rollback. Keep it until the restored service is verified. Invalid archives are rejected before the application stops.

To roll back a restore, run `backup create`, then restore the archive that was created before the change. The `pre-restore` directory is also a direct copy of the prior Mnesia data. Archives from older versions still restore, but their Parquet history is ignored. Restore archives only on a compatible Le Veilleur version, and test the restore before an upgrade.

### S3 backups from the WebUI

Open **Admin > Backups** to configure an S3-compatible bucket. Set the endpoint, region, bucket, prefix, access keys, and optional session token. Enable path-style URLs for services that need them, such as many Garage and MinIO setups. Secret fields stay masked, and an empty secret field keeps the current value.

The S3 principal needs `s3:ListBucket` on the bucket and `s3:GetObject`, `s3:PutObject`, and `s3:DeleteObject` on the backup prefix. **Test Connection** checks list, write, and delete access with a small temporary object.

Scheduled backups use a standard five-field cron expression in UTC:

```text
0 2 * * *       Daily at 02:00
*/30 * * * *    Every 30 minutes
0 3 * * 0       Sundays at 03:00
```

The page shows the next run, last result, and remote archives. **Back Up Now** creates the same archive as the CLI, uploads it in chunks, and verifies its size and SHA-256 checksum. Remote retention runs after a successful upload and removes expired archives under the configured prefix only.

To restore, select **Restore** beside an archive and confirm its object key. The application downloads and verifies the archive before stopping. The browser disconnects while Mnesia and the HTTP listener restart, then reconnects to show the result. The current S3 connection, cron, and retention settings are preserved. The pre-restore directory is shown after a successful restore.

Use a private bucket with encryption and versioning. Backups contain application data and stored credentials.

## Upgrade and rollback

Create a backup and copy it to separate storage before an upgrade. Pull the new version, stop the old container, and start a new container with the same named volume. Do not run two containers on the same data volume at once, and do not delete the volume during the upgrade.

```bash
docker stop leveilleur
docker rm leveilleur
docker run -d --name leveilleur \
  -p 8080:8080 \
  -v leveilleur_data:/data \
  --restart unless-stopped \
  ghcr.io/kalvadtech/leveilleur:v0.1.0
```

Keep the previous image tag and backup until health checks and monitor checks pass. To roll back, start the previous image with the same volume. If the new version changed stored data, restore a compatible pre-upgrade archive with `backup restore` after starting the previous image.

## Main URLs

- `/`: live wallboard.
- `/monitors/:id`: monitor details and 24h SLA.
- `/status/:slug`: public or private project status page.
- `/admin/monitors`: monitor administration.
- `/admin/monitors/new`: create a monitor.
- `/admin/monitors/:id/edit`: edit a monitor.
- `/admin/projects`: project administration.
- `/admin/alert-channels`: alert channels.
- `/admin/settings`: OIDC, local users, API keys, Sentry, and other settings.
- `/admin/backups`: S3 settings, cron backups, retention, and restore.
- `/badges/projects/:slug.svg`: project health badge. Add `?metric=uptime` for 24h uptime.
- `/badges/monitors/:id.svg`: monitor health badge. Add `?metric=uptime` for 24h uptime.
- `/api/v1/*`: REST API.
- `/mcp`: MCP endpoint.
- `/healthz`: unauthenticated health check.

## Monitor types

### HTTP

Checks status code, latency, optional body text, headers, method, and redirects.

### TLS certificate

Checks certificate validity, chain, hostname, and expiry thresholds. `warn_days` and `critical_days` control the result.

`resolve_to` is an optional IPv4 or IPv6 override. It changes only the address used for the connection. SNI and certificate hostname checks still use the original hostname. This is useful for internal DNS or split-horizon DNS.

### TCP

Checks that a TCP connection can be opened. Set `host` and `port`. `banner_contains` is optional and checks text sent by the server after connecting.

### DNS

Checks DNS answers for `A`, `AAAA`, `CNAME`, `MX`, `NS`, or `TXT` queries. Set `name`, `query_type`, and an optional `expected` list. Every expected answer must be present. `server` and `port` can override the system DNS server.

```json
{
  "name": "Public DNS",
  "project_slug": "default",
  "type": "dns",
  "config": {
    "name": "example.com",
    "query_type": "A",
    "expected": ["192.0.2.10"],
    "server": "10.0.0.2",
    "port": 53
  },
  "interval_ms": 30000,
  "timeout_ms": 5000,
  "enabled": true
}
```

### Remote Le Veilleur

A central Le Veilleur can monitor another instance with a read-only API key:

```json
{
  "name": "Customer monitor",
  "project_slug": "default",
  "type": "leveilleur_node",
  "config": {
    "url": "https://watch.customer.example",
    "api_key": "lv_..."
  },
  "interval_ms": 30000,
  "timeout_ms": 5000,
  "enabled": true
}
```

Remote API keys and channel secrets are masked in read responses.

## REST and MCP

Create a project:

```bash
TOKEN='replace-with-your-api-key'
curl -H "Authorization: Bearer $TOKEN" \
  -H 'content-type: application/json' \
  -d '{"slug":"infra","name":"Infrastructure","public":true,"display_mode":"grid"}' \
  http://localhost:8080/api/v1/projects
```

Create an HTTP monitor:

```bash
curl -H "Authorization: Bearer $TOKEN" \
  -H 'content-type: application/json' \
  -d '{
    "name":"Example",
    "project_slug":"infra",
    "type":"http",
    "config": {
      "url":"https://example.com",
      "method":"GET",
      "expected_status":200,
      "headers":{},
      "body_contains":"Example Domain"
    },
    "interval_ms":30000,
    "timeout_ms":5000,
    "enabled":true
  }' \
  http://localhost:8080/api/v1/monitors
```

Run a check:

```bash
curl -X POST -H "Authorization: Bearer $TOKEN" \
  http://localhost:8080/api/v1/monitors/MONITOR_ID/check
```

Get long-term history with `GET /api/v1/monitors/MONITOR_ID/history?days=7`. Use `1`, `7`, or `30` days. The response includes checks, uptime, latency stats, daily availability, and downtime periods. Latency has `min_ms`, `max_ms`, `avg_ms`, `p50_ms`, `p95_ms`, and `p99_ms`. For more than one day, the percentiles are within about 5% of the exact value. Without `days`, the endpoint keeps its recent-result behavior. MCP `get_monitor_history` accepts the same optional `days` parameter.

MCP requires a write-scoped credential. Read-only keys can use REST read endpoints. MCP cannot access OIDC settings, bootstrap tokens, API keys, SMTP defaults, retention settings, or Sentry settings.

## Alert previews

Open **Admin > Alert Channels > Notification preview** to render an alert, recovery, or test event. Email shows the rendered HTML and plain-text version, ntfy shows the Markdown body, and webhooks show the JSON event. Preview mode never sends a notification or reads delivery credentials.

The REST endpoint is `POST /api/v1/alert-channels/:id/preview` with `kind` set to `alert`, `recovery`, or `test`, and an optional `monitor_id` for test events.

## SMTP TLS

Email channels verify the SMTP server certificate by default. The trust store is the OS CA store unless `tls_ca_file` is set in the channel config or in `smtp_defaults`. Set `tls_ca_file` to a PEM bundle or a self-signed relay certificate to trust a private CA.

Set `tls_hostname` when the relay address is an IP address or does not match the certificate name. The value is used for SNI and hostname verification.

These options are available through the API:

- `PUT /api/v1/alert-channels/:id` with `config.tls_ca_file` and `config.tls_hostname`.
- `PUT /api/v1/settings/smtp_defaults` with `tls_ca_file` and `tls_hostname`.

`tls => if_available` uses STARTTLS when the server advertises it. Certificate failures stop delivery and do not fall back to plaintext. Plaintext is used only when the server does not advertise STARTTLS. Set `tls => always` to refuse plaintext delivery in all cases.

## Badges

Public projects serve health and 24h uptime badges without authentication. Private projects and monitors hidden from the status page require a session or read-scoped API key. Badge responses use SVG and can be embedded in other dashboards or README files.

## Storage

Mnesia uses `$DATA_DIR/mnesia` and stores `disc_copies` on the local disk. The release uses a stable node name so Mnesia works after container recreation.

Single checks are kept for 24 hours by default. Change this with **Check retention (hours)** in **Admin > Settings > General**, or the `retention_hours` setting. The minimum is 24. Mnesia keeps its tables in memory: a monitor with a 30 second interval uses about 0.8 MB per day of checks.

Each check also updates one summary row per monitor and UTC day. It holds the check counts, latency stats, a latency histogram, and up to 100 downtime periods. The 7 and 30-day views read these rows. **History retention (days)**, or the `history_retention_days` setting, deletes older rows. The default is 365 and the minimum is 1.

Older versions wrote history to Parquet files under `$DATA_DIR/history`. These files are no longer read, and you can delete them. The first start after the upgrade builds the summary rows from the checks still in Mnesia, so the 7 and 30-day views fill up again over time. A `history_retention_days` of `0` becomes `365`.

## UI error reporting

HTML 500 responses show a branded error page with an error ID for matching server logs. JSON API errors are unchanged. Arizona mount failures, LiveView crashes, lost connections, and browser errors show a visible alert with reload and dismiss actions.

## Logging and Sentry

HTTP access logs include request ID, method, path, status, duration, and peer. Query strings, cookies, authorization headers, and bodies are not logged. `/healthz` logs at debug level.

Sentry events are sanitized, queued, and sent in the background. Passwords, tokens, DSNs, cookies, and authorization fields are filtered. Configure it in **Admin > Settings > Sentry** or with the environment variables above.

## Build and verify

```bash
rebar3 fmt
rebar3 lint
rebar3 compile
rebar3 eunit
rebar3 xref
rebar3 dialyzer
rebar3 as prod release
docker build -t leveilleur .
```

Use `rebar3 fmt --check` to check formatting without changing files. CI runs formatting, lint, compile, tests, xref, Dialyzer, and the release build.

The release requires Erlang/OTP 29 or newer. The Docker build includes ERTS and all runtime dependencies.
