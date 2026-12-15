#!/usr/bin/env bash
# Fails early on the things that actually break this deployment: an agent that
# cannot reach docker, a missing master key, and a storage volume that isn't
# there when it should be.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source .buildkite/master-key.sh

: "${STORAGE_VOLUME:=yonas-storage}"

echo "--- host"
echo "arch:    $(uname -m)"
echo "kernel:  $(uname -r)"
echo "memory:  $(awk '/MemTotal/ {printf "%.1f GB", $2/1024/1024}' /proc/meminfo 2>/dev/null || echo unknown)"
echo "docker:  $(docker --version)"
echo "compose: $(docker compose version --short)"

echo "--- docker access"
# The deploy scripts call docker directly rather than through sudo, so the agent
# user has to be in the docker group.
if ! docker info >/dev/null 2>&1; then
  echo "^^^ +++"
  echo "$(whoami) cannot talk to the docker daemon."
  echo "  sudo usermod -aG docker $(whoami) && sudo systemctl restart buildkite-agent"
  exit 1
fi
echo "$(whoami) can reach the docker daemon"

echo "--- secrets"
resolve_master_key
echo "present: $key_source"

echo "--- database"
# db:prepare in the entrypoint creates and migrates a missing database, so a
# missing storage volume would bring the bot up healthy and empty — every
# server's config and every player build gone — rather than failing. The SQLite
# database lives in a Docker-managed named volume (compose.yaml), not in the
# checkout, so it survives Buildkite's `git clean -ffxdq`.
if docker volume inspect "$STORAGE_VOLUME" >/dev/null 2>&1; then
  echo "$STORAGE_VOLUME volume present"
elif [[ "${ALLOW_EMPTY_DB:-}" == "1" ]]; then
  echo "no $STORAGE_VOLUME volume — creating it because ALLOW_EMPTY_DB=1"
  docker volume create "$STORAGE_VOLUME" >/dev/null
else
  echo "^^^ +++"
  echo "There is no $STORAGE_VOLUME docker volume on this host."
  echo "Deploying now would start the bot on an empty database. If this really"
  echo "is a first install with no data to preserve, re-run the build with"
  echo "ALLOW_EMPTY_DB=1 set in the environment."
  exit 1
fi
