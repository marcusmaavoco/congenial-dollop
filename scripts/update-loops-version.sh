#!/bin/sh
# Pin this repo to the latest upstream Loops release (or a given tag).
# Usage: ./scripts/update-loops-version.sh            # latest release
#        ./scripts/update-loops-version.sh v1.0.0-beta.15
set -e
cd "$(dirname "$0")/.."

new="$1"
if [ -z "$new" ]; then
    # Highest version tag, pre-releases included (Loops is still in beta).
    new="$(git ls-remote --tags --refs https://github.com/joinloops/loops-server.git \
        | awk -F/ '{print $3}' | grep -E '^v[0-9]' | sort -V | tail -n 1)"
fi
[ -n "$new" ] || { echo "Could not determine the latest Loops version." >&2; exit 1; }

old="$(sed -n 's/^ARG LOOPS_VERSION=//p' Dockerfile | head -n 1)"
if [ "$old" = "$new" ]; then
    echo "Already pinned to $new."
    exit 0
fi

sed -i "s/$old/$new/g" Dockerfile compose.yml .env.example
[ -f .env ] && sed -i "s/^LOOPS_VERSION=.*/LOOPS_VERSION=$new/" .env

echo "Pinned Loops $old -> $new in Dockerfile, compose.yml, .env.example and .env (if present)."
echo "Release notes: https://github.com/joinloops/loops-server/releases/tag/$new"
echo "Next: docker compose build && docker compose up -d"
