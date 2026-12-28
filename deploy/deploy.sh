#!/bin/sh
set -eu

: "${SPROUT_VERSION:?SPROUT_VERSION is required}"
DEPLOY_DIR=${DEPLOY_DIR:-/opt/sprout}
cd "$DEPLOY_DIR"

compose() {
  docker compose --env-file .env "$@"
}

previous_version=$(sed -n 's/^SPROUT_VERSION=//p' .env)
compose config -q
compose pull sprout

if ! compose up --wait --wait-timeout 90 --no-deps --pull never sprout; then
  echo "sprout failed to start or become healthy: $SPROUT_VERSION" >&2
  if [ -z "$previous_version" ] || [ "$previous_version" = "$SPROUT_VERSION" ]; then
    echo "no previous sprout version is available for rollback" >&2
  elif ! SPROUT_VERSION="$previous_version" compose pull sprout; then
    echo "failed to pull rollback image: $previous_version" >&2
  elif ! SPROUT_VERSION="$previous_version" compose up --pull never --wait --wait-timeout 90 --no-deps sprout; then
    echo "rollback failed: $previous_version" >&2
  fi
  exit 1
fi

# Record the healthy app even if the separate Caddy startup fails.
next_env=$(mktemp .env.XXXXXX)
trap 'rm -f "$next_env"' 0
sed '/^SPROUT_VERSION=/d' .env > "$next_env"
printf 'SPROUT_VERSION=%s\n' "$SPROUT_VERSION" >> "$next_env"
mv "$next_env" .env
trap - 0

compose up --wait --wait-timeout 30 --no-deps caddy
compose ps
