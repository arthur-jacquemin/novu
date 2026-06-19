---
name: run-novu
description: Run, start, build, launch, or screenshot the Novu monorepo — API service on port 3000 and Dashboard (Vite) on port 4201. Use when asked to run the project, start the dev server, verify a change works, or check the app is healthy.
---

# run-novu

Novu is a pnpm/nx monorepo. The two main dev surfaces are:

- **API** (`apps/api`) — NestJS on port 3000, watch mode
- **Dashboard** (`apps/dashboard`) — Vite/React on port 4201

The smoke harness is `.claude/skills/run-novu/smoke.sh`. For browser interaction use
`chromium-cli` against `http://localhost:4201`.

All commands run from the **repo root**.

---

## Prerequisites

### Node version
The project requires Node `>=22 <23`. Use nvm:

```bash
export PATH="$HOME/.nvm/versions/node/v22.22.0/bin:$PATH"
node --version   # must print v22.22.x
pnpm --version   # must print 11.0.9
```

If pnpm reports `Failed to switch pnpm to v11.0.9` or a binary path error, run:
```bash
npm install -g pnpm@11.0.9 --force
# Then copy the dist from global npm install into the corepack tools dir:
mkdir -p ~/Library/pnpm/.tools/@pnpm+macos-arm64/11.0.9/bin
cp -r ~/.nvm/versions/node/v22.22.0/lib/node_modules/pnpm/dist \
       ~/Library/pnpm/.tools/@pnpm+macos-arm64/11.0.9/bin/dist
```

### Infrastructure
MongoDB and Redis must be running. If the `laudspeaker-*` Docker containers are
already up they provide both on standard ports:
- MongoDB: `localhost:27017`
- Redis: `localhost:6379`

ClickHouse: the laudspeaker ClickHouse on port 8123 has a password set. Start a
dedicated Novu ClickHouse on port 8124 instead (the smoke script does this automatically):

```bash
docker run -d --name novu-clickhouse \
  -p 8124:8123 \
  -e CLICKHOUSE_DEFAULT_ACCESS_MANAGEMENT=1 \
  clickhouse/clickhouse-server:24.3-alpine
until curl -sf http://127.0.0.1:8124/ping > /dev/null; do sleep 1; done
```

### Environment file
Create `apps/api/src/.env` (only needed once, gitignored):

```bash
cat > apps/api/src/.env << 'EOF'
NODE_ENV=local
PORT=3000
API_ROOT_URL=http://127.0.0.1:3000
FRONT_BASE_URL=http://127.0.0.1:4201
DASHBOARD_URL=http://127.0.0.1:4201
STORE_ENCRYPTION_KEY="ChangeThisEncryptKey_32CharLong!"
DISABLE_USER_REGISTRATION=false
MONGO_URL=mongodb://127.0.0.1:27017/novu-db
MONGO_MAX_POOL_SIZE=500
REDIS_PORT=6379
REDIS_HOST=localhost
REDIS_DB_INDEX=2
IS_IN_MEMORY_CLUSTER_MODE_ENABLED=false
JWT_SECRET=LOCAL_ONLY_CHANGE_ME
S3_LOCAL_STACK=http://127.0.0.1:4566
S3_BUCKET_NAME=novu-local
S3_REGION=us-east-1
AWS_ACCESS_KEY_ID=test
AWS_SECRET_ACCESS_KEY=test
NEW_RELIC_ENABLED=false
STORE_NOTIFICATION_CONTENT=true
LOG_LEVEL=info
IS_API_RATE_LIMITING_ENABLED=false
NOVU_INTERNAL_SECRET_KEY=LOCAL_INTERNAL_SECRET_KEY
NOVU_SECRET_KEY=LOCAL_NOVU_SECRET_KEY
SUBSCRIBER_WIDGET_JWT_EXPIRATION_TIME='15 days'
CLICK_HOUSE_URL=http://127.0.0.1:8124
CLICK_HOUSE_USER=default
CLICK_HOUSE_PASSWORD=
CLICK_HOUSE_DATABASE=novu-local
EOF
```

---

## Build (first time or after git pull)

Internal packages must be built before the API or dashboard will start. Run these in
order (each takes 30–90 s):

```bash
export PATH="$HOME/.nvm/versions/node/v22.22.0/bin:$PATH"

# 1. All packages tagged type:package (shared, js, framework, etc.)
pnpm build:packages

# 2. Packages that build:packages skips (they're libs not tagged type:package)
pnpm --filter @novu/dal run build
pnpm --filter @novu/testing run build
pnpm --filter @novu/maily-render run build
pnpm --filter @novu/application-generic run build
pnpm --filter @novu/notifications run build
pnpm --filter @novu/maily-core run build

# 3. Generate API swagger metadata (required before first start)
pnpm --filter @novu/api-service run build:metadata
```

