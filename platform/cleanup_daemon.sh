#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LOG_FILE="$ROOT_DIR/logs/cleanup.log"
ENVS_DIR="$ROOT_DIR/envs"
INTERVAL=60

mkdir -p "$ROOT_DIR/logs"
ts() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
log() { echo "[$(ts)] $*" | tee -a "$LOG_FILE"; }

log "Cleanup daemon started (PID $$)"
echo $$ > "$ROOT_DIR/logs/cleanup_daemon.pid"
trap 'log "Stopping"; rm -f "$ROOT_DIR/logs/cleanup_daemon.pid"; exit 0' SIGTERM SIGINT

while true; do
  NOW=$(date -u +%s)
  shopt -s nullglob
  STATE_FILES=("$ENVS_DIR"/*.json)
  shopt -u nullglob

  if [[ ${#STATE_FILES[@]} -eq 0 ]]; then
    log "No active environments"
    sleep "$INTERVAL"
    continue
  fi

  for STATE_FILE in "${STATE_FILES[@]}"; do
    ENV_ID=$(basename "$STATE_FILE" .json)
    CREATED_EPOCH=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d.get('created_epoch',0))" 2>/dev/null || echo 0)
    TTL=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d.get('ttl',1800))" 2>/dev/null || echo 1800)
    STATUS=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d.get('status','unknown'))" 2>/dev/null || echo unknown)
    ENV_NAME=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d.get('name','unknown'))" 2>/dev/null || echo unknown)
    EXPIRES_AT=$((CREATED_EPOCH + TTL))
    REMAINING=$((EXPIRES_AT - NOW))
    [[ "$STATUS" == "destroyed" ]] && continue
    if [[ $NOW -gt $EXPIRES_AT ]]; then
      log "TTL expired for $ENV_ID ($ENV_NAME) - destroying"
      "$SCRIPT_DIR/destroy_env.sh" "$ENV_ID" >> "$LOG_FILE" 2>&1 && log "Destroyed $ENV_ID" || log "Failed to destroy $ENV_ID"
    else
      log "$ENV_ID ($ENV_NAME) expires in ${REMAINING}s"
    fi
  done
  sleep "$INTERVAL"
done
