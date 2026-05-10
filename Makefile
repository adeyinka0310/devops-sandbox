SHELL := /bin/bash
.DEFAULT_GOAL := help
ROOT_DIR := $(shell pwd)
PLATFORM  := $(ROOT_DIR)/platform
ENVS_DIR  := $(ROOT_DIR)/envs
LOGS_DIR  := $(ROOT_DIR)/logs
-include .env
export

.PHONY: help
help:
	@echo "make build   - build images"
	@echo "make up      - start platform"
	@echo "make down    - stop everything"
	@echo "make create NAME=x TTL=300 - create env"
	@echo "make destroy ENV=env-x-xxx - destroy env"
	@echo "make list    - list environments"
	@echo "make logs ENV=env-x-xxx - tail logs"
	@echo "make health  - show health"
	@echo "make simulate ENV=x MODE=crash - chaos"
	@echo "make clean   - wipe state"

.PHONY: build
build:
	docker build -t sandbox-demo-app ./demo-app
	docker build -t sandbox-api -f platform/Dockerfile.api ./platform
	docker build -t sandbox-monitor -f monitor/Dockerfile.monitor ./monitor

.PHONY: up
up:
	@[ -f .env ] || cp .env.example .env
	mkdir -p logs envs nginx/conf.d logs/archived
	docker compose up -d nginx api monitor
	@sleep 2
	$(MAKE) daemon-start
	@echo "Platform is up! API: http://localhost:8000"

.PHONY: down
down:
	@for f in $(ENVS_DIR)/*.json; do [ -f "$$f" ] || continue; ENV_ID=$$(basename $$f .json); bash $(PLATFORM)/destroy_env.sh $$ENV_ID 2>/dev/null || true; done
	$(MAKE) daemon-stop
	docker compose down --remove-orphans

.PHONY: create
create:
ifdef NAME
	bash $(PLATFORM)/create_env.sh "$(NAME)" "$(or $(TTL),1800)"
else
	@read -p "Environment name: " name; read -p "TTL in seconds [1800]: " ttl; bash $(PLATFORM)/create_env.sh "$$name" "$${ttl:-1800}"
endif

.PHONY: destroy
destroy:
ifndef ENV
	$(error ENV is required. Example: make destroy ENV=env-foo-abc123)
endif
	bash $(PLATFORM)/destroy_env.sh "$(ENV)"

.PHONY: list
list:
	@python3 $(PLATFORM)/list_envs.py $(ENVS_DIR)

.PHONY: logs
logs:
ifndef ENV
	$(error ENV is required)
endif
	@if [ -f "$(LOGS_DIR)/$(ENV)/app.log" ]; then tail -f "$(LOGS_DIR)/$(ENV)/app.log"; elif [ -f "$(LOGS_DIR)/archived/$(ENV)/app.log" ]; then tail -100 "$(LOGS_DIR)/archived/$(ENV)/app.log"; else echo "No logs found for $(ENV)"; fi

.PHONY: health
health:
	@python3 $(PLATFORM)/show_health.py $(ENVS_DIR) $(LOGS_DIR)

.PHONY: simulate
simulate:
ifndef ENV
	$(error ENV is required)
endif
ifndef MODE
	$(error MODE required: crash|pause|network|recover|stress)
endif
	bash $(PLATFORM)/simulate_outage.sh --env "$(ENV)" --mode "$(MODE)"

.PHONY: daemon-start
daemon-start:
	@PF="$(LOGS_DIR)/cleanup_daemon.pid"; if [ -f "$$PF" ] && kill -0 $$(cat "$$PF") 2>/dev/null; then echo "Daemon already running"; else mkdir -p $(LOGS_DIR); nohup bash $(PLATFORM)/cleanup_daemon.sh >> $(LOGS_DIR)/cleanup.log 2>&1 & echo "Daemon started"; fi

.PHONY: daemon-stop
daemon-stop:
	@PF="$(LOGS_DIR)/cleanup_daemon.pid"; if [ -f "$$PF" ]; then kill $$(cat "$$PF") 2>/dev/null && echo "Daemon stopped" || echo "Not running"; rm -f "$$PF"; else echo "Daemon not running"; fi

.PHONY: clean
clean:
	@read -p "Wipe ALL state, logs, archives? [y/N] " ans && [ "$$ans" = "y" ] || exit 1
	$(MAKE) daemon-stop 2>/dev/null || true
	rm -f $(ENVS_DIR)/*.json
	rm -rf $(LOGS_DIR)/*/
	rm -f nginx/conf.d/*.conf
	mkdir -p $(LOGS_DIR)/archived
	@echo "Cleaned."
