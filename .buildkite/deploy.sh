#!/usr/bin/env bash
# Swap in the commit that just passed, then wait for the app to actually answer.
# Runs from the Buildkite checkout, but the database lives in a Docker-managed
# named volume, so cleaning the checkout never touches it.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source .buildkite/master-key.sh

: "${IMAGE_NAME:=yonas}"
: "${BUILDKITE_COMMIT:=local}"
: "${LEGACY_CONTAINER:=yonas}"

export IMAGE_TAG="$BUILDKITE_COMMIT"
export IMAGE_NAME

# Interpolated by compose out of this process's environment; never written to a
# file in the checkout.
resolve_master_key

# Records what was running, so a rollback has something to roll back to.
previous=$(docker inspect --format '{{.Config.Image}}' \
  "$(docker compose ps -q web 2>/dev/null || true)" 2>/dev/null || echo none)
echo "--- currently deployed: $previous"

# Before compose, this pipeline ran a bare `docker run --name yonas`. That
# container holds port 3001 and the same SQLite database, so it has to stop
# before compose can start — but it is only stopped, not removed, until the new
# one has answered, so a failed first deploy can put it straight back.
legacy=""
if docker inspect "$LEGACY_CONTAINER" >/dev/null 2>&1 \
  && [[ -z "$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project"}}' "$LEGACY_CONTAINER")" ]]; then
  legacy="$LEGACY_CONTAINER"
  echo "--- stopping pre-compose container: $legacy ($(docker inspect --format '{{.Config.Image}}' "$legacy"))"
  docker stop "$legacy" >/dev/null
fi

roll_back() {
  echo "--- rolling back"
  if [[ -n "$legacy" ]]; then
    echo "restoring the pre-compose container $legacy"
    docker compose down || true
    docker start "$legacy" || echo "could not restart $legacy; the bot is down."
    return
  fi
  if [[ "$previous" == none || -z "$previous" ]]; then
    echo "Nothing was running before this deploy, so there is nothing to roll"
    echo "back to. Leaving the failed container up for inspection:"
    echo "  docker compose logs -f web"
    return
  fi
  if ! docker image inspect "$previous" >/dev/null 2>&1; then
    echo "The previous image ($previous) is no longer on this host — pruned."
    echo "Roll back by re-running the pipeline on the last good commit."
    return
  fi
  echo "restoring $previous"
  IMAGE_TAG="${previous##*:}" docker compose up -d || \
    echo "rollback also failed; the bot is down. docker compose logs -f web"
}

echo "--- starting $IMAGE_NAME:$IMAGE_TAG"
# db:prepare runs from the entrypoint, so migrations land before the server
# accepts a request and before the bot connects.
#
# `up` exits non-zero when a container never turns healthy, and set -e would
# then skip the log dump below — leaving the build output saying only "container
# is unhealthy", which says nothing about why.
if ! docker compose up -d --remove-orphans; then
  echo "^^^ +++"
  echo "Containers failed to start. web:"
  docker compose logs --tail 80 web || docker logs --tail 80 "${COMPOSE_PROJECT_NAME:-yonas}-web-1" || true
  roll_back
  exit 1
fi

echo "--- waiting for health"
deadline=$(( SECONDS + 300 ))
while true; do
  cid=$(docker compose ps -q web 2>/dev/null || true)
  status=$(docker inspect --format '{{.State.Health.Status}}' "$cid" 2>/dev/null || echo starting)
  echo "$(( SECONDS ))s: $status"

  [[ "$status" == "healthy" ]] && break

  # Docker only reports unhealthy after start_period has elapsed and the probe
  # has failed `retries` times, so this is a settled verdict, not a slow boot.
  if [[ "$status" == "unhealthy" ]]; then
    echo "^^^ +++"
    echo "web went unhealthy. Last 80 lines:"
    docker compose logs --tail 80 web
    roll_back
    exit 1
  fi

  if (( SECONDS > deadline )); then
    echo "^^^ +++"
    echo "web never became healthy within 300s. Last 80 lines:"
    docker compose logs --tail 80 web
    roll_back
    exit 1
  fi
  sleep 5
done

# Only now, with a container that has actually answered /up. Tagging before this
# would leave `latest` pointing at a broken image for every bare
# `docker compose up`.
echo "--- tagging $IMAGE_NAME:$IMAGE_TAG as latest"
docker tag "$IMAGE_NAME:$IMAGE_TAG" "$IMAGE_NAME:latest"

if [[ -n "$legacy" ]]; then
  echo "--- removing the pre-compose container $legacy"
  docker rm "$legacy" >/dev/null || true
fi

echo "--- running processes"
docker compose ps

# /up only proves puma is answering. The bot logs in on a thread started after
# boot (lib/puma/plugin/discord_bot.rb), so a bad token or a Discord outage
# leaves a healthy container with no bot in it. Reported, not rolled back: the
# previous image would fail the same way on either cause.
echo "--- discord bot"
sleep 20
if docker compose logs web 2>/dev/null | grep -q "Discord bot failed to start"; then
  echo "^^^ +++"
  echo "The web server is up but the Discord bot failed to start:"
  docker compose logs web | grep -A 15 "Discord bot failed to start" | tail -30
else
  docker compose logs --tail 15 web || true
fi

echo "--- state"
docker compose exec -T web bin/rails runner '
  puts "servers configured: #{ServerConfig.count}"
  puts "player builds:      #{PlayerBuild.count}"
  puts "applications:       #{CompanyApplication.count}"
' || echo "(could not read state; check the logs above)"

# Keep the last few commit-tagged images so a rollback has somewhere to go.
echo "--- pruning"
docker images "$IMAGE_NAME" --format '{{.Tag}} {{.ID}}' \
  | grep -v '^latest ' \
  | tail -n +6 \
  | awk '{print $2}' \
  | xargs -r docker rmi -f 2>/dev/null || true
docker image prune -f
