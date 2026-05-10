#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

ENV_ID="${1:-}"
if [[ -z "$ENV_ID" ]]; then echo "Usage: $0 <env-id>" >&2; exit 1; fi

STATE_FILE="$ROOT_DIR/envs/$ENV_ID.json"
if [[ ! -f "$STATE_FILE" ]]; then echo "State file not found: $STATE_FILE" >&2; exit 1; fi

CONTAINER=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d['container'])")
NETWORK=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d['network'])")
ENV_NAME=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d['name'])")
LOG_PID=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d.get('log_pid',''))" 2>/dev/null || echo "")

echo "Destroying environment: $ENV_NAME ($ENV_ID)"

PID_FILE="$ROOT_DIR/logs/$ENV_ID/logger.pid"
if [[ -f "$PID_FILE" ]]; then
  PID=$(cat "$PID_FILE")
  kill "$PID" 2>/dev/null || true
  rm -f "$PID_FILE"
elif [[ -n "$LOG_PID" ]]; then
  kill "$LOG_PID" 2>/dev/null || true
fi

CONTAINERS=$(docker ps -aq --filter "label=sandbox.env=$ENV_ID" 2>/dev/null || true)
if [[ -n "$CONTAINERS" ]]; then
  docker stop $CONTAINERS 2>/dev/null || true
  docker rm -f $CONTAINERS 2>/dev/null || true
fi

if docker inspect sandbox-nginx &>/dev/null && docker network inspect "$NETWORK" &>/dev/null; then
  docker network disconnect "$NETWORK" sandbox-nginx 2>/dev/null || true
fi

if docker network inspect "$NETWORK" &>/dev/null; then
  docker network rm "$NETWORK" 2>/dev/null || true
fi

NGINX_CONF="$ROOT_DIR/nginx/conf.d/$ENV_ID.conf"
if [[ -f "$NGINX_CONF" ]]; then
  rm -f "$NGINX_CONF"
  if docker inspect sandbox-nginx &>/dev/null; then
    docker exec sandbox-nginx nginx -s reload 2>/dev/null || true
  fi
fi

ARCHIVE_DIR="$ROOT_DIR/logs/archived/$ENV_ID"
if [[ -d "$ROOT_DIR/logs/$ENV_ID" ]]; then
  mkdir -p "$ARCHIVE_DIR"
  cp -r "$ROOT_DIR/logs/$ENV_ID/." "$ARCHIVE_DIR/" 2>/dev/null || true
  rm -rf "$ROOT_DIR/logs/$ENV_ID"
fi

rm -f "$STATE_FILE"
echo "Environment $ENV_ID destroyed."
