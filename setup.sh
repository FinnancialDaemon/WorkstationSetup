#!/usr/bin/env bash
# setup.sh — WorkstationSetup single-host Mode L installer.
# Purpose: preflight the workstation (id, python3, ports 8701-8708 free),
# expose the component venv CLIs via ~/.local/bin symlinks (D-31), write
# $FINN_HOME/config.json (default ~/.finn) with mode=L and loopback
# endpoints 127.0.0.1:8701-8708 (D-29), reference the local PostgreSQL
# install (D-27) and render the Operator workspace. `--check` is a dry
# run that writes nothing. Date: 2026-12-26
set -euo pipefail

REPO_ROOT="${FINN_REPO_ROOT:-$HOME/FinnancialDaemon}"
FINN_HOME="${FINN_HOME:-$HOME/.finn}"
LOCAL_BIN="$HOME/.local/bin"
OPERATOR_DEST="${FINN_OPERATOR_DEST:-$FINN_HOME/operator}"
RENDER="$REPO_ROOT/Analysts/deploy/render_operator.sh"
RENDER_OPENCODE="$REPO_ROOT/Analysts/deploy/render_operator_opencode.sh"
PG_REF="InfraSetup @ origin/postgres-timescaledb-setup"
PORTS=(8701 8702 8703 8704 8705 8706 8707 8708 8714)
CHECK=0

case "${1:-}" in
  "") ;;
  --check) CHECK=1 ;;
  *) echo "usage: setup.sh [--check]" >&2; exit 2 ;;
esac
[ $# -le 1 ] || { echo "usage: setup.sh [--check]" >&2; exit 2; }

log() { printf 'setup: %s\n' "$*"; }
die() { printf 'setup: ERROR: %s\n' "$*" >&2; exit 1; }

# Component venv CLIs exposed on PATH (D-31).
declare -A CLI_SRC=(
  [eventhub]="$REPO_ROOT/EventHub/.venv/bin/eventhub"
  [datafeeder]="$REPO_ROOT/DataFeeder/.venv/bin/datafeeder"
  [newsfeeder]="$REPO_ROOT/NewsFeeder/.venv/bin/newsfeeder"
  [finn]="$REPO_ROOT/Analysts/.venv/bin/finn"
  [analysts]="$REPO_ROOT/Analysts/.venv/bin/analysts"
)

preflight_id() {
  local out; out="$(id)"
  log "preflight id: $out"
  [ "$(id -u)" -ne 0 ] || die "refusing to run as root (use your user)"
}

preflight_python3() {
  command -v python3 >/dev/null 2>&1 || die "python3 not found on PATH"
  log "preflight python3: $(python3 --version 2>&1)"
}

preflight_ports() {
  local busy
  busy="$(python3 - "${PORTS[@]}" <<'PY'
import socket, sys
busy = [p for p in sys.argv[1:]
        if socket.socket().connect_ex(("127.0.0.1", int(p))) == 0]
print(",".join(busy))
PY
)"
  [ -z "$busy" ] || die "ports busy on 127.0.0.1: $busy (stop the daemons)"
  log "preflight ports: ${PORTS[*]} all free on 127.0.0.1"
}

preflight_clis() {
  local cli
  for cli in "${!CLI_SRC[@]}"; do
    [ -x "${CLI_SRC[$cli]}" ] || die "missing CLI: ${CLI_SRC[$cli]}"
    log "preflight CLI: $cli <- ${CLI_SRC[$cli]}"
  done
}

link_clis() {
  local cli dest
  for cli in "${!CLI_SRC[@]}"; do
    dest="$LOCAL_BIN/$cli"
    if [ "$CHECK" -eq 1 ]; then
      log "would symlink: $dest -> ${CLI_SRC[$cli]}"
    else
      mkdir -p "$LOCAL_BIN"
      ln -sfn "${CLI_SRC[$cli]}" "$dest"
      log "symlinked: $dest -> ${CLI_SRC[$cli]}"
    fi
  done
}