If `npm: command not found` appears during `pnpm build:packages`, the PATH is missing
the nvm node bin — re-export it as shown above.

---

## Run (agent path)

### Option A — smoke script (recommended, verifies health)

```bash
bash .claude/skills/run-novu/smoke.sh
# Or API only:
bash .claude/skills/run-novu/smoke.sh --api-only
# Or Dashboard only:
bash .claude/skills/run-novu/smoke.sh --dashboard-only
```

The script:
1. Starts `novu-clickhouse` container on port 8124 if not already running
2. Launches API in watch mode (`nest start --watch`) → `/tmp/novu-api.log`
3. Polls `GET /v1/health-check` until `{"status":"ok"}`
4. Launches Dashboard (Vite) → `/tmp/novu-dashboard.log`
5. Detects the actual port (4201 or next free) from the log
6. Confirms HTTP 200 on the dashboard root

### Option B — manual start

```bash
export PATH="$HOME/.nvm/versions/node/v22.22.0/bin:$PATH"
# API (watch mode):
pnpm --filter @novu/api-service start:dev > /tmp/novu-api.log 2>&1 &
# Dashboard:
pnpm --filter @novu/dashboard start > /tmp/novu-dashboard.log 2>&1 &
```

---

## Verify health

```bash
# API
curl -s http://127.0.0.1:3000/v1/health-check | \
  node -e "let d='';process.stdin.on('data',c=>d+=c).on('end',()=>console.log(JSON.parse(d).data.status))"
# Expected: ok

# Dashboard
curl -s -o /dev/null -w "%{http_code}" http://localhost:4201/
# Expected: 200
```

---

## Browser interaction (chromium-cli)

```bash
chromium-cli navigate http://localhost:4201
chromium-cli screenshot /tmp/novu-dashboard.png
chromium-cli evaluate "document.title"
```

---

## Stop

```bash
pkill -f "nest start"
pkill -f "vite.*dashboard"
docker stop novu-clickhouse 2>/dev/null || true
```

---

## Gotchas

- **`pnpm` not found / wrong version** — each Bash session needs `PATH="$HOME/.nvm/versions/node/v22.22.0/bin:$PATH"`. Corepack-managed pnpm picks up from this PATH. Running with Node v24 causes engine warnings and `npm: command not found` in build sub-scripts.
- **`npm: command not found` in `pnpm build:packages`** — nx runs build sub-scripts with a stripped PATH. Re-exporting `$HOME/.nvm/versions/node/v22.22.0/bin` before calling pnpm fixes it.
- **ClickHouse auth failure on port 8123** — the `laudspeaker-clickhouse-1` container has a plaintext password set via SQL (accessible only via `docker exec`, not HTTP). Do not use it for Novu. Use the dedicated `novu-clickhouse` on 8124.
- **Dashboard port collision** — if port 4201 is taken Vite silently moves to 4202. Detect from the log: `grep -oE 'http://localhost:[0-9]+' /tmp/novu-dashboard.log | head -1`.
- **ClickHouse errors in API log at startup** — non-fatal. The API still starts and health-check returns `ok`. The errors are about creating the `novu-local` database; it succeeds on the second attempt.
- **TSC shows 2939 errors then 0 errors** — normal. The first pass runs before internal packages resolve. SWC compiles fine; TSC catches up after file-watching triggers.
- **`Cannot find module '../../../../metadata'`** — the API metadata file wasn't generated. Run `pnpm --filter @novu/api-service run build:metadata` once.
- **`@novu/maily-core` missing in Dashboard** — `pnpm build:packages` doesn't include it. Build explicitly: `pnpm --filter @novu/maily-core run build`.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Failed to switch pnpm to v11.0.9` | See Prerequisites → pnpm fix above |
| `Cannot find module '@novu/shared/dist/cjs/index.js'` | Run `pnpm --filter @novu/shared run build` |
| `Cannot find module '@novu/application-generic'` | Run `pnpm --filter @novu/dal run build && pnpm --filter @novu/application-generic run build` |
| `Failed to resolve entry for package "@novu/maily-core"` | Run `pnpm --filter @novu/maily-core run build` |
| `npm: command not found` during build | `export PATH="$HOME/.nvm/versions/node/v22.22.0/bin:$PATH"` |
| `ClickHouseError: Authentication failed` on 8123 | Use port 8124 — see Prerequisites |
| API starts but no routes logged | Metadata not generated — run `build:metadata` |
