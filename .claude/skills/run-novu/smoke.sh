#!/usr/bin/env bash
# smoke.sh — Launch Novu API + Dashboard and verify they are healthy.
# Run from the repo root.
# Usage: bash .claude/skills/run-novu/smoke.sh [--api-only] [--dashboard-only]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
NODE_BIN="$HOME/.nvm/versions/node/v22.22.0/bin"
export PATH="$NODE_BIN:$PATH"

API_LOG="/tmp/novu-api.log"
DASH_LOG="/tmp/novu-dashboard.log"
API_PORT=3000
DASH_PORT=4201

# ── Helpers ─────────────────────────────────────────────────────────────────

log()  { echo "[smoke] $*"; }
fail() { echo "[smoke] FAIL: $*" >&2; exit 1; }

wait_url() {
  local url="$1" label="$2" timeout="${3:-60}"
  log "Waiting for $label at $url …"
  local i=0
  while ! curl -sf "$url" > /dev/null 2>&1; do
    i=$((i+1))
    [ $i -ge $timeout ] && fail "$label did not respond within ${timeout}s"
    sleep 1
  done
  log "$label is up"
}

# ── Prerequisite: ClickHouse on 8124 ────────────────────────────────────────

if ! curl -sf http://127.0.0.1:8124/ping > /dev/null 2>&1; then
  log "Starting novu-clickhouse container on port 8124 …"
  docker run -d --name novu-clickhouse \
    -p 8124:8123 \
    -e CLICKHOUSE_DEFAULT_ACCESS_MANAGEMENT=1 \
    clickhouse/clickhouse-server:24.3-alpine
  until curl -sf http://127.0.0.1:8124/ping > /dev/null 2>&1; do sleep 1; done
  log "ClickHouse ready"
else
  log "ClickHouse already listening on port 8124"
fi

# ── Launch API ───────────────────────────────────────────────────────────────

if [[ "${1:-}" != "--dashboard-only" ]]; then
  log "Starting API (logs → $API_LOG) …"
  pkill -f "nest start" 2>/dev/null || true
  (cd "$ROOT" && pnpm --filter @novu/api-service start:dev > "$API_LOG" 2>&1) &
  API_PID=$!
  log "API PID: $API_PID"
  wait_url "http://127.0.0.1:${API_PORT}/v1/health-check" "API"
  STATUS=$(curl -s http://127.0.0.1:${API_PORT}/v1/health-check | \
    node -e "let d='';process.stdin.on('data',c=>d+=c).on('end',()=>console.log(JSON.parse(d).data.status))")
  [ "$STATUS" = "ok" ] || fail "API health status: $STATUS"
  log "API health: $STATUS ✓"
fi

# ── Launch Dashboard ─────────────────────────────────────────────────────────

if [[ "${1:-}" != "--api-only" ]]; then
  log "Starting Dashboard (logs → $DASH_LOG) …"
  pkill -f "vite.*dashboard" 2>/dev/null || true
  (cd "$ROOT" && pnpm --filter @novu/dashboard start > "$DASH_LOG" 2>&1) &
  DASH_PID=$!
  log "Dashboard PID: $DASH_PID"
  # Vite picks 4201 or next free port — detect it
  for i in $(seq 1 30); do
    PORT=$(grep -oE 'http://localhost:[0-9]+' "$DASH_LOG" 2>/dev/null | head -1 | grep -oE '[0-9]+$') && break
    sleep 1
  done
  [ -n "${PORT:-}" ] || fail "Could not detect dashboard port in logs"
  wait_url "http://localhost:${PORT}/" "Dashboard"
  CODE=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:${PORT}/)
  [ "$CODE" = "200" ] || fail "Dashboard returned HTTP $CODE"
  log "Dashboard HTTP $CODE on port $PORT ✓"
fi

log "All services healthy."
echo ""
echo "  API       → http://localhost:${API_PORT}"
if [ -n "${PORT:-}" ]; then
  echo "  Dashboard → http://localhost:${PORT}"
fi
exit 0
