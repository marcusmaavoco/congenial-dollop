#!/bin/sh
###################################################
# congenial-dollop: 55-loops-init.sh
###################################################
# Runs only in the "app" container (AUTORUN_ENABLED=true), after the base
# image's 50-laravel-automations.sh has waited for the database and run
# migrations. Every step is idempotent, so restarts are safe.
set -e
script_name="loops-init"

if [ "$AUTORUN_ENABLED" != "true" ]; then
    exit 0
fi

cd /var/www/html

# Seeds default settings on a fresh database, creates the admin account from
# LOOPS_ADMIN_* variables if requested, and runs boot-time checks.
php docker/bin/loops-bootstrap.php

# Clear Loops' own caches (vite manifest, settings file, side links) so an
# upgraded image never serves stale data. Same thing upstream runs after
# `composer install`.
php artisan app:composer-post-install-command --no-interaction || \
    echo "⚠️  $script_name: post-install cache refresh failed (non-fatal)"

echo "👉 $script_name: Loops ${LOOPS_VERSION:-unknown} is initialized"
