#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEMO_DIR="$ROOT_DIR/demo"
RUN_DIR="$DEMO_DIR/.run"
PID_DIR="$RUN_DIR/pids"

stop_pid_file() {
  local pid_file="$1"
  local name
  name="$(basename "$pid_file" .pid)"

  if [[ ! -f "$pid_file" ]]; then
    return
  fi

  local pid
  pid="$(cat "$pid_file")"
  if kill -0 "$pid" >/dev/null 2>&1; then
    echo "Stopping $name (pid=$pid)..."
    kill "$pid" >/dev/null 2>&1 || true
    sleep 1
    if kill -0 "$pid" >/dev/null 2>&1; then
      echo "Force stopping $name (pid=$pid)..."
      kill -9 "$pid" >/dev/null 2>&1 || true
    fi
  else
    echo "$name already stopped"
  fi

  rm -f "$pid_file"
}

if [[ -d "$PID_DIR" ]]; then
  for pid_file in "$PID_DIR"/*.pid; do
    [[ -e "$pid_file" ]] || continue
    stop_pid_file "$pid_file"
  done
fi

echo "Stopping demo databases..."
(
  cd "$DEMO_DIR"
  docker compose down
)

echo "All demo services stopped."
