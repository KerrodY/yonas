# Sourced by the other scripts. Resolves the Rails master key that decrypts
# config/credentials/production.yml.enc (the Discord bot token).
#
# The Pi runs one Buildkite agent for several pipelines and the agent
# environment hook is shared by all of them. chud-watch already exports
# RAILS_MASTER_KEY there, set to *its* key — so yonas uses its own name and
# refuses to fall back to the shared one when its own name is present but empty,
# which is exactly the state setup-pi.sh leaves behind before you fill it in.
# Falling back there would deploy yonas with chud-watch's key: the web server
# would come up healthy and the bot would never log in.
resolve_master_key() {
  if [[ -n "${YONAS_RAILS_MASTER_KEY:-}" ]]; then
    RAILS_MASTER_KEY="$YONAS_RAILS_MASTER_KEY"
    key_source="YONAS_RAILS_MASTER_KEY"
  elif [[ -n "${YONAS_RAILS_MASTER_KEY+set}" ]]; then
    echo "^^^ +++" >&2
    echo "YONAS_RAILS_MASTER_KEY is set but empty in the agent environment." >&2
    echo "Refusing to fall back to the shared RAILS_MASTER_KEY: that one belongs" >&2
    echo "to another app, and yonas would fail to decrypt its credentials." >&2
    echo "Fill it in: sudo -e /etc/buildkite-agent/hooks/environment" >&2
    return 1
  elif [[ -r /etc/yonas/master.key ]]; then
    # Where the key lived before this pipeline used the environment hook. Still
    # honoured, and ahead of the shared name because it can only be yonas's.
    RAILS_MASTER_KEY="$(tr -d '[:space:]' < /etc/yonas/master.key)"
    key_source="/etc/yonas/master.key"
  elif [[ -n "${RAILS_MASTER_KEY:-}" ]]; then
    key_source="RAILS_MASTER_KEY (shared — set YONAS_RAILS_MASTER_KEY instead)"
  elif [[ -r config/credentials/production.key ]]; then
    # Only reachable when run by hand from a checkout that has the key;
    # Buildkite's checkout never does.
    RAILS_MASTER_KEY="$(tr -d '[:space:]' < config/credentials/production.key)"
    key_source="config/credentials/production.key"
  else
    echo "^^^ +++" >&2
    echo "No Rails master key. Set YONAS_RAILS_MASTER_KEY in" >&2
    echo "/etc/buildkite-agent/hooks/environment — not in the repo, and not in a" >&2
    echo "file inside the checkout, which Buildkite cleans before every build." >&2
    return 1
  fi
  export RAILS_MASTER_KEY
}
