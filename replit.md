# Boltsmar Hockey Tournament

A public, single-tournament hockey draft site with live player, team, and snake-draft views plus database-authorized admin controls.

## Run & Operate

- `pnpm --filter @workspace/api-server run dev` — run the API server (port 5000)
- `pnpm run typecheck` — full typecheck across all packages
- `pnpm run build` — typecheck + build all packages
- `pnpm --filter @workspace/api-spec run codegen` — regenerate API hooks and Zod schemas from the OpenAPI spec
- `pnpm --filter @workspace/db run push` — push DB schema changes (dev only)
- API Server env: `DATABASE_URL` — Postgres connection string
- Tournament web app env: `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` — see `artifacts/boltsmar-hockey-tournament/supabase/SETUP.md`

## Stack

- pnpm workspaces, Node.js 24, TypeScript 5.9
- API: Express 5
- DB: PostgreSQL + Drizzle ORM
- Validation: Zod (`zod/v4`), `drizzle-zod`
- API codegen: Orval (from OpenAPI spec)
- Build: esbuild (CJS bundle)
- Tournament app: React + Vite + Supabase Auth, Postgres, RLS, and Realtime

## Where things live

- `artifacts/boltsmar-hockey-tournament/` — public tournament web app
- `artifacts/boltsmar-hockey-tournament/supabase/draft-rpc.sql` — additive transactional draft RPC and audit-log migration
- `artifacts/boltsmar-hockey-tournament/supabase/SETUP.md` — Supabase setup and first-admin provisioning
- `artifacts/boltsmar-hockey-tournament/src/App.tsx` — routes and tournament UI

## Architecture decisions

- Draft actions are database RPCs so turn order, duplicate prevention, and audit history remain authoritative across devices.
- Admin access is checked by Supabase `is_tournament_admin()` against server-managed JWT App Metadata; the browser cannot grant itself admin access.
- Seed data contains eight generic team seats and the draft configuration, but no invented player records.

## Product

Visitors can review the player pool, live snake-draft board, pick history, and captain-led rosters. Authorized admins can manage player and team records and operate the draft.

## User preferences

_Populate as you build — explicit user instructions worth remembering across sessions._

## Gotchas

- Never put a Supabase service-role key in Vite environment variables or browser code.
- Apply the additive draft RPC migration in Supabase before using draft mutations.

## Pointers

- See the `pnpm-workspace` skill for workspace structure, TypeScript setup, and package details
