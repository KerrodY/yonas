#!/usr/bin/env bash
# Scans the built image for known vulnerabilities in its system packages and
# gems. The specs prove the image works; nothing else looks at what Debian and
# the base image brought along.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

: "${IMAGE_NAME:=yonas}"
: "${BUILDKITE_COMMIT:=local}"

# Pinned by digest, not just by tag: a scanner is a third-party binary running
# on the deploy box, and a tag can be repointed at something else. Bump both
# halves together when upgrading.
: "${TRIVY_IMAGE:=aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36}"

# Only what can be acted on fails the step. Debian always carries low-severity
# findings with no fix published, and flagging those on every build would bury
# the ones worth acting on. The pipeline runs this as a soft fail, so a failure
# here is a warning on the build rather than a blocked deploy.
: "${TRIVY_SEVERITY:=HIGH,CRITICAL}"

image="$IMAGE_NAME:$BUILDKITE_COMMIT"

# In the checkout, not /tmp: newer Debian keeps /tmp in RAM, and an image
# tarball of several hundred megabytes does not belong in a Pi's memory.
workdir=$(mktemp -d "$PWD/.image-scan.XXXXXX")
trap 'rm -rf "$workdir"' EXIT

# The image is handed over as a tarball rather than through the Docker socket:
# mounting the socket would give the scanner root on the Pi.
echo "--- exporting $image"
docker save "$image" -o "$workdir/image.tar"

echo "--- scanning ($TRIVY_SEVERITY, fixable only)"
# The named volume keeps the vulnerability database between builds, so only the
# first run pays for the full download.
#
# Jars are skipped: a few gems (concurrent-ruby among them) ship one for
# JRuby, which this app never loads. Finding them makes Trivy fetch a separate
# Java database that takes minutes on the Pi and pushed the first run past its
# timeout. The timeout is raised as well, for a slow SD card or a cold cache.
#
# Findings exit with a code of their own, so a scanner that could not finish is
# never reported as a vulnerable image.
found_vulnerabilities=10
status=0
docker run --rm \
  -v "$workdir/image.tar:/scan/image.tar:ro" \
  -v yonas-trivy-cache:/root/.cache/ \
  "$TRIVY_IMAGE" image \
  --input /scan/image.tar \
  --scanners vuln \
  --severity "$TRIVY_SEVERITY" \
  --ignore-unfixed \
  --skip-files "**/*.jar" \
  --timeout 15m \
  --no-progress \
  --exit-code "$found_vulnerabilities" || status=$?

if [[ "$status" -eq 0 ]]; then
  echo "clean — no fixable $TRIVY_SEVERITY vulnerabilities in the image"
elif [[ "$status" -eq "$found_vulnerabilities" ]]; then
  echo "^^^ +++"
  echo "The image has vulnerabilities with a fix available (listed above)."
  echo "System packages: the build installs Debian's updates once a day, so a"
  echo "rebuild tomorrow picks up a fix published today. A finding that survives"
  echo "that is in a package Debian has not patched for this release."
  echo "Gems: bundle update <gem> and push."
  exit 1
else
  echo "^^^ +++"
  echo "The scanner itself failed (exit $status) before it could report on the"
  echo "image. This says nothing about the image either way: see the error above."
  echo "Usual causes: no network for the vulnerability database, or a timeout."
  exit 1
fi
