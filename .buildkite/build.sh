#!/usr/bin/env bash
# Builds the image tagged with the commit, so a bad deploy can be rolled back to
# a previous tag rather than rebuilt from git.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

: "${IMAGE_NAME:=yonas}"
: "${BUILDKITE_COMMIT:=local}"

# The date busts the cache on the Dockerfile's apt-get upgrade layer, so the
# first build of each day picks up whatever Debian has patched since. Later
# builds that day reuse it.
apt_refresh=$(date -u +%F)

echo "--- building $IMAGE_NAME:$BUILDKITE_COMMIT (apt refresh: $apt_refresh)"
# --pull keeps the base image current, but it re-resolves the ruby image from
# docker.io on every build, and the Pi's network is not always up to that. Fall
# back to the cached base rather than failing a deploy over it.
if ! docker build --pull --build-arg APT_REFRESH="$apt_refresh" -t "$IMAGE_NAME:$BUILDKITE_COMMIT" .; then
  echo "build with --pull failed; retrying against the cached base image"
  docker build --build-arg APT_REFRESH="$apt_refresh" -t "$IMAGE_NAME:$BUILDKITE_COMMIT" .
fi

echo "--- image"
docker image inspect "$IMAGE_NAME:$BUILDKITE_COMMIT" \
  --format 'size: {{.Size}} bytes  arch: {{.Architecture}}  created: {{.Created}}'

# The image is the only place compiled assets come from. If precompilation
# quietly produced nothing, catch it here rather than at runtime.
echo "--- asset check"
docker run --rm --entrypoint sh "$IMAGE_NAME:$BUILDKITE_COMMIT" -c '
  set -e
  manifest=$(ls -1 /rails/public/assets/.sprockets-manifest-*.json 2>/dev/null | head -1)
  if [ -z "$manifest" ]; then
    echo "no sprockets manifest in /rails/public/assets — assets:precompile did not run"
    exit 1
  fi
  echo "compiled files: $(ls -1 /rails/public/assets | wc -l)"
'

# A last look for secrets that should never have been copied in. .dockerignore
# covers the ones we know about; this catches a new one before it ships. The
# .yml.enc credential files are meant to be there: they are encrypted, and
# useless without the key this looks for.
echo "--- secret check"
leaked=$(docker run --rm --entrypoint sh "$IMAGE_NAME:$BUILDKITE_COMMIT" -c \
  'ls -A /rails /rails/config /rails/config/credentials 2>/dev/null | grep -E "^(\.env.*|.*\.key)$" || true')
if [[ -n "$leaked" ]]; then
  echo "^^^ +++"
  echo "These files were baked into the image and must be added to .dockerignore:"
  echo "$leaked"
  exit 1
fi
echo "clean — no credential files in the image"
