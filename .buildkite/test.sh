#!/usr/bin/env bash
# Lint and the test suite, run natively on the Pi as a gate before the real
# build/deploy steps. The security scans (brakeman, importmap audit) stay in
# GitHub Actions (.github/workflows/ci.yml) — they run on every PR, before a
# branch ever reaches the Pi. rubocop is advisory only here: a style nit
# doesn't get to block a deploy the way a failing test should.
#
# Runs against the Dockerfile's "build" stage. Building it here warms Docker's
# layer cache for build.sh's later full build, so this isn't wasted time — the
# native gem compilation only happens once either way.
#
# Nothing from the checkout is mounted into the container, so nothing is left
# behind in it owned by root for the agent to trip over on the next clean.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

: "${IMAGE_NAME:=yonas}"
: "${BUILDKITE_COMMIT:=local}"
TEST_IMAGE="$IMAGE_NAME:test-$BUILDKITE_COMMIT"

echo "--- building the build stage (test gems included)"
docker build --target build -t "$TEST_IMAGE" .

cleanup() { docker rmi -f "$TEST_IMAGE" >/dev/null 2>&1 || true; }
trap cleanup EXIT

echo "--- test database and rspec"
# One container, not two: db:test:prepare's sqlite file needs to still be there
# when rspec runs, and a separate `docker run` would start from a clean image.
docker run --rm -e RAILS_ENV=test "$TEST_IMAGE" \
  bash -c "bin/rails db:test:prepare && bundle exec rspec"

echo "--- rubocop (advisory — does not fail the build)"
if docker run --rm "$TEST_IMAGE" bin/rubocop; then
  echo "rubocop: clean"
else
  echo "^^^ +++"
  echo "rubocop found style violations (shown above) — not failing the build for it."
fi
