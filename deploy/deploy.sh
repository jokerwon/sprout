#!/bin/sh
set -eu

: "${SPROUT_VERSION:?SPROUT_VERSION is required}"
DEPLOY_DIR=${DEPLOY_DIR:-/opt/sprout}
cd "$DEPLOY_DIR"

compose() {
  docker compose --env-file .env "$@"
}

previous_version=$(sed -n 's/^SPROUT_VERSION=//p' .env 2>/dev/null | head -n 1 || true)
SPROUT_VERSION="$SPROUT_VERSION" compose config -q
SPROUT_VERSION="$SPROUT_VERSION" compose pull sprout-sync
SPROUT_VERSION="$SPROUT_VERSION" compose up -d sprout-sync

container_id=$(SPROUT_VERSION="$SPROUT_VERSION" compose ps -q sprout-sync)
healthy=false
for _ in $(seq 1 30); do
  status=$(docker inspect --format '{{.State.Health.Status}}' "$container_id" 2>/dev/null || true)
  if [ "$status" = healthy ]; then
    healthy=true
    break
  fi
  if [ "$status" = unhealthy ]; then
    break
  fi
  sleep 2
done

if [ "$healthy" != true ]; then
  echo "sprout-sync health check failed for $SPROUT_VERSION" >&2
  if [ -z "$previous_version" ] || [ "$previous_version" = "$SPROUT_VERSION" ]; then
    echo "no previous sprout-sync version is available for rollback" >&2
    exit 1
  fi

  echo "rolling back sprout-sync to $previous_version" >&2
  if ! SPROUT_VERSION="$previous_version" compose pull sprout-sync; then
    echo "failed to pull rollback image $previous_version" >&2
    exit 1
  fi
  if ! SPROUT_VERSION="$previous_version" compose up -d sprout-sync; then
    echo "failed to start rollback image $previous_version" >&2
    exit 1
  fi

  rollback_id=$(SPROUT_VERSION="$previous_version" compose ps -q sprout-sync)
  rollback_healthy=false
  for _ in $(seq 1 30); do
    rollback_status=$(docker inspect --format '{{.State.Health.Status}}' "$rollback_id" 2>/dev/null || true)
    if [ "$rollback_status" = healthy ]; then
      rollback_healthy=true
      break
    fi
    if [ "$rollback_status" = unhealthy ]; then
      break
    fi
    sleep 2
  done
  if [ "$rollback_healthy" != true ]; then
    echo "rollback health check failed for $previous_version" >&2
    exit 1
  fi
  echo "rollback completed: $previous_version" >&2
  exit 1
fi

if grep -q '^SPROUT_VERSION=' .env 2>/dev/null; then
  sed "s/^SPROUT_VERSION=.*/SPROUT_VERSION=$SPROUT_VERSION/" .env > .env.next
else
  cat .env > .env.next
  printf '\nSPROUT_VERSION=%s\n' "$SPROUT_VERSION" >> .env.next
fi
mv .env.next .env
compose ps