write_config() {
  local cfg="$FINN_HOME/config.json" tmp
  if [ "$CHECK" -eq 1 ]; then
    log "would write: $cfg (mode L, loopback 8701-8708)"
    return 0
  fi
  mkdir -p "$FINN_HOME/secrets" "$FINN_HOME/run" "$FINN_HOME/logs"
  chmod 700 "$FINN_HOME/secrets"
  tmp="$(mktemp "$FINN_HOME/.config.json.XXXXXX")"
  cat >"$tmp" <<'JSON'
{
  "mode": "L",
  "bases": {
    "newsfeeder": "http://127.0.0.1:8701",
    "localhub": "http://127.0.0.1:8714",
    "datafeeder": "http://127.0.0.1:8703",
    "eventhub": "http://127.0.0.1:8704",
    "screener": "http://127.0.0.1:8705",
    "desk": "http://127.0.0.1:8706",
    "registrar": "http://127.0.0.1:8707",
    "predictor": "http://127.0.0.1:8708"
  }
}
JSON
  if [ -f "$cfg" ] && ! cmp -s "$tmp" "$cfg"; then
    rm -f "$tmp"
    die "$cfg exists and differs; not overwriting (move it aside)"
  fi
  mv "$tmp" "$cfg"
  log "wrote: $cfg (mode L, loopback 127.0.0.1:8701-8708)"
}

reference_postgres() {
  if command -v pg_isready >/dev/null 2>&1 \
     || ls /usr/lib/postgresql/*/bin/psql >/dev/null 2>&1; then
    log "postgres: client/server present"
  else
    log "postgres: not detected (soft check only)"
  fi
  log "local PostgreSQL+TimescaleDB (D-27): $PG_REF"
  log "  scripts: postgres/install_ubuntu.sh, configure.sh, create_db.sh"
}

render_operator() {
  [ -x "$RENDER" ] || die "render_operator.sh not found: $RENDER"
  local finn_bin="$LOCAL_BIN/finn"
  if [ "$CHECK" -eq 1 ]; then
    log "would render Operator workspace: $OPERATOR_DEST"
    "$RENDER" "$OPERATOR_DEST" "$finn_bin" "$FINN_HOME" --check
  else
    "$RENDER" "$OPERATOR_DEST" "$finn_bin" "$FINN_HOME"
    log "rendered Operator workspace: $OPERATOR_DEST"
  fi
}

render_operator_opencode() {
  [ -x "$RENDER_OPENCODE" ] || die "render_operator_opencode.sh not found: $RENDER_OPENCODE"
  local finn_bin="$LOCAL_BIN/finn"
  if [ "$CHECK" -eq 1 ]; then
    log "would render OpenCode Operator workspace: $OPERATOR_DEST"
    "$RENDER_OPENCODE" "$OPERATOR_DEST" "$finn_bin" "$FINN_HOME" --check
  else
    "$RENDER_OPENCODE" "$OPERATOR_DEST" "$finn_bin" "$FINN_HOME"
    log "rendered OpenCode Operator workspace: $OPERATOR_DEST"
  fi
}

install_operator_launcher() {
  local launcher="$LOCAL_BIN/operator"
  if [ "$CHECK" -eq 1 ]; then
    log "would install operator launcher: $launcher"
    return 0
  fi
  mkdir -p "$LOCAL_BIN"
  cat > "$launcher" <<EOF
#!/usr/bin/env bash
# operator — launch the OpenCode Operator workspace with the finn env.
export PATH="\$HOME/.local/bin:\$PATH"
export FINN_HOME="$FINN_HOME"
export FINN_AGENT_ROLE=operator
export FINN_AGENT_HOST=opencode
export ANALYSTS_WAKE_PROFILE=operator
export FINN_SESSION="opencode-\$(date +%Y%m%dT%H%M%S)-\$\$"
export DATAFEEDER_HOME="\${DATAFEEDER_HOME:-$HOME/.datafeeder}"
cd "$OPERATOR_DEST"
exec opencode "\$@"
EOF
  chmod 755 "$launcher"
  log "installed operator launcher: $launcher"
}

preflight_id
preflight_python3
preflight_ports
preflight_clis
link_clis
write_config
reference_postgres
render_operator
render_operator_opencode
install_operator_launcher

if [ "$CHECK" -eq 1 ]; then
  log "check OK: all preflight passed; nothing was written"
else
  log "done: FINN_HOME=$FINN_HOME, CLIs in $LOCAL_BIN"
  log "next: scripts/finn-supervisor.sh start"
fi
