# syntax=docker/dockerfile:1.7
#
# congenial-dollop: production image for Loops (https://github.com/joinloops/loops-server)
#
# Build:   docker build --build-arg LOOPS_VERSION=v1.0.0-beta.15 -t congenial-dollop .
#
# Design rules (these are what fix the permission problems seen upstream):
#   * Everything that ends up in /var/www/html is copied in with --chown=www-data.
#     No composer/npm step ever runs as root inside the final image.
#   * The container always runs as www-data (uid/gid 33). Nothing at runtime
#     needs root, so files created after a restart have the same owner as
#     files created on first boot.
#   * Only /var/www/html/storage is persistent (a named volume). bootstrap/cache
#     lives inside the image and is rebuilt on every start.

ARG PHP_VERSION=8.4
ARG NODE_VERSION=22

############################################
# 1. source: upstream code at a pinned tag
############################################
FROM alpine:3.22 AS source
ARG LOOPS_VERSION=v1.0.0-beta.15
ARG LOOPS_REPO=https://github.com/joinloops/loops-server.git
ADD --keep-git-dir=false ${LOOPS_REPO}#${LOOPS_VERSION} /src
# Drop upstream's own docker files so nobody mistakes them for ours.
RUN rm -f /src/Dockerfile /src/docker-compose.yml /src/.env.docker.example /src/DOCKER_COMPOSE_SETUP.md

############################################
# 2. base: PHP + extensions + ffmpeg
############################################
FROM serversideup/php:${PHP_VERSION}-fpm-nginx-trixie AS base
USER root
RUN install-php-extensions bcmath exif gd imagick intl \
 && apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg \
 && rm -rf /var/lib/apt/lists/* \
 && ffmpeg -hide_banner -version | head -1 \
 && ffprobe -hide_banner -version | head -1
USER www-data

############################################
# 3. vendor: composer dependencies (no dev)
############################################
FROM base AS vendor
WORKDIR /var/www/html
COPY --from=source --chown=www-data:www-data /src/composer.json /src/composer.lock ./
RUN composer install --no-dev --no-interaction --no-ansi --no-scripts --no-autoloader --prefer-dist \
 && rm -rf /var/www/.composer/cache /home/www-data/.composer/cache 2>/dev/null || true

############################################
# 4. assets: Vite frontend build
############################################
FROM node:${NODE_VERSION}-trixie-slim AS assets
# Vite bakes these into the JS bundle at build time. They only affect the
# embed script and the "download the app" page, so the defaults are harmless,
# but set them for a custom domain.
ARG VITE_APP_NAME=Loops
ARG VITE_APP_URL=https://loops.example.com
ARG VITE_APP_LOOPS_EMAILS_SUPPORT=support@example.com
ARG VITE_APP_LOOPS_EMAILS_DMCA=dmca@example.com
ENV VITE_APP_NAME=${VITE_APP_NAME} \
    VITE_APP_URL=${VITE_APP_URL} \
    VITE_APP_LOOPS_EMAILS_SUPPORT=${VITE_APP_LOOPS_EMAILS_SUPPORT} \
    VITE_APP_LOOPS_EMAILS_DMCA=${VITE_APP_LOOPS_EMAILS_DMCA}
WORKDIR /app
COPY --from=source /src/package.json /src/package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci --include=dev --no-audit --no-fund
COPY --from=source /src/ ./
RUN npm run build

############################################
# 5. final image
############################################
FROM base AS final
ARG LOOPS_VERSION=v1.0.0-beta.15
LABEL org.opencontainers.image.title="congenial-dollop" \
      org.opencontainers.image.description="Docker image for Loops (joinloops/loops-server)" \
      org.opencontainers.image.version="${LOOPS_VERSION}" \
      org.opencontainers.image.licenses="AGPL-3.0"

WORKDIR /var/www/html

COPY --from=source --chown=www-data:www-data /src/ ./
COPY --from=vendor --chown=www-data:www-data /var/www/html/vendor ./vendor
COPY --from=assets --chown=www-data:www-data /app/public/build ./public/build

# Docker-specific additions (config override, startup scripts, helpers).
COPY --chown=www-data:www-data docker/config/ ./docker/config/
COPY --chown=www-data:www-data docker/bin/ ./docker/bin/
COPY --chmod=755 docker/entrypoint.d/ /etc/entrypoint.d/
COPY --chmod=755 docker/sbin/ /usr/local/bin/

RUN set -eux; \
    # Files from a build context can carry any mode; normalize them.
    find docker -type d -exec chmod 755 {} +; \
    find docker -type f -exec chmod 644 {} +; \
    chmod 755 docker/bin/*; \
    # Keep upstream's filesystems config and wrap it with our switchable override.
    mv config/filesystems.php docker/config/filesystems.upstream.php; \
    cp docker/config/filesystems.php config/filesystems.php; \
    # Optimized autoloader + package discovery, as www-data.
    composer dump-autoload --no-dev --optimize --no-interaction --no-ansi; \
    # The public/storage symlink is part of the image, not created at runtime.
    rm -rf public/storage; ln -s ../storage/app/public public/storage; \
    # Pristine copy of storage/ so new files from upgrades can be synced into
    # the persistent volume (the volume hides the image's storage/ after first run).
    mkdir -p /var/www/html/docker/storage-skeleton; \
    cp -a storage/. docker/storage-skeleton/; \
    rm -rf node_modules tests .github; \
    echo "${LOOPS_VERSION}" > docker/LOOPS_VERSION

ENV LOOPS_VERSION=${LOOPS_VERSION} \
    PHP_OPCACHE_ENABLE=1 \
    PHP_MEMORY_LIMIT=512M \
    PHP_POST_MAX_SIZE=512M \
    PHP_UPLOAD_MAX_FILE_SIZE=512M \
    PHP_MAX_EXECUTION_TIME=300 \
    FFMPEG_BINARIES=/usr/bin/ffmpeg \
    FFPROBE_BINARIES=/usr/bin/ffprobe \
    AUTORUN_ENABLED=false \
    AUTORUN_LARAVEL_STORAGE_LINK=false \
    AUTORUN_LARAVEL_MIGRATION_ISOLATION=false

EXPOSE 8080
USER www-data
# Loads generated secrets (see docker/sbin/loops-entrypoint), then runs the
# base image's entrypoint. Setting ENTRYPOINT resets CMD, so restate it.
ENTRYPOINT ["loops-entrypoint"]
CMD ["/init"]
