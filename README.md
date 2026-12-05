<p align="center">
  <img src="assets/icon-128.png" width="128" height="128" alt="congenial-dollop icon">
</p>

<h1 align="center">congenial-dollop</h1>

<p align="center">A working Docker image for <a href="https://github.com/joinloops/loops-server">Loops</a>, the federated short-video server.<br>
With an example <code>compose.yml</code> and <code>.env</code>. Permissions are designed to survive restarts.</p>

---

## What you get

| | |
|---|---|
| **Image** | `ghcr.io/marcusmaavoco/congenial-dollop`, PHP 8.4 FPM + nginx ([serversideup/php](https://serversideup.net/open-source/docker-php/)), FFmpeg, amd64 + arm64 |
| **Stack** | `app` (web), `horizon` (queues and video transcoding), `scheduler`, `mysql` 8.4, `redis` 7 |
| **Storage** | Local volume by default. S3/R2/B2/MinIO is one variable away. |
| **First admin** | Created automatically from `.env` on first start |
| **HTTPS** | Not included: the app listens on `127.0.0.1:8080` for your own reverse proxy |

## Quick start

```bash
git clone https://github.com/marcusmaavoco/congenial-dollop.git loops && cd loops

cp .env.example .env
nano .env                         # section 1: APP_URL, admin username/email

docker compose up -d
docker compose logs app | grep "Log in with"     # generated admin password
```

The encryption key and the database, Redis and admin passwords are **generated on the first start**. You don't have to make any up. Point your reverse proxy at `127.0.0.1:8080` (see [Reverse proxy](#reverse-proxy)), open your domain and log in. Then change the admin password.

Email defaults to `MAIL_MAILER=log`, which writes mail to the log instead of sending it. Set up SMTP (section 3 of `.env`) before opening sign-ups, because verification emails need it.

> Prefer building yourself? Set `LOOPS_IMAGE=congenial-dollop:local` in `.env` and run `docker compose build`.

## What happens on start

Every container runs as **`www-data` (uid 33)**, always. Nothing runs as root at runtime.

1. **`init`** (one-shot, root) runs on every `docker compose up`, then exits:
   - generates every secret left empty in `.env` and stores it in the `loops-secrets` volume. Later starts reuse it. A value set in `.env` always wins.
   - runs `chown -R 33:33` on the storage volume
2. **`app`** then does the following. Every step is safe to repeat:
   - loads the generated secrets, checks `APP_KEY` and `APP_URL`, and that storage is writable and owned by `www-data`
   - copies files new to this release into the storage volume, never overwriting existing ones
   - generates the Passport OAuth keys once (mode `600`)
   - waits for MySQL, runs migrations, caches config, routes and views
   - seeds default settings on an empty database only
   - creates the admin account from `LOOPS_ADMIN_*` if it doesn't exist yet
   - runs upstream's boot-time checks
3. **`horizon`** and **`scheduler`** start once `app` is healthy.

## Configuration

Everything lives in `.env`. [`.env.example`](.env.example) has four sections: **1. Must change**, **2. Secrets** (leave empty to generate), **3. Optional**, and **4. Leave as is**. The most important settings:

| Variable | Meaning |
|---|---|
| `APP_URL` | Public URL as users see it, e.g. `https://loops.example.com` |
| `LOOPS_ADMIN_USERNAME` / `_EMAIL` | First admin. Username 3–50 chars `[A-Za-z0-9_-]` |
| `APP_KEY`, `DB_PASSWORD`, `DB_ROOT_PASSWORD`, `REDIS_PASSWORD`, `LOOPS_ADMIN_PASSWORD` | Leave empty to generate them. Show them with `docker compose exec app loops-secrets`. **Never change `APP_KEY` after install.** |
| `LOOPS_STORAGE_DRIVER` | `local` (default) or `s3` |
| `LOOPS_BIND` / `LOOPS_PORT` | Published address, default `127.0.0.1:8080` |
| `UPLOAD_MAX_SIZE` | nginx and PHP upload limit (default `512M`). Loops' own per-video limit is set in the admin panel. |
| `TRUSTED_PROXY` | `local` (proxy on the same host or Docker network), `cloudflare`, or `off` |
| `MAIL_*` | Defaults to `log` (no delivery). Set SMTP for sign-up verification and password resets. |

After changing `.env`, run `docker compose up -d` (not `restart`) so the containers pick it up.

### Switching to S3 later

```env
LOOPS_STORAGE_DRIVER=s3
AWS_ACCESS_KEY_ID=...
AWS_SECRET_ACCESS_KEY=...
AWS_DEFAULT_REGION=auto
AWS_BUCKET=loops
AWS_ENDPOINT=https://<account>.r2.cloudflarestorage.com   # omit for AWS
AWS_USE_PATH_STYLE_ENDPOINT=false                         # true for MinIO
AWS_URL=https://media.example.com                         # public bucket/CDN URL
```

Then `docker compose up -d`. No rebuild is needed. Existing local media is **not** moved. Copy it yourself first, for example with `rclone copy` from the volume's `app/public/` folder into the bucket.

How it works: Loops reads and writes all media through the disk named `s3`. [`docker/config/filesystems.php`](docker/config/filesystems.php) loads upstream's config unchanged and, unless the driver is `s3`, points that disk at `storage/app/public`, served from `APP_URL/storage`.

## Reverse proxy

**Caddy**
```caddy
loops.example.com {
    request_body max_size 512MB
    reverse_proxy 127.0.0.1:8080
}
```

**nginx**
```nginx
server {
    listen 443 ssl http2;
    server_name loops.example.com;
    # ssl_certificate ...; ssl_certificate_key ...;
    client_max_body_size 512M;

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-Host $host;
        proxy_read_timeout 300s;
    }
}
```

**Proxy running in Docker** (Traefik, Nginx Proxy Manager, Caddy, ...): set `PROXY_NETWORK=<your proxy's network>` and `PROXY_NETWORK_EXTERNAL=true` in `.env`, run `docker compose up -d`, and proxy to `http://app:8080`. Alternatively, leave the defaults and attach your proxy to the `loops-proxy` network. You can then remove the `ports:` line from `app`.

### Networks

| Network | Members | Internet |
|---|---|---|
| `db` (internal) | mysql, redis, app, horizon, scheduler | none: the databases can't reach out or be reached from outside |
| `proxy` (`loops-proxy`) | app, horizon, scheduler | yes: proxy access to the app, and outbound for federation, mail, S3 |

## Everyday commands

```bash
docker compose exec app php artisan <command>     # runs as www-data, which is correct
docker compose exec app php artisan create-admin-account   # extra admins, interactive
docker compose logs -f app horizon
docker compose exec app php artisan horizon:status
```

> **Never** run artisan with `-u root`. Files it creates in storage would be owned by root and break the app later. If it does happen, see [Troubleshooting](#troubleshooting).

## Upgrading

With the published image:
```bash
docker compose pull && docker compose up -d
```

When building yourself, pin the newest [release](https://github.com/joinloops/loops-server/releases) and rebuild:
```bash
./scripts/update-loops-version.sh        # or: ./scripts/update-loops-version.sh v1.0.0-beta.16
docker compose build && docker compose up -d
```
Migrations run automatically on start. Back up first.

## Backups

You need four things: the **`.env` file**, the **secrets**, the **database**, and the **storage volume**. Storage holds media, OAuth keys and logs.

```bash
# secrets: the simplest backup is to paste them into .env, so they live there from now on
docker compose exec app loops-secrets >> .env

# database
docker compose exec mysql sh -c 'mysqldump -uroot -p"$(cat /var/lib/loops-secrets/db_root_password)" --single-transaction "$MYSQL_DATABASE"' | gzip > loops-db.sql.gz

# storage volume
docker run --rm -v loops_loops-storage:/data -v "$PWD":/backup alpine tar czf /backup/loops-storage.tgz -C /data .
```

## Troubleshooting

**`❌ loops-prepare: files in /var/www/html/storage are not owned by www-data`**
Something wrote to storage as root. Run `docker compose up -d` to re-run `init`, which fixes it, and the app comes back by itself. A container that won't start checks this at boot rather than failing with random `Permission denied` errors later.

**Login does nothing / "An error occurred during login"**: `APP_URL` must match the address in your browser exactly (`localhost` ≠ `127.0.0.1`, `http` ≠ `https`, port included). The frontend sends login and API calls to `APP_URL`, so any mismatch makes them cross-origin and the browser drops them. Fix `.env`, then `docker compose up -d`. For a local test over plain HTTP, also set `FORCE_HTTPS=false` and `SESSION_SECURE_COOKIE=false`.

**Forgot the generated admin password**: `docker compose exec app loops-secrets` shows it, unless you've changed it since in the UI.

**`APP_KEY is empty`**: the `init` service didn't run. Use `docker compose up -d` from this repo, or set `APP_KEY=base64:$(openssl rand -base64 32)` in `.env`.

**MySQL "Access denied" after changing `DB_PASSWORD`**: MySQL keeps the password it was created with. Put the old value back (from `loops-secrets`, or your backup), or change it inside MySQL first.

**Admin account not created**: check `docker compose logs app | grep loops-bootstrap`. The reason (for example an invalid username) is printed there. Fix `.env` and run `docker compose up -d`.

**Uploads fail with 413**: raise `UPLOAD_MAX_SIZE` and your proxy's body-size limit, plus the max video size in the Loops admin panel.

**Video stuck "processing"**: `docker compose logs horizon`. Transcoding runs there.

## Repository layout

```
Dockerfile                      multi-stage build (source tag → composer → vite → runtime)
compose.yml                     example stack
.env.example                    all settings, commented
docker/entrypoint.d/            startup scripts (run by the base image, as www-data)
docker/bin/loops-bootstrap.php  first-run: seed settings, create admin, boot checks
docker/config/filesystems.php   local/S3 switch for the "s3" disk
docker/sbin/                    loops-init (secrets + perms), loops-entrypoint, loops-secrets
scripts/update-loops-version.sh pin the latest upstream Loops release
.github/workflows/docker.yml    multi-arch build → GHCR
```

## Licence & credits

Loops is © its authors and licensed under AGPL-3.0: <https://github.com/joinloops/loops-server>. This repository only packages it and is not affiliated with the Loops project.
