.PHONY: install setup-sudo remove-sudo start stop restart status tunnel \
        kill-tunnel clear clear-ipad clear-iphone clear-iphone2 clear-iphone3 clear-all logs help \
        start-ipad start-iphone start-iphone2 stop-ipad stop-iphone stop-iphone2 \
        start-iphone3 stop-iphone3 restart-iphone3 mount-iphone3-ddi \
        restart-ipad restart-iphone restart-iphone2 mount-iphone-ddi mount-iphone2-ddi \
        status-all list-devices

# Per-machine overrides (device UDIDs etc). The file is gitignored — copy
# Makefile.local.example or run `make list-devices` to get your UDIDs.
-include Makefile.local

IPAD_UDID    ?=
IPHONE_UDID  ?=
IPHONE2_UDID ?=
IPHONE3_UDID ?=
IPAD_PORT    ?= 7766
IPHONE_PORT  ?= 7767
IPHONE2_PORT ?= 7770
IPHONE3_PORT ?= 7771
# Real-world location — teleport here before clearing simulated GPS so iOS
# picks up the correct timezone. Format: LAT,LON  (set in Makefile.local)
HOME_POSITION ?=

# Build "--udid <id>" only when the variable is non-empty, so the multi-device
# targets fall back to auto-detect when no UDID is configured.
IPAD_UDID_FLAG    := $(if $(IPAD_UDID),--udid $(IPAD_UDID))
IPHONE_UDID_FLAG  := $(if $(IPHONE_UDID),--udid $(IPHONE_UDID))
IPHONE2_UDID_FLAG := $(if $(IPHONE2_UDID),--udid $(IPHONE2_UDID))
IPHONE3_UDID_FLAG := $(if $(IPHONE3_UDID),--udid $(IPHONE3_UDID))
HOME_FLAG         := $(if $(HOME_POSITION),--home $(HOME_POSITION))

help: ## Show this help
	@grep -hE '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

install: ## One-time setup on macOS (uv + pymobiledevice3 + 裝置 checklist)
	@bash scripts/install.sh

setup-sudo: ## Install NOPASSWD sudoers rule so `make tunnel` doesn't prompt
	@bash scripts/setup_sudo.sh

remove-sudo: ## Remove the sudoers rule installed by setup-sudo
	@if [ -f /etc/sudoers.d/pikmin-walk-tunneld ]; then \
		sudo rm /etc/sudoers.d/pikmin-walk-tunneld && \
		echo "✓ removed /etc/sudoers.d/pikmin-walk-tunneld"; \
	else \
		echo "  (沒有 setup-sudo 過，沒事可做)"; \
	fi

# ─── Legacy single-device targets (use auto-detect) ──────────────────────

