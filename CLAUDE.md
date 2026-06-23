# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Novu — open-source communication infrastructure for products and AI agents. Sends notifications across Inbox/In-App, Email, SMS, Push, and Chat through one API, with workflows, digests, and an embeddable `<Inbox />`. Distributed in three modes: **Community Edition** (MIT), **Enterprise Cloud**, and **On-Prem Enterprise**. Changes targeting Enterprise or Cloud must be gated (feature flag or env var) so they don't break Community / self-hosted on-prem.

## Toolchain

- pnpm/Nx monorepo. Node `>=22 <23` (`.nvmrc` pins 22.22.1), pnpm `11.0.9`. `preinstall` enforces pnpm via `only-allow`.
- Workspaces: `apps/*`, `libs/*`, `packages/*`, `enterprise/packages/*`, `playground/*`.
- Linting/formatting is **Biome** (not ESLint/Prettier), config in `biome.json`. `enterprise/` is a git submodule (`.source`).

## Commands

Run from the repo root.

```bash
# Build (required after changes to packages/, libs/, or enterprise/; NOT for apps/ edits)
pnpm build                       # all projects except next/nest apps
pnpm build:api                   # nx build @novu/api-service
pnpm build:packages              # all tag:type:package projects

# Dev servers (apps build themselves when their dev server starts)
pnpm start:api:dev               # API — NestJS, port 3000, OpenAPI at /openapi
pnpm start:worker                # Worker — only for notification flows
pnpm start:ws                    # WebSocket — only for real-time features
pnpm start:dashboard             # Dashboard — Vite/React, port 4201
pnpm start                       # jarvis interactive launcher (or `mprocs` via mprocs.yaml)

# Lint / format / typecheck (Biome)
pnpm check                       # biome check (lint + format check)
pnpm check:fix                   # biome check --write
cd apps/<app> && pnpm check      # per-app lint

# Tests
cd apps/api && pnpm test         # API unit tests (Mocha + ts-node, src/**/*.spec.ts)
cd apps/worker && pnpm test      # Worker unit tests (Mocha + ts-node)
cd apps/dashboard && pnpm test:e2e   # Dashboard E2E (Playwright; start dashboard first)
pnpm test:providers              # provider package tests
# API E2E: see .cursor/skills/run-api-e2e-tests/SKILL.md
# OpenAPI validation: cd apps/api && npm run lint:openapi  (requires API running)
```

To run a single API/worker test, pass a Mocha grep/file filter to the app-level `pnpm test`.

### Infrastructure

```bash
docker compose -f docker/local/docker-compose.yml up -d
```

| Service | Port | Purpose |
|---------|------|---------|
| MongoDB | 27017 | Primary database |
| Redis | 6379 | Caching + Bull queues |
| ClickHouse | 8123 (HTTP) / 9000 (native) | Analytics, activity feed, traces |
| LocalStack | 4566 | S3 emulation (optional) |

The `run-novu` skill (`.claude/skills/run-novu/`) has a smoke harness and a known-good local `apps/api/src/.env`.

## Architecture

**Dependency graph** (know the blast radius before touching shared code):

```
apps:    api → application-generic → dal       dashboard → react → js → shared
         worker → application-generic           dashboard → framework
         ws → application-generic
         api/worker → shared
```

