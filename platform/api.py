#!/usr/bin/env python3
import json, os, subprocess, time
from pathlib import Path
from typing import Optional
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from pydantic import BaseModel

BASE_DIR     = Path("/app")
PLATFORM_DIR = BASE_DIR / "platform"
ENVS_DIR     = BASE_DIR / "envs"
LOGS_DIR     = BASE_DIR / "logs"

app = FastAPI(title="DevOps Sandbox API", version="1.0.0")
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

class CreateEnvRequest(BaseModel):
    name: str
    ttl: Optional[int] = 1800

class OutageRequest(BaseModel):
    mode: str

def load_state(env_id):
    f = ENVS_DIR / f"{env_id}.json"
    if not f.exists(): raise HTTPException(404, f"Environment '{env_id}' not found")
    return json.loads(f.read_text())

def list_envs():
    if not ENVS_DIR.exists(): return []
    envs = []
    for f in ENVS_DIR.glob("*.json"):
        try:
            d = json.loads(f.read_text())
            now = int(time.time())
            d["ttl_remaining"] = max(0, d.get("created_epoch", now) + d.get("ttl", 1800) - now)
            envs.append(d)
        except: continue
    return sorted(envs, key=lambda e: e.get("created_epoch", 0), reverse=True)

def run_script(script, *args, timeout=120):
    r = subprocess.run(["bash", str(PLATFORM_DIR / script), *args], capture_output=True, text=True, timeout=timeout)
    return r.returncode, r.stdout, r.stderr

@app.get("/")
async def root(): return {"service": "DevOps Sandbox API", "version": "1.0.0"}

@app.get("/health")
async def api_health(): return {"status": "ok", "time": time.time()}

@app.post("/envs", status_code=201)
async def create_environment(req: CreateEnvRequest):
    if not req.name or len(req.name) > 32: raise HTTPException(400, "name must be 1-32 chars")
    if req.ttl and not (60 <= req.ttl <= 86400): raise HTTPException(400, "ttl must be 60-86400 seconds")
    try: rc, stdout, stderr = run_script("create_env.sh", req.name, str(req.ttl))
    except subprocess.TimeoutExpired: raise HTTPException(504, "Timed out")
    if rc != 0: raise HTTPException(500, stderr or "Failed to create environment")
    env_id = next((l.split(":")[1].strip() for l in stdout.splitlines() if "ID   :" in l), None)
    if env_id:
        try: return JSONResponse(201, {"success": True, "environment": load_state(env_id), "output": stdout})
        except: pass
    return JSONResponse(201, {"success": True, "output": stdout})

@app.get("/envs")
async def list_environments(): return {"count": len(list_envs()), "environments": list_envs()}

@app.get("/envs/{env_id}")
async def get_environment(env_id: str):
    s = load_state(env_id)
    now = int(time.time())
    s["ttl_remaining"] = max(0, s.get("created_epoch", now) + s.get("ttl", 1800) - now)
    return s

@app.delete("/envs/{env_id}")
async def destroy_environment(env_id: str):
    load_state(env_id)
    rc, stdout, stderr = run_script("destroy_env.sh", env_id)
    if rc != 0: raise HTTPException(500, stderr or "Failed")
    return {"success": True, "env_id": env_id, "output": stdout}

@app.get("/envs/{env_id}/logs")
async def get_logs(env_id: str, lines: int = 100):
    load_state(env_id)
    log_file = LOGS_DIR / env_id / "app.log"
    archived = LOGS_DIR / "archived" / env_id / "app.log"
    target = log_file if log_file.exists() else archived
    if not target.exists(): return {"env_id": env_id, "lines": [], "message": "No logs yet"}
    r = subprocess.run(["tail", f"-{lines}", str(target)], capture_output=True, text=True)
    return {"env_id": env_id, "count": len(r.stdout.splitlines()), "lines": r.stdout.splitlines()}

@app.get("/envs/{env_id}/health")
async def get_health(env_id: str, entries: int = 10):
    load_state(env_id)
    h = LOGS_DIR / env_id / "health.log"
    a = LOGS_DIR / "archived" / env_id / "health.log"
    target = h if h.exists() else a
    if not target.exists(): return {"env_id": env_id, "checks": [], "message": "No health data yet"}
    r = subprocess.run(["tail", f"-{entries}", str(target)], capture_output=True, text=True)
    checks = []
    for line in r.stdout.strip().splitlines():
        try: checks.append(json.loads(line))
        except: checks.append({"raw": line})
    return {"env_id": env_id, "count": len(checks), "checks": checks}

@app.post("/envs/{env_id}/outage")
async def trigger_outage(env_id: str, req: OutageRequest):
    if req.mode not in {"crash","pause","network","recover","stress"}: raise HTTPException(400, "Invalid mode")
    load_state(env_id)
    rc, stdout, stderr = run_script("simulate_outage.sh", "--env", env_id, "--mode", req.mode)
    if rc != 0: raise HTTPException(500, stderr or "Simulation failed")
    return {"success": True, "env_id": env_id, "mode": req.mode, "output": stdout}

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000, log_level="info")
