#!/usr/bin/env bash
# One-time setup on the Raspberry Pi. Run as a user with sudo:
#
#   .buildkite/setup-pi.sh [buildkite-agent-token]
#
# Idempotent, and safe on a Pi that already runs other pipelines (chud-watch,
# finance): it never overwrites an existing agent config or environment hook, it
# only adds what yonas needs.
set -euo pipefail

TOKEN="${1:-}"

say() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

say "checking the host"
echo "arch: $(uname -m)"

say "installing docker"
if ! command -v docker >/dev/null; then
  curl -fsSL https://get.docker.com | sudo sh
else
  echo "already installed: $(docker --version)"
fi
sudo docker compose version >/dev/null 2>&1 || {
  echo "The Compose plugin is missing. Install docker-compose-plugin and re-run."
  exit 1
}

say "installing buildkite agent"
if ! command -v buildkite-agent >/dev/null; then
  [[ -n "$TOKEN" ]] || { echo "Pass your Buildkite agent token as the first argument."; exit 1; }
  curl -fsSL https://raw.githubusercontent.com/buildkite/agent/main/install.sh | bash
  sudo mkdir -p /etc/buildkite-agent
  sudo cp -n "$HOME/.buildkite-agent/buildkite-agent.cfg" /etc/buildkite-agent/ 2>/dev/null || true
else
  echo "already installed: $(buildkite-agent --version)"
fi

say "configuring the agent"
cfg=/etc/buildkite-agent/buildkite-agent.cfg
sudo mkdir -p /etc/buildkite-agent

if [[ ! -s "$cfg" ]]; then
  for candidate in "$HOME/.buildkite-agent/buildkite-agent.cfg" /usr/share/buildkite-agent/buildkite-agent.cfg; do
    [[ -s "$candidate" ]] && sudo cp "$candidate" "$cfg" && break
  done
fi
sudo touch "$cfg"

# set_key rewrites in place when the key exists and appends when it does not.
# `sed s|^key=.*|` matches nothing on a file without that key and still exits 0,
# so testing sed's status is not enough — an empty config silently kept no token
# and the agent then exits 1 on every start.
set_key() {
  local key="$1" value="$2"
  if sudo grep -qE "^${key}=" "$cfg"; then
    sudo sed -i "s|^${key}=.*|${key}=\"${value}\"|" "$cfg"
  else
    echo "${key}=\"${value}\"" | sudo tee -a "$cfg" >/dev/null
  fi
}

if [[ -n "$TOKEN" ]]; then
  set_key token "$TOKEN"
elif ! sudo grep -qE '^token="[^"]+"' "$cfg"; then
  echo "No agent token: pass it as the first argument to this script."
  echo "Buildkite no longer reveals existing tokens, so create a new one under"
  echo "your cluster's Agent Tokens tab and copy it at creation."
  exit 1
fi

# queue=default-queue is what .buildkite/pipeline.yml targets; without it no step
# will run. This is the same queue chud-watch and finance use — one agent serves
# all three.
set_key tags "queue=default-queue"

sudo chown -R buildkite-agent:buildkite-agent /etc/buildkite-agent
sudo chmod 0600 "$cfg"

echo "config: $cfg"
sudo grep -E '^(tags|name)=' "$cfg" || true
sudo grep -qE '^token="[^"]+"' "$cfg" \
  && echo "token: set" \
  || { echo "token: MISSING — the agent will exit 1 on start"; exit 1; }

# The scripts call docker directly, not through sudo. Without this every build
# fails on permissions.
sudo usermod -aG docker buildkite-agent
echo "buildkite-agent added to the docker group"

say "secrets"
hook=/etc/buildkite-agent/hooks/environment
sudo mkdir -p "$(dirname "$hook")"
if [[ ! -f "$hook" ]]; then
  # No `set -euo pipefail` here: Buildkite sources this hook into the job
  # bootstrap rather than executing it, so those options would leak into every
  # step of every pipeline on this agent.
  sudo tee "$hook" >/dev/null <<'HOOK'
#!/bin/bash

# Secrets live here rather than in the repo or the checkout: Buildkite cleans
# the checkout before every build, so anything untracked there is deleted.
HOOK
  sudo chmod 0600 "$hook"
  sudo chown buildkite-agent:buildkite-agent "$hook"
  echo "created $hook"
fi

# Appended, never overwritten: other apps' blocks may already be in this file,
# and chud-watch's RAILS_MASTER_KEY is a different key. Yonas reads
# YONAS_RAILS_MASTER_KEY so they never collide.
if sudo grep -q 'YONAS_RAILS_MASTER_KEY' "$hook"; then
  echo "$hook already has a YONAS_RAILS_MASTER_KEY line, leaving it alone"
else
  sudo tee -a "$hook" >/dev/null <<'HOOK'

# yonas — contents of its config/credentials/production.key. Deliberately not
# plain RAILS_MASTER_KEY: this hook is shared with chud-watch, which sets that
# name to its own key. Left deliberately empty rather than commented out: the
# build refuses to run on an empty value, whereas an absent one would quietly
# fall back to another app's key and leave the bot unable to log in.
export YONAS_RAILS_MASTER_KEY=""
HOOK
  echo "appended an empty YONAS_RAILS_MASTER_KEY to $hook — fill it in"
fi

say "starting the agent"
sudo systemctl enable buildkite-agent
sudo systemctl restart buildkite-agent
sleep 2
sudo systemctl --no-pager --lines=5 status buildkite-agent || true

say "done"
cat <<EOF
Remaining:

  1. Fill in $hook:
       YONAS_RAILS_MASTER_KEY  — contents of config/credentials/production.key
     then: sudo systemctl restart buildkite-agent
  2. In the Buildkite web UI, create a pipeline for this repository whose only
     step is:  buildkite-agent pipeline upload
     (that picks up .buildkite/pipeline.yml from the checkout)

The first build fails fast in "host check" if anything above is incomplete,
which is the intent — better than a bot that boots on an empty database.
If this is a brand-new Pi with no data to preserve, run the first build with
ALLOW_EMPTY_DB=1 set in the environment.
EOF
