# DevOps Sandbox

A self-service platform for spinning up isolated ephemeral environments, simulating outages, monitoring health, and auto-destroying everything on a timer. Think miniature internal Heroku with a chaos engineering toggle.

---

## Architecture

```
                        +--------------------------------------------------+
                        |              Linux / WSL2 (single host)          |
                        |                                                  |
         HTTP :8080     |   +-----------------------------------------+   |
  User ---------------► |   |         sandbox-nginx (Docker)          |   |
                        |   |  Routes per-env traffic via conf.d/     |   |
                        |   |  nginx/conf.d/*.conf (auto-generated)   |   |
                        |   +------------------+----------------------+   |
                        |                      | proxy_pass               |
         HTTP :8000     |   +-----------------+v----------------------+   |
  User ---------------► |   |      sandbox-api (FastAPI, Docker)      |   |
                        |   |  POST   /envs                           |   |
                        |   |  GET    /envs                           |   |
                        |   |  DELETE /envs/:id                       |   |
                        |   |  GET    /envs/:id/logs                  |   |
                        |   |  GET    /envs/:id/health                |   |
                        |   |  POST   /envs/:id/outage               |   |
                        |   +------------------+----------------------+   |
                        |                      | bash scripts             |
                        |   +-----------------+v----------------------+   |
                        |   |         platform/ scripts               |   |
                        |   |  create_env.sh                         |   |
                        |   |  destroy_env.sh                        |   |
                        |   |  simulate_outage.sh                    |   |
                        |   |  cleanup_daemon.sh                     |   |
                        |   +------------------+----------------------+   |
                        |                      | docker run               |
                        |   +-----------------+v----------------------+   |
                        |   |   Per-Environment (fully isolated)      |   |
                        |   |                                         |   |
                        |   |   sandbox-app-<env-id>                 |   |
                        |   |   Flask demo app on :3000              |   |
                        |   |   Label: sandbox.env=<env-id>          |   |
                        |   |   Network: sandbox-net-<env-id>        |   |
                        |   +-----------------------------------------+   |
                        |                                                  |
                        |   +-----------------------------------------+   |
                        |   |   sandbox-monitor (Docker)              |   |
                        |   |   Polls GET /health every 30s           |   |
                        |   |   Writes logs/<env-id>/health.log       |   |
                        |   |   Marks env degraded after 3 failures   |   |
                        |   +-----------------------------------------+   |
                        |                                                  |
                        |   +-----------------------------------------+   |
                        |   |   cleanup_daemon.sh (nohup background)  |   |
                        |   |   Loops every 60s                       |   |
                        |   |   Destroys expired TTL environments     |   |
                        |   |   Logs to logs/cleanup.log              |   |
                        |   +-----------------------------------------+   |
                        +--------------------------------------------------+
```

---

## Prerequisites

- Linux or WSL2 (Ubuntu 22.04 recommended)
- Docker >= 24.0
- Docker Compose >= 2.20
- Python >= 3.10
- make, openssl, bash

---

## Quick Start

Zero to first running environment in 5 commands:

```bash
git clone https://github.com/YOUR_USERNAME/devops-sandbox.git
cd devops-sandbox
cp .env.example .env
make build
make up
make create NAME=hello TTL=300
```

---

## Full Demo Walkthrough

### 1. Start the platform

```bash
make build
make up
```

Verify everything is running:

```bash
docker ps
curl http://localhost:8000/health
```

Expected output:
```
{status:ok,time:1234567890.0}
```

---

### 2. Create an environment

```bash
make create NAME=myapp TTL=300
```

Expected output:
```
Creating environment: myapp  (ID: env-myapp-a1b2c3)
   Starting app container: sandbox-app-env-myapp-a1b2c3

Environment ready!
    ID   : env-myapp-a1b2c3
    URL  : http://env-myapp-a1b2c3.sandbox.local
    TTL  : 5m (auto-destroys at 2026-05-10T10:00:00Z)
    Logs : /home/user/devops-sandbox/logs/env-myapp-a1b2c3/app.log
```

---

### 3. List active environments

```bash
make list
```

Expected output:
```
  ID                                 NAME             STATUS           TTL
  ---------------------------------- ---------------- ---------------- --------
  env-myapp-a1b2c3                   myapp            running          4m32s
```

---

### 4. Check health

```bash
make health
```

---

### 5. View logs

```bash
make logs ENV=env-myapp-a1b2c3
```

Press Ctrl+C to stop tailing.

---

### 6. Simulate a crash

```bash
make simulate ENV=env-myapp-a1b2c3 MODE=crash
```

