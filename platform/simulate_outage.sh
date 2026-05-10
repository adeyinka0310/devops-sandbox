#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

PROTECTED=("sandbox-nginx" "sandbox-api" "sandbox-cleanup" "sandbox-monitor")
is_protected() { for p in "${PROTECTED[@]}"; do [[ "$1" == "$p" ]] && return 0; done; return 1; }

ENV_ID=""; MODE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --env)  ENV_ID="$2"; shift 2 ;;
    --mode) MODE="$2";   shift 2 ;;
    *) echo "Unknown flag: $1" >&2; exit 1 ;;
  esac
done

[[ -z "$ENV_ID" || -z "$MODE" ]] && { echo "Usage: $0 --env <id> --mode <crash|pause|network|recover|stress>" >&2; exit 1; }

STATE_FILE="$ROOT_DIR/envs/$ENV_ID.json"
[[ ! -f "$STATE_FILE" ]] && { echo "Not found: $ENV_ID" >&2; exit 1; }

CONTAINER=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d['container'])")
NETWORK=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d['network'])")
ENV_NAME=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d['name'])")

is_protected "$CONTAINER" && { echo "REFUSED: protected container" >&2; exit 1; }

update_status() {
  python3 - "$STATE_FILE" "$1" << 'PY'
import json, sys, os
path, status = sys.argv[1], sys.argv[2]
with open(path) as f: d = json.load(f)
d['status'] = status
with open(path + '.tmp', 'w') as f: json.dump(d, f, indent=2)
os.rename(path + '.tmp', path)
PY
}

echo "Simulating [$MODE] on $ENV_NAME ($ENV_ID)"
case "$MODE" in
  crash)   docker kill "$CONTAINER"; update_status "crashed"; echo "Container killed." ;;
  pause)   docker pause "$CONTAINER"; update_status "paused"; echo "Container paused. Use recover to resume." ;;
  network)
    docker network disconnect "$NETWORK" "$CONTAINER"
    python3 - "$STATE_FILE" "$NETWORK" << 'PY'
import json, sys, os
path, net = sys.argv[1], sys.argv[2]
with open(path) as f: d = json.load(f)
d['isolated_network'] = net
with open(path + '.tmp', 'w') as f: json.dump(d, f, indent=2)
os.rename(path + '.tmp', path)
PY
    update_status "network-isolated"; echo "Network isolated. Use recover to reconnect." ;;
  recover)
    STATUS=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d.get('status',''))")
    case "$STATUS" in
      crashed) docker start "$CONTAINER" 2>/dev/null || docker run -d --name "$CONTAINER" --network "$NETWORK" --label "sandbox.env=$ENV_ID" --label "sandbox.name=$ENV_NAME" -e ENV_ID="$ENV_ID" -e ENV_NAME="$ENV_NAME" sandbox-demo-app > /dev/null ;;
      paused)  docker unpause "$CONTAINER" ;;
      network-isolated) NET=$(python3 -c "import json; d=json.load(open('$STATE_FILE')); print(d.get('isolated_network','$NETWORK'))"); docker network connect "$NET" "$CONTAINER" ;;
      *) echo "No active outage (status: $STATUS)" ;;
    esac
    update_status "running"; echo "Recovered!" ;;
  stress)
    docker exec "$CONTAINER" which stress-ng &>/dev/null || { echo "stress-ng not in image"; exit 1; }
    docker exec -d "$CONTAINER" stress-ng --cpu 2 --timeout 30s; echo "CPU stress for 30s." ;;
  *) echo "Unknown mode: $MODE" >&2; exit 1 ;;
esac
