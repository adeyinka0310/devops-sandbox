#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/.env" 2>/dev/null || true

ENV_NAME="${1:-}"
TTL="${2:-1800}"
if [[ -z "$ENV_NAME" ]]; then echo "Usage: $0 <name> [ttl_seconds]" >&2; exit 1; fi

ENV_ID="env-$(echo "$ENV_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/-*$//')-$(openssl rand -hex 3)"
NETWORK_NAME="sandbox-net-$ENV_ID"
CONTAINER_NAME="sandbox-app-$ENV_ID"
HOST_PORT=$(shuf -i 8100-9900 -n 1)
NOW=$(date -u +%s)
CREATED_AT=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

mkdir -p "$ROOT_DIR/logs/$ENV_ID" "$ROOT_DIR/envs"
echo "Creating environment: $ENV_NAME  (ID: $ENV_ID)"

docker network create "$NETWORK_NAME" --label "sandbox.env=$ENV_ID" --label "sandbox.name=$ENV_NAME" > /dev/null

if docker inspect sandbox-nginx &>/dev/null; then
  docker network connect "$NETWORK_NAME" sandbox-nginx 2>/dev/null || true
fi

echo "   Starting app container: $CONTAINER_NAME"
docker run -d \
  --name "$CONTAINER_NAME" \
  --network "$NETWORK_NAME" \
  --label "sandbox.env=$ENV_ID" \
  --label "sandbox.name=$ENV_NAME" \
  --label "sandbox.ttl=$TTL" \
  -e ENV_ID="$ENV_ID" \
  -e ENV_NAME="$ENV_NAME" \
  sandbox-demo-app > /dev/null

NGINX_CONF="$ROOT_DIR/nginx/conf.d/$ENV_ID.conf"
cat > "$NGINX_CONF" << CONF
upstream $ENV_ID {
    server $CONTAINER_NAME:3000;
}
server {
    listen 80;
    server_name $ENV_ID.sandbox.local;
    location / {
        proxy_pass http://$ENV_ID;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_connect_timeout 5s;
        proxy_read_timeout 30s;
    }
    location /health {
        proxy_pass http://$ENV_ID/health;
        proxy_set_header Host \$host;
        access_log off;
    }
}
CONF

if docker inspect sandbox-nginx &>/dev/null; then
  docker exec sandbox-nginx nginx -s reload 2>/dev/null || true
fi

mkdir -p "$ROOT_DIR/logs/$ENV_ID"
docker logs -f "$CONTAINER_NAME" >> "$ROOT_DIR/logs/$ENV_ID/app.log" 2>&1 &
LOG_PID=$!
echo "$LOG_PID" > "$ROOT_DIR/logs/$ENV_ID/logger.pid"

EXPIRES_AT=$(python3 -c "import datetime; print((datetime.datetime.utcnow() + datetime.timedelta(seconds=$TTL)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
STATE_TMP=$(mktemp)
cat > "$STATE_TMP" << JSON
{
  "id": "$ENV_ID",
  "name": "$ENV_NAME",
  "created_at": "$CREATED_AT",
  "created_epoch": $NOW,
  "ttl": $TTL,
  "expires_at": "$EXPIRES_AT",
  "status": "running",
  "container": "$CONTAINER_NAME",
  "network": "$NETWORK_NAME",
  "host_port": $HOST_PORT,
  "log_pid": $LOG_PID,
  "url": "http://$ENV_ID.sandbox.local"
}
JSON
mv "$STATE_TMP" "$ROOT_DIR/envs/$ENV_ID.json"

TTL_MIN=$((TTL / 60))
echo ""
echo "Environment ready!"
echo "    ID   : $ENV_ID"
echo "    URL  : http://$ENV_ID.sandbox.local"
echo "    TTL  : ${TTL_MIN}m (auto-destroys at $EXPIRES_AT)"
echo "    Logs : $ROOT_DIR/logs/$ENV_ID/app.log"
echo ""