Wait 35 seconds then check health — environment should be degraded:

```bash
sleep 35 && make health
```

---

### 7. Recover

```bash
make simulate ENV=env-myapp-a1b2c3 MODE=recover
make health
```

---

### 8. Other simulation modes

```bash
# Freeze the container
make simulate ENV=env-myapp-a1b2c3 MODE=pause

# Isolate from network
make simulate ENV=env-myapp-a1b2c3 MODE=network

# Recover from any mode
make simulate ENV=env-myapp-a1b2c3 MODE=recover
```

---

### 9. Trigger outage via API

```bash
curl -X POST http://localhost:8000/envs/env-myapp-a1b2c3/outage   -H "Content-Type: application/json"   -d "{"mode":"crash"}"
```

---

### 10. Destroy manually

```bash
make destroy ENV=env-myapp-a1b2c3
make list
```

---

### 11. Auto-destroy via TTL

Create a short-lived environment and watch the daemon destroy it:

```bash
make create NAME=shortlived TTL=60
tail -f logs/cleanup.log
```

After 60 seconds the daemon destroys it automatically.

---

## API Reference

Interactive docs available at: http://localhost:8000/docs

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | /health | API health check |
| POST | /envs | Create a new environment |
| GET | /envs | List all active environments with TTL remaining |
| GET | /envs/:id | Get details of one environment |
| DELETE | /envs/:id | Destroy an environment |
| GET | /envs/:id/logs | Last 100 lines of app log |
| GET | /envs/:id/health | Last 10 health check results |
| POST | /envs/:id/outage | Trigger outage simulation |

### Create environment example

```bash
curl -X POST http://localhost:8000/envs   -H "Content-Type: application/json"   -d "{"name": "myapp", "ttl": 300}"
```

### Trigger outage example

```bash
curl -X POST http://localhost:8000/envs/env-myapp-a1b2c3/outage   -H "Content-Type: application/json"   -d "{"mode": "crash"}"
```

---

## Makefile Reference

```
make build                        Build all Docker images
make up                           Start platform (nginx + api + monitor + daemon)
make down                         Stop everything and destroy all envs
make create NAME=x TTL=300        Create a new environment
make destroy ENV=env-x-abc123     Destroy a specific environment
make list                         List all active environments
make logs ENV=env-x-abc123        Tail environment app logs
make health                       Show health status of all environments
make simulate ENV=x MODE=crash    Simulate crash
make simulate ENV=x MODE=pause    Simulate freeze
make simulate ENV=x MODE=network  Simulate network isolation
make simulate ENV=x MODE=recover  Recover from any outage
make clean                        Wipe all state, logs, and archives
```

---

## Outage Simulation Modes

| Mode | What happens | How to recover |
|------|-------------|----------------|
| crash | docker kill — container exits immediately | docker start |
| pause | docker pause — process frozen | docker unpause |
| network | docker network disconnect — loses routing | docker network connect |
| recover | Auto-detects and fixes current outage | N/A |
| stress | CPU spike with stress-ng for 30s | Auto-expires |

The script has a safety guard — it will never run against platform containers (nginx, api, monitor).

---

## File Structure

```
devops-sandbox/
├── platform/
│   ├── create_env.sh          Creates isolated environments
│   ├── destroy_env.sh         Tears down environments cleanly
│   ├── cleanup_daemon.sh      Auto-destroys TTL-expired envs
│   ├── simulate_outage.sh     Chaos injection (crash/pause/network)
│   ├── api.py                 FastAPI control plane
│   └── Dockerfile.api
├── nginx/
│   ├── nginx.conf             Main config (includes conf.d/)
│   └── conf.d/                Auto-generated per-env configs
├── monitor/
│   ├── health_poller.py       Polls /health every 30s
│   └── Dockerfile.monitor
├── demo-app/
│   ├── app.py                 Flask demo app (tenant workload)
│   └── Dockerfile
├── logs/
│   └── archived/              Post-destroy log archives
├── envs/                      Runtime JSON state files
├── docker-compose.yml
├── Makefile
├── .env.example
└── README.md
```

---

## Log Shipping

Approach A (implemented): docker logs -f pipes container output to logs/ENV_ID/app.log in the background. The PID is saved and killed on destroy — no zombie processes.

---

## Known Limitations

- Single host only — all containers run on one machine
- Health monitor shows FAIL if monitor container cannot resolve app container hostname directly — does not affect environment functionality
- No API authentication — add a key before exposing publicly
- stress mode requires stress-ng installed in the demo app image
- Cleanup daemon needs manual restart after host reboot