start: tunnel ## Start server (auto-detect device, port 7766)
	@if lsof -iTCP:$(IPAD_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
		echo "server already running on :$(IPAD_PORT)"; \
	else \
		cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && \
		nohup uv run server.py > /tmp/pikmin-server.log 2>&1 & \
		for i in $$(seq 1 15); do \
			sleep 1; \
			if lsof -iTCP:$(IPAD_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
				echo "✓ server up → http://localhost:$(IPAD_PORT) ($${i}s)"; \
				exit 0; \
			fi; \
		done; \
		echo "✗ server failed after 15s — check: cat /tmp/pikmin-server.log"; \
	fi

# Stop targets kill by listening port (reliable) instead of pkill -f
# matching the cmdline, because `uv run server.py` execs into python and
# the actual process's cmdline becomes `python server.py …` — pkill
# wouldn't see "uv run" any more and would silently fail to kill.
define KILL_PORT
	@PIDS=$$(lsof -t -iTCP:$(1) -sTCP:LISTEN 2>/dev/null); \
	if [ -n "$$PIDS" ]; then \
		kill $$PIDS 2>/dev/null; \
		echo "✓ stopped on :$(1) (pid $$PIDS)"; \
	else \
		echo "  (nothing on :$(1))"; \
	fi
endef

stop: ## Stop all pikmin servers (by port)
	$(call KILL_PORT,$(IPAD_PORT))
	$(call KILL_PORT,$(IPHONE_PORT))
	$(call KILL_PORT,$(IPHONE2_PORT))
	$(call KILL_PORT,$(IPHONE3_PORT))

restart: stop ## Restart default server
	@for i in $$(seq 1 24); do \
		lsof -iTCP:$(IPAD_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1 || break; \
		sleep 0.5; \
	done
	@$(MAKE) start

# ─── Multi-device targets ────────────────────────────────────────────────

start-ipad: tunnel ## Start iPad server on port 7766
	@if lsof -iTCP:$(IPAD_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
		echo "iPad server already running on :$(IPAD_PORT)"; \
	else \
		cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && \
		nohup uv run server.py --port $(IPAD_PORT) $(IPAD_UDID_FLAG) \
			> /tmp/pikmin-ipad.log 2>&1 & \
		for i in $$(seq 1 15); do \
			sleep 1; \
			if lsof -iTCP:$(IPAD_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
				echo "✓ iPad → http://localhost:$(IPAD_PORT) ($${i}s)"; \
				exit 0; \
			fi; \
		done; \
		echo "✗ failed after 15s — cat /tmp/pikmin-ipad.log"; \
	fi

mount-iphone-ddi: tunnel ## Mount DeveloperDiskImage on iPhone (needed after reboot)
	@if [ -z "$(IPHONE_UDID)" ]; then \
		echo "✗ IPHONE_UDID not set — add it to Makefile.local"; exit 1; \
	fi
	@# iOS 17+ needs the personalized DDI, mounted over the tunneld tunnel
	@# (USB or Wi-Fi). "already mounted" is reported as an error — ignore it.
	@out=$$($(PMD) mounter auto-mount --tunnel $(IPHONE_UDID) 2>&1); \
	if echo "$$out" | grep -q 'already mounted'; then echo '  DDI: already mounted'; \
	elif echo "$$out" | grep -q 'mounted successfully'; then echo '  DDI: mounted successfully'; \
	else echo "$$out" | grep -oE '[A-Za-z]*Error.*' | tail -1 | sed 's/^/  DDI: /'; fi; true

start-iphone: mount-iphone-ddi ## Start iPhone server on port 7767 (auto-mounts DDI)
	@if lsof -iTCP:$(IPHONE_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
		echo "iPhone server already running on :$(IPHONE_PORT)"; \
	else \
		cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && \
		nohup uv run server.py --port $(IPHONE_PORT) $(IPHONE_UDID_FLAG) \
			> /tmp/pikmin-iphone.log 2>&1 & \
		for i in $$(seq 1 15); do \
			sleep 1; \
			if lsof -iTCP:$(IPHONE_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
				echo "✓ iPhone → http://localhost:$(IPHONE_PORT) ($${i}s)"; \
				exit 0; \
			fi; \
		done; \
		echo "✗ failed after 15s — cat /tmp/pikmin-iphone.log"; \
	fi

mount-iphone2-ddi: tunnel ## Mount DDI on iPhone 2 (needed after reboot)
	@if [ -z "$(IPHONE2_UDID)" ]; then \
		echo "✗ IPHONE2_UDID not set — add it to Makefile.local"; exit 1; \
	fi
	@# iOS 17+ needs the personalized DDI, mounted over the tunneld tunnel
	@# (USB or Wi-Fi). "already mounted" is reported as an error — ignore it.
	@out=$$($(PMD) mounter auto-mount --tunnel $(IPHONE2_UDID) 2>&1); \
	if echo "$$out" | grep -q 'already mounted'; then echo '  DDI: already mounted'; \
	elif echo "$$out" | grep -q 'mounted successfully'; then echo '  DDI: mounted successfully'; \
	else echo "$$out" | grep -oE '[A-Za-z]*Error.*' | tail -1 | sed 's/^/  DDI: /'; fi; true

start-iphone2: mount-iphone2-ddi ## Start iPhone-2 server on port 7770 (auto-mounts DDI)
	@if lsof -iTCP:$(IPHONE2_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
		echo "iPhone-2 server already running on :$(IPHONE2_PORT)"; \
	else \
		cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && \
		nohup uv run server.py --port $(IPHONE2_PORT) $(IPHONE2_UDID_FLAG) \
			> /tmp/pikmin-iphone2.log 2>&1 & \
		for i in $$(seq 1 15); do \
			sleep 1; \
			if lsof -iTCP:$(IPHONE2_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
				echo "✓ iPhone-2 → http://localhost:$(IPHONE2_PORT) ($${i}s)"; \
				exit 0; \
			fi; \
		done; \
		echo "✗ failed after 15s — cat /tmp/pikmin-iphone2.log"; \
	fi

mount-iphone3-ddi: tunnel ## Mount DDI on iPhone 3 (needed after reboot)
	@if [ -z "$(IPHONE3_UDID)" ]; then \
		echo "✗ IPHONE3_UDID not set — add it to Makefile.local"; exit 1; \
	fi
	@# iOS 17+ needs the personalized DDI, mounted over the tunneld tunnel
	@# (USB or Wi-Fi). "already mounted" is reported as an error — ignore it.
	@out=$$($(PMD) mounter auto-mount --tunnel $(IPHONE3_UDID) 2>&1); \
	if echo "$$out" | grep -q 'already mounted'; then echo '  DDI: already mounted'; \
	elif echo "$$out" | grep -q 'mounted successfully'; then echo '  DDI: mounted successfully'; \
	else echo "$$out" | grep -oE '[A-Za-z]*Error.*' | tail -1 | sed 's/^/  DDI: /'; fi; true

start-iphone3: mount-iphone3-ddi ## Start iPhone-3 server on port 7771 (auto-mounts DDI)
	@if lsof -iTCP:$(IPHONE3_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
		echo "iPhone-3 server already running on :$(IPHONE3_PORT)"; \
	else \
		cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && \
		nohup uv run server.py --port $(IPHONE3_PORT) $(IPHONE3_UDID_FLAG) \
			> /tmp/pikmin-iphone3.log 2>&1 & \
		for i in $$(seq 1 15); do \
			sleep 1; \
			if lsof -iTCP:$(IPHONE3_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1; then \
				echo "✓ iPhone-3 → http://localhost:$(IPHONE3_PORT) ($${i}s)"; \
				exit 0; \
			fi; \
		done; \
		echo "✗ failed after 15s — cat /tmp/pikmin-iphone3.log"; \
	fi

stop-ipad: ## Stop iPad server only
	$(call KILL_PORT,$(IPAD_PORT))

stop-iphone: ## Stop iPhone server only
	$(call KILL_PORT,$(IPHONE_PORT))

stop-iphone2: ## Stop iPhone-2 server only
	$(call KILL_PORT,$(IPHONE2_PORT))

stop-iphone3: ## Stop iPhone-3 server only
	$(call KILL_PORT,$(IPHONE3_PORT))

# wait-for-port helper: poll up to 12s for the port to free after
# stop-*. Necessary because graceful shutdown (broadcast + DVT close)
# can take 3-5s — `sleep 1` is not enough and start-* would see the
# port still bound and bail without starting a new server.
restart-ipad: stop-ipad ## Restart iPad server (stop → clear GPS → start)
	-@$(MAKE) clear-ipad
	@for i in $$(seq 1 24); do \
		lsof -iTCP:$(IPAD_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1 || break; \
		sleep 0.5; \
	done
	@$(MAKE) start-ipad

restart-iphone: stop-iphone ## Restart iPhone server (stop → clear GPS → start)
	-@$(MAKE) clear-iphone
	@for i in $$(seq 1 24); do \
		lsof -iTCP:$(IPHONE_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1 || break; \
		sleep 0.5; \
	done
	@$(MAKE) start-iphone

restart-iphone2: stop-iphone2 ## Restart iPhone-2 server (stop → clear GPS → start)
	-@$(MAKE) clear-iphone2
	@for i in $$(seq 1 24); do \
		lsof -iTCP:$(IPHONE2_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1 || break; \
		sleep 0.5; \
	done
	@$(MAKE) start-iphone2

restart-iphone3: stop-iphone3 ## Restart iPhone-3 server (stop → clear GPS → start)
	-@$(MAKE) clear-iphone3
	@for i in $$(seq 1 24); do \
		lsof -iTCP:$(IPHONE3_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1 || break; \
		sleep 0.5; \
	done
	@$(MAKE) start-iphone3

restart-all: stop ## Restart all servers
	@sleep 1
	@$(MAKE) start-all

start-all: tunnel start-ipad start-iphone start-iphone2 start-iphone3 ## Start ALL servers (iPad + iPhone + iPhone-2 + iPhone-3)

up: osrm-up tunnel start-all ## Start EVERYTHING (OSRM + tunneld + both servers)

# ─── OSRM ────────────────────────────────────────────────────────────────

osrm-up: ## Start OSRM Docker containers (Ontario + Taiwan)
	@docker ps --format '{{.Names}}' | grep -q osrm-ontario || \
		docker start osrm-ontario >/dev/null 2>&1 && echo "✓ osrm-ontario (:5050)" || \
		echo "  ⚠ osrm-ontario missing — docker run needed"
	@docker ps --format '{{.Names}}' | grep -q osrm-taiwan || \
		docker start osrm-taiwan >/dev/null 2>&1 && echo "✓ osrm-taiwan (:5051)" || \
		echo "  ⚠ osrm-taiwan missing — docker run needed"

osrm-down: ## Stop OSRM containers
	@docker stop osrm-ontario osrm-taiwan 2>/dev/null | sed 's/^/✓ /' || true

# ─── Shared ──────────────────────────────────────────────────────────────

# pymobiledevice3 absolute path — bare `pymobiledevice3` would resolve
# via PATH and may pick up the `uv run` venv copy instead of the user's
# pinned install. Hard-code the path so `make tunnel` always uses the
# same binary regardless of caller environment.
PMD := $(HOME)/.local/bin/pymobiledevice3

tunnel: ## Start tunneld if not running (sudo, iOS 17+ only)
	@if pgrep -f "pymobiledevice3.*tunneld" >/dev/null 2>&1; then \
		echo "✓ tunneld already running"; \
	else \
		echo "starting tunneld (needs sudo)..."; \
		sudo $(PMD) remote tunneld </dev/null > /tmp/pikmin-tunneld.log 2>&1 & \
		sleep 3; \
		pgrep -f "pymobiledevice3.*tunneld" >/dev/null 2>&1 && \
			echo "✓ tunneld up" || echo "✗ tunneld failed (cat /tmp/pikmin-tunneld.log)"; \
	fi

kill-tunnel: ## Stop tunneld
	@sudo /usr/bin/pkill -f "pymobiledevice3.*tunneld" 2>/dev/null && echo "✓ tunneld stopped" || echo "not running"

cleanup: ## Stop EVERYTHING (servers + tunneld + OSRM containers)
	@pkill -f "uv run server.py" 2>/dev/null && echo "✓ servers" || echo "  (no servers)"
	@sudo pkill -f "pymobiledevice3.*tunneld" 2>/dev/null && echo "✓ tunneld" || echo "  (no tunneld)"
	@docker stop osrm-ontario osrm-taiwan 2>/dev/null | sed 's/^/✓ /' || echo "  (no OSRM containers)"
	@echo "done"

status: ## Show running status (all servers + tunneld + devices)
	@echo "== tunneld =="
	@pgrep -f "pymobiledevice3.*tunneld" >/dev/null 2>&1 && \
		echo "  ✓ running" || echo "  ✗ not running"
	@echo "== servers =="
	@lsof -iTCP:$(IPAD_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1 && \
		echo "  ✓ iPad     → :$(IPAD_PORT)" || echo "  ✗ iPad     (:$(IPAD_PORT))"
	@lsof -iTCP:$(IPHONE_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1 && \
		echo "  ✓ iPhone   → :$(IPHONE_PORT)" || echo "  ✗ iPhone   (:$(IPHONE_PORT))"
	@lsof -iTCP:$(IPHONE2_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1 && \
		echo "  ✓ iPhone-2 → :$(IPHONE2_PORT)" || echo "  ✗ iPhone-2 (:$(IPHONE2_PORT))"
	@lsof -iTCP:$(IPHONE3_PORT) -sTCP:LISTEN -nP >/dev/null 2>&1 && \
		echo "  ✓ iPhone-3 → :$(IPHONE3_PORT)" || echo "  ✗ iPhone-3 (:$(IPHONE3_PORT))"
	@echo "== USB devices =="
	@pymobiledevice3 usbmux list 2>/dev/null | python3 -c "import sys,json; d=json.load(sys.stdin); [print(f'  {x[\"DeviceName\"]} ({x[\"ProductType\"]}/{x[\"ProductVersion\"]}) {x[\"UniqueDeviceID\"][:12]}') for x in d]" 2>/dev/null || echo "  (none)"

list-devices: ## List connected USB devices with UDIDs
	@pymobiledevice3 usbmux list

clear: ## Clear simulated location on first connected device
	@cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && uv run clear.py $(HOME_FLAG)

clear-ipad: tunnel ## Clear simulated location on iPad
	@cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && uv run clear.py $(IPAD_UDID_FLAG) --port $(IPAD_PORT) $(HOME_FLAG)

clear-iphone: tunnel ## Clear simulated location on iPhone
	@cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && uv run clear.py $(IPHONE_UDID_FLAG) --port $(IPHONE_PORT) $(HOME_FLAG)

clear-iphone2: tunnel ## Clear simulated location on iPhone-2
	@cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && uv run clear.py $(IPHONE2_UDID_FLAG) --port $(IPHONE2_PORT) $(HOME_FLAG)

clear-iphone3: tunnel ## Clear simulated location on iPhone-3
	@cd $(dir $(abspath $(lastword $(MAKEFILE_LIST)))) && uv run clear.py $(IPHONE3_UDID_FLAG) --port $(IPHONE3_PORT) $(HOME_FLAG)

clear-all: ## Clear simulated location on every configured device
	-@[ -n "$(IPAD_UDID)" ] && echo "== iPad ==" && $(MAKE) --no-print-directory clear-ipad || true
	-@[ -n "$(IPHONE_UDID)" ] && echo "== iPhone ==" && $(MAKE) --no-print-directory clear-iphone || true
	-@[ -n "$(IPHONE2_UDID)" ] && echo "== iPhone-2 ==" && $(MAKE) --no-print-directory clear-iphone2 || true
	-@[ -n "$(IPHONE3_UDID)" ] && echo "== iPhone-3 ==" && $(MAKE) --no-print-directory clear-iphone3 || true

logs: ## Tail all logs
	@tail -f /tmp/pikmin-server.log /tmp/pikmin-ipad.log /tmp/pikmin-iphone.log /tmp/pikmin-iphone2.log /tmp/pikmin-iphone3.log /tmp/pikmin-tunneld.log 2>/dev/null
