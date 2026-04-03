#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEMO_DIR="$ROOT_DIR/demo"
RUN_DIR="$DEMO_DIR/.run"
PID_DIR="$RUN_DIR/pids"
LOG_DIR="$RUN_DIR/logs"

mkdir -p "$PID_DIR" "$LOG_DIR"

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required command: $1" >&2
    exit 1
  fi
}

need_cmd docker
need_cmd mvn

require_env() {
  local name="$1"
  if [[ -z "${!name:-}" ]]; then
    echo "Missing required env var: $name" >&2
    exit 1
  fi
}

# Integration hub requires live Kafka + Keycloak for meaningful API flow.
require_env KAFKA_BOOTSTRAP_SERVERS
require_env KEYCLOAK_URL
require_env KEYCLOAK_CLIENT_ID
require_env KEYCLOAK_CLIENT_SECRET
require_env ARENCLOUD_MAVEN_USERNAME
require_env ARENCLOUD_MAVEN_PASSWORD

export OCIPI_DB_URL="${OCIPI_DB_URL:-jdbc:postgresql://localhost:5432/ocipi}"
export OCIPI_DB_USER="${OCIPI_DB_USER:-ocipi}"
export OCIPI_DB_PASS="${OCIPI_DB_PASS:-ocipi}"
export STATUS_DB_URL="${STATUS_DB_URL:-jdbc:postgresql://localhost:5433/status}"
export STATUS_DB_USER="${STATUS_DB_USER:-status}"
export STATUS_DB_PASS="${STATUS_DB_PASS:-status}"

start_if_needed() {
  local name="$1"
  local app_dir="$2"
  local cmd="$3"
  local pid_file="$PID_DIR/$name.pid"
  local log_file="$LOG_DIR/$name.log"

  if [[ -f "$pid_file" ]]; then
    local existing_pid
    existing_pid="$(cat "$pid_file")"
    if kill -0 "$existing_pid" >/dev/null 2>&1; then
      echo "$name already running (pid=$existing_pid)"
      return
    fi
    rm -f "$pid_file"
  fi

  echo "Starting $name..."
  (
    cd "$app_dir"
    nohup bash -lc "$cmd" >"$log_file" 2>&1 &
    echo $! >"$pid_file"
  )
  echo "$name started (pid=$(cat "$pid_file"), log=$log_file)"
}

echo "Starting demo databases..."
(
  cd "$DEMO_DIR"
  docker compose up -d
)

# Start target systems first, then integration hub.
start_if_needed "d7i-soap-service" "$ROOT_DIR/demo-systems/d7i-soap-service" "mvn -q quarkus:dev"
start_if_needed "ehurt-service" "$ROOT_DIR/demo-systems/ehurt-service" "mvn -q quarkus:dev"
start_if_needed "ocipi-service" "$ROOT_DIR/demo-systems/ocipi-service" "mvn -q quarkus:dev"
start_if_needed "integration-hub-service" "$ROOT_DIR/apps/integration-hub-service" "mvn -q quarkus:dev"

echo
echo "All services launched."
echo "Use './demo/stop-all.sh' to stop them."
echo "Logs: $LOG_DIR"
