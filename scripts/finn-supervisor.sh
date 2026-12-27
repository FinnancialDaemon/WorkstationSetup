#!/usr/bin/env bash
# finn-supervisor.sh — Mode L daemon supervisor (no systemd).
# Purpose: start|stop|status the loopback daemons with nohup + pidfiles
# under $FINN_HOME/run (D-2026-12-26-32). FINN_HOME defaults to ~/.finn.
# Pidfiles: $FINN_HOME/run/<name>.pid; logs: $FINN_HOME/logs/<name>.log.
# Date: 2026-12-26
set -euo pipefail

FINN_HOME="${FINN_HOME:-$HOME/.finn}"
RUN_DIR="$FINN_HOME/run"
LOG_DIR="$FINN_HOME/logs"
LOCAL_BIN="$HOME/.local/bin"
REPO_ROOT="${FINN_REPO_ROOT:-$HOME/FinnancialDaemon}"
# Start order (stop runs reversed).
ORDER=(localhub eventhub newsfeeder datafeeder)

usage() {
  echo "usage: finn-supervisor.sh {start|stop|status}" >&2
  exit 2
}

log() { printf 'supervisor: %s\n' "$*"; }
err() { printf 'supervisor: ERROR: %s\n' "$*" >&2; }

pick_bin() { # pick_bin NAME -> absolute CLI path (local bin, then venv)
  local name="$1" cand
  cand="$LOCAL_BIN/$name"
  [ -x "$cand" ] && { printf '%s\n' "$cand"; return 0; }
  case "$name" in
    eventhub)   cand="$REPO_ROOT/EventHub/.venv/bin/eventhub" ;;
    datafeeder) cand="$REPO_ROOT/DataFeeder/.venv/bin/datafeeder" ;;
    newsfeeder) cand="$REPO_ROOT/NewsFeeder/.venv/bin/newsfeeder" ;;
  esac
  [ -x "$cand" ] && { printf '%s\n' "$cand"; return 0; }
  return 1
}

args_for() { # args_for NAME -> daemon args before the `run` subcommand
  case "$1" in
    localhub)   echo "--instance local --port 8702" ;;
    eventhub)   echo "--port 8704" ;;
    newsfeeder) echo "--port 8701" ;;
    datafeeder) echo "--port 8703" ;;
  esac
}

bin_for() { # bin_for NAME -> CLI for NAME (eventhub serves two instances)
  case "$1" in
    localhub|eventhub) pick_bin eventhub ;;
    *)                 pick_bin "$1" ;;
  esac
}

pid_of() { cat "$RUN_DIR/$1.pid" 2>/dev/null || true; }

is_running() {
  local pid; pid="$(pid_of "$1")"
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

start_one() {
  local name="$1" bin pid logfile
  local -a args
  bin="$(bin_for "$name")" || { err "no CLI for $name"; return 1; }
  read -ra args <<< "$(args_for "$name")"
  if is_running "$name"; then
    log "$name already running (pid $(pid_of "$name"))"
    return 0
  fi
  rm -f "$RUN_DIR/$name.pid"
  logfile="$LOG_DIR/$name.log"
  nohup "$bin" "${args[@]}" run >>"$logfile" 2>&1 &
  pid=$!
  echo "$pid" > "$RUN_DIR/$name.pid"
  sleep 1
  if kill -0 "$pid" 2>/dev/null; then
    log "$name started (pid $pid, log $logfile)"
  else
    rm -f "$RUN_DIR/$name.pid"
    err "$name exited immediately; see $logfile"
    return 1
  fi
}

stop_one() {
  local name="$1" pid i
  if ! is_running "$name"; then
    rm -f "$RUN_DIR/$name.pid"
    log "$name not running"
    return 0
  fi
  pid="$(pid_of "$name")"
  kill "$pid" 2>/dev/null || true
  for i in $(seq 1 10); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  if kill -0 "$pid" 2>/dev/null; then
    err "$name (pid $pid) did not stop after SIGTERM; left running"
    return 1
  fi
  rm -f "$RUN_DIR/$name.pid"
  log "$name stopped (pid $pid)"
}

do_start() {
  local name
  mkdir -p "$RUN_DIR" "$LOG_DIR"
  for name in "${ORDER[@]}"; do start_one "$name" || return 1; done
  log "all daemons started"
}

do_stop() {
  local name i
  for ((i=${#ORDER[@]}-1; i>=0; i--)); do
    stop_one "${ORDER[$i]}" || return 1
  done
  log "all daemons stopped"
}

do_status() {
  local name rc=0
  if [ ! -d "$RUN_DIR" ]; then
    log "no run dir: $RUN_DIR (nothing started)"
    return 3
  fi
  for name in "${ORDER[@]}"; do
    if is_running "$name"; then
      log "$name: running (pid $(pid_of "$name"))"
    else
      log "$name: stopped"
      rc=3
    fi
  done
  return "$rc"
}

case "${1:-}" in
  start)  do_start ;;
  stop)   do_stop ;;
  status) do_status ;;
  *)      usage ;;
esac
