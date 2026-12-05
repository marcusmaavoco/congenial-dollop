#!/bin/sh
###################################################
# congenial-dollop: 45-loops-prepare.sh
###################################################
# Runs in every container (app, horizon, scheduler) before Laravel starts.
# Never needs root: it only checks and repairs what www-data owns.
set -e
script_name="loops-prepare"
APP_DIR="/var/www/html"
STORAGE="$APP_DIR/storage"

say() { echo "👉 $script_name: $*"; }
die() { echo "❌ $script_name: $*" >&2; exit 1; }

# 1. Required configuration -------------------------------------------------
[ -n "$APP_KEY" ] || die "APP_KEY is empty and no generated key was found.
The 'init' service generates it on 'docker compose up'. If you run the image
without it, set APP_KEY in .env (echo \"base64:\$(openssl rand -base64 32)\")."

[ -n "$APP_URL" ] || die "APP_URL is empty. Set it in .env (e.g. https://loops.example.com)."

# 2. Storage must be writable by the user we run as -------------------------
probe="$STORAGE/.write-test-$$"
if ! ( : > "$probe" ) 2>/dev/null; then
    die "$STORAGE is not writable by $(id -un) (uid $(id -u)).
This happens when the volume was created or touched by root.
Fix it once with:
    docker compose run --rm --user root --no-deps --entrypoint chown app -R 33:33 /var/www/html/storage
(The 'init' service in the example compose.yml does this automatically on every 'up'.)"
fi
rm -f "$probe"

# Anything inside storage owned by another user (typically root, from a
# `docker compose exec -u root ...` or a restored backup) will make Laravel
# fail later with "Permission denied" when it writes a log, cache or upload.
# Stop now with a clear message instead of failing randomly at runtime.
foreign="$(find "$STORAGE" ! -user "$(id -u)" -print 2>/dev/null | head -n 5)"
if [ -n "$foreign" ]; then
    die "files in $STORAGE are not owned by $(id -un) (uid $(id -u)), e.g.:
$foreign
Fix with:   docker compose up -d        (re-runs the init service)
or:         docker compose run --rm --user root --no-deps --entrypoint chown app -R 33:33 /var/www/html/storage
To avoid this, never run artisan as root: plain 'docker compose exec app php artisan ...' already runs as www-data."
fi

# 3. Sync files shipped with the release into the volume --------------------
# A named volume hides the image's storage/ after its first use, so files added
# by a newer Loops release (page templates, default avatars, ...) would never
# appear. Copy anything missing, never overwrite existing files.
cp -a --update=none "$APP_DIR/docker/storage-skeleton/." "$STORAGE/"

mkdir -p \
    "$STORAGE/app/public" \
    "$STORAGE/app/private" \
    "$STORAGE/app/avatar-temp" \
    "$STORAGE/framework/cache/data" \
    "$STORAGE/framework/sessions" \
    "$STORAGE/framework/views" \
    "$STORAGE/framework/testing" \
    "$STORAGE/logs" \
    "$STORAGE/tmp"

# 4. OAuth (Passport) keys, generated once, private ----------------------------
# Only the "app" container (AUTORUN_ENABLED=true) creates them; workers wait for
# the app to be healthy, so the keys always exist by the time they start.
if [ "$AUTORUN_ENABLED" = "true" ]; then
    if [ ! -s "$STORAGE/oauth-private.key" ] || [ ! -s "$STORAGE/oauth-public.key" ]; then
        say "Generating Passport OAuth keys"
        rm -f "$STORAGE/oauth-private.key" "$STORAGE/oauth-public.key"
        php "$APP_DIR/artisan" passport:keys --force --no-interaction
    fi
    chmod 600 "$STORAGE/oauth-private.key" "$STORAGE/oauth-public.key"
fi

# 5. Workers: cache the config now, while the generated secrets are in the
# environment, so `docker compose exec horizon php artisan ...` sees them too.
# (The app container caches config in the base image's 50-laravel-automations.)
if [ "$AUTORUN_ENABLED" != "true" ]; then
    php "$APP_DIR/artisan" config:cache --no-interaction >/dev/null
fi

say "storage ready ($STORAGE), running as $(id -un)"
