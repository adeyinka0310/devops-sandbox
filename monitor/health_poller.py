#!/usr/bin/env python3
import json, os, time, signal, urllib.request, urllib.error
from pathlib import Path
from datetime import datetime, timezone

BASE_DIR = Path(__file__).parent.parent
ENVS_DIR = BASE_DIR / "envs"
LOGS_DIR = BASE_DIR / "logs"
POLL_INTERVAL = 30
failure_counts = {}
DEGRADED_THRESHOLD = 3
running = True

def ts(): return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
def log(msg): print(f"[{ts()}] {msg}", flush=True)

def list_active_envs():
    if not ENVS_DIR.exists(): return []
    envs = []
    for f in ENVS_DIR.glob("*.json"):
        try:
            d = json.loads(f.read_text())
            if d.get("status") != "destroyed": envs.append(d)
        except: continue
    return envs

def poll_health(env):
    env_id = env["id"]
    container = env.get("container", "")
    url = f"http://{container}:3000/health"
    start = time.monotonic()
    result = {"timestamp": ts(), "env_id": env_id, "url": url, "status_code": None, "latency_ms": None, "ok": False, "error": None}
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "sandbox-health-poller/1.0"})
        with urllib.request.urlopen(req, timeout=5) as resp:
            latency = (time.monotonic() - start) * 1000
            result.update({"status_code": resp.status, "latency_ms": round(latency, 2), "ok": 200 <= resp.status < 300})
    except urllib.error.HTTPError as e:
        result.update({"status_code": e.code, "latency_ms": round((time.monotonic()-start)*1000, 2), "error": str(e)})
    except Exception as e:
        result.update({"latency_ms": round((time.monotonic()-start)*1000, 2), "error": str(e)})
    return result

def write_health_log(env_id, result):
    d = LOGS_DIR / env_id
    d.mkdir(parents=True, exist_ok=True)
    with open(d / "health.log", "a") as f: f.write(json.dumps(result) + "\n")

def update_env_status(env_id, new_status):
    sf = ENVS_DIR / f"{env_id}.json"
    if not sf.exists(): return
    try:
        d = json.loads(sf.read_text())
        d["status"] = new_status
        tmp = sf.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(d, indent=2))
        tmp.rename(sf)
    except Exception as e: log(f"Status update failed for {env_id}: {e}")

def handle_signal(sig, frame):
    global running
    running = False

signal.signal(signal.SIGTERM, handle_signal)
signal.signal(signal.SIGINT, handle_signal)

def main():
    log("Health poller started")
    (LOGS_DIR / "health_poller.pid").write_text(str(os.getpid()))
    while running:
        envs = list_active_envs()
        if not envs: log("No active environments")
        else: log(f"Polling {len(envs)} environment(s)")
        for env in envs:
            env_id = env["id"]
            result = poll_health(env)
            write_health_log(env_id, result)
            if result["ok"]:
                failure_counts[env_id] = 0
                log(f"  OK {env_id} HTTP {result['status_code']} in {result['latency_ms']}ms")
                if env.get("status") == "degraded": update_env_status(env_id, "running")
            else:
                failure_counts[env_id] = failure_counts.get(env_id, 0) + 1
                count = failure_counts[env_id]
                log(f"  FAIL {env_id} #{count}: {result.get('error')}")
                if count >= DEGRADED_THRESHOLD and env.get("status") != "degraded":
                    log(f"  WARNING: {env_id} DEGRADED after {count} failures")
                    update_env_status(env_id, "degraded")
        for _ in range(POLL_INTERVAL):
            if not running: break
            time.sleep(1)
    log("Health poller stopped")

if __name__ == "__main__":
    main()