- **`apps/api`** — NestJS + Express REST API. MongoDB via `libs/dal`, Redis+Bull, ClickHouse for analytics/traces. Auth via Clerk or Better Auth.
- **`apps/worker`** — NestJS background job processing. Bull + Redis queues; one `send-message` use-case per channel under `src/app/workflow/usecases/`.
- **`apps/ws`** — NestJS Socket.io (Redis adapter) for real-time inbox/read-sync. Events here are consumed by `@novu/js` and `@novu/react` — new event types need matching package updates.
- **`apps/dashboard`** — React 19 + Vite, Radix/shadcn, Tailwind, TanStack Query, React Router.
- **`apps/webhook` / `apps/inbound-mail`** — inactive/peripheral; don't touch except in monorepo-wide refactors.
- **`libs/dal`** — data access layer (MongoDB repositories). All DB queries go through here.
- **`libs/application-generic`** — shared business logic, queue config, ClickHouse `LogRepository`.
- **`packages/shared`** — types/DTOs/enums/utils for both frontend and backend; keep side-effect free.
- **`packages/framework`** — code-first workflow SDK (developer-facing API).
- **`packages/providers`** — channel provider implementations (`IEmailProvider`, `ISmsProvider`, …).
- **`packages/js`, `packages/react`, `packages/nextjs`, `packages/react-native`** — published client SDKs.
- **`libs/internal-sdk`** — auto-generated; never edit by hand.
- Enterprise features live in `apps/*/src/ee/` and `enterprise/` (submodule).

### CQRS pattern (API + Worker)

Business logic lives in **use-case classes**, never in controllers. Each use-case takes a typed command/query and returns a typed result via `execute(command)`. Controllers only route. Never put DB queries in controllers.

## Conventions

General (see `.cursor/rules/novu.mdc`):
- File/dir names: lowercase-with-dashes. Named exports for all components.
- TypeScript: `interface` on the backend, `type` on the frontend — overrides any "prefer interfaces" default.
- Blank line before every `return`. No nested ternaries.
- Animations: import from `"motion/react"` (not `framer-motion`).

API (`.cursor/rules/api.mdc`):
- Protected routes use `@RequireAuthentication()`; SDK/API-key routes also `@ExternalApiAccessible`.
- Controller methods: `get/list/create/update/deleteEntityName`. List endpoints paginate + `@SdkUsePagination`.
- Every endpoint needs `@ApiOperation`, `@ApiResponse`, `@ApiTags`.
- Migrations: `apps/api/migrations/<desc>/<action>.ts`, run via `npm run migration -- ./migrations/<path>.ts`. Never rename existing migrations (referenced in docs).

DAL repositories (`.cursor/rules/dal-repository.mdc`):
- **New** repos extend `BaseRepositoryV2` (requires explicit `select`); existing 32 repos stay on deprecated `BaseRepository` — don't migrate them.
- Never use `_model`/`MongooseModel` directly. Every query must include `_environmentId` or `_organizationId` (tenant isolation, enforced by type). Transactions via `repository.withTransaction(...)`, run ops sequentially.

Dashboard (`.cursor/rules/dashboard.mdc`):
- TanStack Query for all server state (no `useEffect` + `fetch`). Invalidate queries after mutations.
- Build only on existing Radix/shadcn components in `src/components/ui/`; ask before adding UI libs or new shared components. Tailwind utilities for styling. React Router `<Link>`/`useNavigate`, never `window.location`.

ClickHouse (`.cursor/rules/clickhouse.mdc`): inject `ClickHouseService`/`ClickHouseBatchService` (never instantiate clients); repos extend `LogRepository`; migrations are additive-only numbered `.sql` files in `apps/api/migrations/clickhouse-migrations/`, gated behind feature flags.

## Pull requests

Title: `type(scope): Description fixes NV-<ticket-id>`. Scopes: `dashboard`, `api-service`, `worker`, `shared`, `js`, `react`, `react-native`, `nextjs`, `providers`, `root`. Ensure a Linear ticket exists (create if missing). When changes touch `enterprise/`, open a matching PR in `novuhq/packages-enterprise` from `next` — the Validate Submodule Sync check failing is expected, don't fix it.

## AI boundaries (from AGENTS.md)

- Ask first before: new UI components outside `apps/dashboard/src/components/`, adding npm deps, modifying MongoDB models / ClickHouse tables / anything in `enterprise/` or `packages/providers/`.
- Never edit `libs/internal-sdk` (generated) or copy `playground/` patterns into production.

More detail lives in `.cursor/rules/*.mdc` and `.cursor/skills/*` — consult them for the area you're working in.
