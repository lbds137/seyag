---
name: railway-ops
description: 'Railway operations via the railway-ops CLI: explicit env on every call, dry run by default, values never printed. Use for Railway deploys, redeploys, restarts, releases and rollbacks; env vars and secrets (set, delete, list, rotate); logs; deploy paths and dev/prod splits; railway.json/toml to IaC before the 2026-12-01 cutoff; healthchecks; token or auth failures; static sites and SPAs, security headers, custom domains and multi-service layout.'
---

# Railway ops

`railway-ops` (on PATH from this plugin) wraps Railway's public GraphQL API and the `railway` CLI's read paths. Every write is a dry run until `--yes`. No verb prints a variable value. `railway-ops --help` is the full reference.

## 1. Token model

- Railway mints **project-scoped tokens per environment**. One token cannot reach both dev and prod, and there is no fallback between them.
- Send it as the `Project-Access-Token` header. `Authorization: Bearer` is for account tokens: a project token sent that way comes back HTTP 200 with a GraphQL "Not Authorized".
- The token lives in a local env var named by the config (default `RAILWAY_PROJECT_TOKEN_<ENV>`). Never set it on a Railway service and never commit it.
- Never name it `RAILWAY_TOKEN` or `RAILWAY_API_TOKEN`. Those are the CLI's own login variables, and pointing them at a project token breaks `railway status`, which id resolution depends on. The config loader refuses both names.

## 2. Traps (each with its fix)

- **`railway redeploy` acts on the LINKED environment** and has no `--environment` flag, so the same keystrokes can bounce prod. Fix: `railway-ops redeploy <env> <service>` (GraphQL with resolved ids).
- **serviceInstanceRedeploy rebuilds the branch HEAD**: a full image build (1-28 min per service measured) that can ship commits a service's watch paths skipped. Fix: `railway-ops redeploy` reuses the live image (deploymentRedeploy with usePreviousImageTag: 14 s measured, no build, same image digest, current variables taken); `--rebuild` when you mean to build.
- **A serverless service's latest deployment reads SLEEPING**, not SUCCESS. The image-reusing redeploy refuses it: wake the service with one request first, or pass `--rebuild`.
- **`railway down` removes the most recent deployment** and now takes `-e`/`--environment` and `-y`. railway-ops has no down verb by design.
- **The CLI can now set variables** (`railway variables --set "K=V" --skip-deploys`) **but cannot delete them or manage shared ones, and it prints values.** Fix: `railway-ops vars delete`, and `vars set --shared` — and railway-ops prints names only, never values.
- **Every variable write triggers implicit deploys.** Fix: `vars set` and `rotate-secret` upsert with `skipDeploys: true`; then redeploy explicitly, in the order you choose.
- **Deploy rate limit** ("Service deployment rate limit exceeded") on bulk writes. Fix: skipDeploys plus one redeploy per service; on a hit, wait a few minutes.
- **`logs --lines` above ~5000 returns ZERO rows**, which looks exactly like "no matching logs". `railway-ops logs` refuses anything over 5000. To reach further back, go by deployment id.
- **Level greps are false-clean.** Railway renders every stdout line as `[INFO]`, whatever the app's level. Grep message text (`failed|error:|err=`), never the level.
- **The `--filter` DSL misses hyphenated tokens** (UUIDs) and quoted phrases. Fix: pull a window and grep locally (`--grep`, a Python regex). railway-ops never passes `--filter`.
- **Past deployments stay readable by id.** A REMOVED deployment still has its logs. Fix: `--deployment <id>`, with the id from `railway deployment list --json`. An empty result means debug the query, not "logs rolled off".
- **"Did X ever log?" is not answered by the current deployment.** The current deployment only says whether X logs NOW. Fix: list deployments back to the day the log line shipped and sweep each by `--deployment <id>` before stating a negative. Scope the result to what you swept ("not in the deployments checked"), never "it never logged".
- **Asking the owner for a runtime fact the CLI can read.** Fix: exhaust `railway-ops logs` (ended deployments included), `railway deployment list` and `railway status --json` first; ask only for what no tool reaches.
- **A filter on the wrong field misses the line.** An error may carry a different id field than the request that caused it. Fix: pull a window and `--grep` locally for every id you hold, not one.
- **`railway domain` has no `--environment` flag** (observed CLI 4.11.2): like `redeploy`, it acts on the LINKED environment. Fix: `railway status` first, `railway environment <target>`, then restore the link you found.
- **`railway run -s SVC -e ENV CMD` runs a LOCAL command with that service's variables** — the way a local script gets a secret at run time without the value on argv or in a file you wrote (the command itself must still never print or persist it). Always pass `-e`: it defaults to the linked environment. Never run a dev-mode or schema-generating migration (one that diffs and writes migrations) against a remote environment this way.
- **Override blindness.** A service list can't tell an inherited shared value from an override, so rotate-secret redeploys an overriding service, which keeps its own value.
- **Railway's MCP connector.** `set-variables` puts values in the transcript: never use it for a secret. Every tool defaults to production when `environmentId` is missing: always pass it. `list-variables` and `describe-service` return names only (audit-safe). `set-variables` without `serviceId` writes a shared variable.

## 3. Deploy path and service layout

- `railway up [-s SVC] [-e ENV] [PATH]` uploads and deploys the working directory. The GitHub integration deploys pushes, mapped branch-to-environment; per-service `watchPatterns` gate the rebuild — a push touching none of a service's watched paths SKIPS that service's deployment.
- `railway deployment list --json -s SVC -e ENV [--limit N]` gives deployment ids, statuses, branch and commit. It is the id source for `railway-ops logs --deployment <id>` — the dashboard is no longer needed.
- `railway status --json` exposes each service's full `serviceManifest` (builder, dockerfilePath, watchPatterns, healthcheckPath, preDeployCommand, restartPolicyType, numReplicas, cronSchedule). Read it before touching a service.
- Config as Code is deprecated: existing `railway.json`/`railway.toml` stop being read at the hard cutoff **2026-12-01** (services already using them only; new services cannot opt in). Deleting the file before its settings live in IaC drops them on the next deploy. The replacement is IaC `.railway/railway.ts` via `railway config init|pull|plan|apply|migrate` — `plan` redacts values, `apply --yes` needs `--confirm-destructive` for deletes, and `preserve()` keeps secrets out of source. The installed CLI may lack `config` entirely (4.11.2 does): probe `railway config --help` before promising IaC and upgrade the CLI first.

## 4. Dev/prod split

- Two environments is the working default: `development`/`production`, short names in `.railway-ops.json`, `prod` protected. One project-scoped token per environment, one env-var name per token — a token cannot see the other environment.
- Secrets every service needs live in the shared tier, so `rotate-secret` redeploys every carrier at once. Per-service overrides only for genuine divergence — an override keeps its own value through a rotation.
- Deploy mapping comes from the GitHub integration; `railway up -e <env>` overrides it for a manual deploy. PRs deploy NOWHERE unless PR environments are enabled — a project setting, so check it before promising a reviewer a preview.
- Promotion between environments is a dashboard operation, not a CLI verb (none in 4.11.2).
- Treat the two environments as separate variable sets, not copies. After a config change compare NAMES (`vars list` both sides), never values.

## 5. Safe sequences

Read the dry-run plan first, every time. A dry run needs no token except `rotate-secret`, so the plan can be read before the token is exported. On a protected env, `--yes` alone is refused and needs `--confirm-protected <env>` too. A human reads the plan before that flag is typed.

**Set:**
```bash
railway-ops vars set dev --shared NEWKEY --from-env SRC_VALUE          # plan only
railway-ops vars set dev --shared NEWKEY --from-env SRC_VALUE --yes    # upsert, skipDeploys
railway-ops redeploy dev api --yes                                     # each service it printed
```
The value comes from an env var or `--from-stdin`, never argv. argv shows up in the process table and in shell history.

**Delete:**
```bash
railway-ops vars delete dev --service api OLD_KEY
railway-ops vars delete dev --service api OLD_KEY --yes
```
`VariableDelete` has no skipDeploys. One observation (a service-scoped delete, 2026-11) triggered no deploy within 90 s; still check the dashboard, and redeploy explicitly when the running containers must drop the value.

**Restart:**
```bash
railway-ops redeploy dev api --yes
railway-ops redeploy prod api --yes --confirm-protected prod
railway-ops redeploy dev api --rebuild --yes                # build the branch HEAD instead
```
It refuses unless the service's latest deployment is SUCCESS; nothing changes on a refusal.

**Rotate** (an existing shared variable only; it never creates one):
```bash
railway-ops rotate-secret dev ROT_KEY          # plan: the services that carry the name
railway-ops rotate-secret dev ROT_KEY --yes    # generate, upsert shared, redeploy each
```
It refuses when no service carries the name. It also refuses, before writing anything, when any carrier's latest deployment is not SUCCESS, and redeploys by reusing each live image. If a redeploy fails, the output names what succeeded. **Do not re-run it**: that mints a third value and widens the split; redeploy the lagging services with `railway-ops redeploy`. A verifier that accepts one value at a time still has a mismatch window during the redeploys; dual-accept staging is project-specific.

## 6. Which verb

| Need | Verb |
|---|---|
| ids for a dashboard or API call | `ids <env> [--service S]` |
| deployment status and ids | `railway deployment list --json -s S -e E` (native CLI) |
| which variables exist at a scope | `vars list <env> --service S` or `--shared` |
| set one value | `vars set` (then `redeploy`) |
| remove one variable | `vars delete` |
| restart a service (same image) | `redeploy <env> <service>` |
| build and deploy the branch HEAD | `redeploy <env> <service> --rebuild` |
| rotate a shared secret | `rotate-secret <env> NAME` |
| incident dig | `logs <env> [<service>] --lines N --grep RE [--deployment ID]` |
| cross-service trace of one request | `logs <env> --grep <request-id>` (no service: sweeps the config's `services`) |
| run a local script with a service's variables | `railway run -s S -e E CMD` (native CLI) |

`logs` with no service sweeps the config's `services`; any failed window makes the exit non-zero.

## 7. Setting up a project

Commit a `.railway-ops.json` at the repo root. It holds no secrets: only names. railway-ops searches for it upward from the cwd to the git root, or takes `--config FILE`.

```json
{
  "envs": {"dev": "development", "prod": "production"},
  "protected": ["prod"],
  "token_env": {"dev": "MYAPP_RAILWAY_TOKEN_DEV", "prod": "MYAPP_RAILWAY_TOKEN_PROD"},
  "services": ["api", "worker"]
}
```

- `envs` maps a short name to the Railway environment name and is required. `protected` defaults to `["prod"]`; each entry must be an `envs` key, and any alias with the same Railway name is protected too. **`"protected": []` unprotects every env.** `token_env` defaults to `RAILWAY_PROJECT_TOKEN_<SHORT>`, one distinct variable per env. `services` is the default list for `logs`. Unknown keys are refused: a typo could unprotect an env.
- Ids resolve by name from `railway status --json`, so link the checkout to the project once with the CLI. Mint one project token per environment (dashboard: Project Settings, Tokens) and export each under its configured name.

## 8. Ops edges

- Healthchecks run at deploy time only — a 300 s default window, PORT-bound (probe host `healthcheck.railway.app`). No `healthcheckPath` means a deployment that merely boots counts as healthy: set one on every user-facing service.
- A pre-deploy command has no default timeout, runs in a separate container and has no volume attached. Run migrations there — before traffic, never in the boot path.
- Volume-backed services take brief downtime on redeploy. `railway volume list` shows mounts and usage; `volume delete` is destructive.
- Alerting/webhooks and usage/cost are dashboard-side: no CLI verb reads or sets them.
- Any recommendation that changes hosting posture (keep-warm, serverless on/off, replicas, timeouts that hold instances alive) states its hosting-cost impact next to the technical reason; prefer the cost-neutral option unless the owner opts into spend.
- Keep Σ connection-pool max across every service process and replica under the Postgres `max_connections`, with headroom for migrations and operator sessions (read it: `SHOW max_connections;`). With PgBouncer, `DEFAULT_POOL_SIZE` × PgBouncer replicas (plus any client that bypasses the pooler) must fit the same limit (docs: databases/postgresql-pgbouncer#scaling-pgbouncer).
- Ops tooling that writes to a live environment (variables, redeploys, migrations) ships only after an end-to-end exercise in dev with the effect observed in the service logs. Unit tests verify the code, not the deployment.

## 9. Release flow

- Each environment auto-deploys from its mapped branch (§4): merging to the production branch IS the prod deploy; there is no separate deploy step.
- **On a GitHub push every service deploys independently**, even when one push triggers several (docs: deployments/deployment-actions#when-ordering-does-not-apply). Reference-variable startup ordering applies to deploys that bring services up together (e.g. template deploys), not to push deploys. So a migration in one service's pre-deploy command (§8) does not hold back the others.
- **Migrate BEFORE merging a release** when the new code needs the new schema: migrating after leaves new code on the old schema for the deploy window. Additive changes (new column/table the old code ignores) are safe to apply early (mind DDL that locks or rewrites a busy table). Destructive ones (drop, rename, tighten a constraint) break the still-live old code: quiesce traffic first, or split into expand → deploy → contract releases. A pure data reshape the OLD code still reads must run AFTER the deploy lands; mark such migrations so tooling refuses to premigrate them.
- **A quiesce gate must be read back ON before the destructive step. Then drain in-flight requests and queued jobs: a stored flag is not proof every worker saw it.** A gate that fails open (a cache or flag-store error lets traffic through) is right for normal running and wrong here. Keep the flag in a data store, not a Railway variable: a variable write redeploys (§2).
- Run the migration tool from a checkout of the commit being deployed: most tools read the local migrations folder.
- In a dev environment that auto-deploys every push, apply pending migrations right after the push; a missed one shows up later as constraint errors at runtime.
- After a deploy, check the live commit per affected service, curl the health endpoint, run one representative request through the public URL and read the boot logs; a SUCCESS status alone means the healthcheck passed (§8), and without a `healthcheckPath` it means only that the process booted.

### What a dev deploy proves

A dev environment with no organic traffic has, in the common case, executed a change zero times beyond boot.

| A green dev deploy proves | It does NOT prove |
|---|---|
| the build compiles and ships | any request-path behaviour |
| services boot without crash-looping | failure paths, fallbacks, retries |
| boot-time wiring runs (config parses, pools build, jobs register) | that scheduled jobs execute correctly |
| | anything involving real input, load or concurrency |

Never cite "soaked in dev" as release-safety evidence. When a failure path needs pre-prod runtime proof, run an explicit dev test session that drives it.

### Rollback

- Code: revert the commit on the deploy branch and push; auto-deploy ships the revert. Or roll back to a previous deployment from its menu in the dashboard (docs: deployments/deployment-actions#rollback; the public API has it too).
- **Neither rolls back the schema.** Migrations run forward only, whether applied before the merge or in a pre-deploy command, so a code rollback onto a schema the old code cannot read needs its own down-migration or a forward fix.

## 10. Several services in one project

- Isolated monorepo: set each service's **root directory**; Railway pulls only that directory (docs: deployments/monorepo#deploying-an-isolated-monorepo). That excludes shared packages and a root lockfile: a service that needs them is a shared-monorepo service. Shared monorepo (one root, shared packages): give each service its own build and start command (#deploying-a-shared-monorepo).
- Set **watch paths** per service (e.g. `/packages/api/**`) so one service's change does not rebuild the rest; with watch paths set, an empty commit triggers no redeploy (§3 for the skip side).
- Service to service: `<service>.railway.internal` over private networking, inside one project AND one environment only; it bypasses the edge. Environments created after 2025-10-16 resolve to IPv4 and IPv6; older ones to IPv6 only, so a server reached over the private network there must accept IPv6. The private URL needs an explicit port: `http://${{api.RAILWAY_PRIVATE_DOMAIN}}:${{api.PORT}}` (docs: networking/domains/working-with-domains#using-reference-variables).
- **Private networking is runtime only**, not available during the build (docs: networking/private-networking/how-it-works#build-vs-runtime): nothing in a build step can reach the database over `railway.internal`.
- Browser code cannot use private domains; a frontend calls the API's public domain. `RAILWAY_PUBLIC_DOMAIN` is a bare hostname: prefix `https://` before using it as a URL or a CORS origin (docs: platform/best-practices#use-reference-variables-where-applicable). Wire the API's allowed origin from the frontend's domain variable, per environment, never a hard-coded host. An SPA's API URL is usually embedded at build time: changing that variable needs `railway-ops redeploy <env> <service> --rebuild`, not the image-reusing redeploy.

## 11. Static sites and SPAs

- **Railpack (Railway's builder) serves static output with Caddy and a default Caddyfile** (railpack.com/languages/node § Static Sites; railpack.com/languages/staticfile). Node SPAs are detected by framework (Vite, Astro static output, Next.js `output: 'export'`, CRA, Angular, React Router with `ssr: false`, Expo Web); force SPA mode with `RAILPACK_SPA_OUTPUT_DIR` (default `dist`), opt out with `RAILPACK_NO_SPA=1` or a custom start command. A plain static site is detected by a root `Staticfile`, a root `index.html`, a `public` dir, or `RAILPACK_STATIC_FILE_ROOT`. Whatever serves it binds `0.0.0.0` on the injected `PORT` (docs: networking/troubleshooting/application-failed-to-respond).
- **An SPA needs a history fallback** (unknown paths → `index.html`). It is the `Staticfile` key `index_fallback`: default `false` for a plain static site, set it `true` for an SPA; Node SPA deploys honour it when set (railpack.com/languages/staticfile, /languages/node). The template's fallback is `try_files {path} {path}.html {path}/index.html /index.html` (railpack repo, core/providers/*/Caddyfile.template), so a missing asset gets `index.html` with status 200, not a 404 (read from the template, not runtime-tested). Treat that as a bug to prevent: a stale bundle URL then fails as an HTML-parse error in the browser, not a 404 in the logs. In your own Caddyfile, serve the asset prefix (e.g. `/assets/*`) with `file_server` and no fallback, and the rest through `try_files`; test `/`, a deep route and a deliberately missing asset (expect 404).
- **Override the server config with a `Caddyfile` at the project root** (both Railpack pages). The default templates fill the root dir and fallback from build variables, so your own file hard-codes the root and the `try_files` line (inferred from the templates).
- **CDN:** per service, applies to all its domains, needs a public domain (docs: networking/cdn#enable-cdn-caching). Caching follows the `Cache-Control` the service sends — there is no per-path setting in the dashboard; static assets are cached by default by Content-Type; `no-store`/`private` are never cached; only GET/HEAD. Purge is whole-service (`railway cdn purge html|all`, or `railway cdn update --purge-on-deploy html`), no per-URL purge. Send long `max-age` + `immutable` only for content-hashed assets and a short or revalidating policy for `index.html`, or a deploy keeps serving the old shell. The `cdn` subcommand is absent from CLI 4.11.2 (observed): probe `railway cdn --help` and upgrade first, as with `config`.
- Check a hit with two requests for one asset: the second returns `x-cache: HIT`.

## 12. Response security headers

- **Security headers come from the serving process, not the edge.** Edge rules can allow, block, challenge, redirect or set cache TTL; none sets a response header (docs: networking/edge-rules), and no dashboard header setting turned up in the docs. One observed edge response (2026-11, the edge's own 404) carried only `server`, `x-railway-request-id`, `x-railway-edge`, `x-railway-fallback` and `cache-control`: no HSTS, no CSP. No doc support was found for a host-specific `_headers` file (another platform's convention); do not rely on one.
- **Railpack's default Caddyfiles differ** (railpack repo, core/providers/*/Caddyfile.template): the Node/SPA one sets only `X-Content-Type-Options: nosniff` and strips `Server`; the Staticfile one adds `Referrer-Policy`, `X-XSS-Protection` and a permissive `Content-Security-Policy` (`'unsafe-inline'`, `https: *`). Neither sets HSTS or frame-ancestors. For a real CSP, HSTS and the rest, ship your own root `Caddyfile` with a `header { … }` block (§11), or set them in the app's middleware for a server-rendered service.
- The edge redirects HTTP to HTTPS and sends `X-Forwarded-Proto: https` upstream (docs: networking/troubleshooting/ssl, networking/public-networking/specs-and-limits); an app behind it trusts that header from the proxy hop only (its framework's trusted-proxy setting), not from any client, to build https URLs and set Secure cookies.
- Verify on the deployed URL, not locally: `curl -sI https://<domain>/` and a deep SPA route, since a fallback route can be served by a different handler than `/`. With the CDN on, check a second (cached) response as well.
- Ship a new CSP as `Content-Security-Policy-Report-Only` first, read the violations, then enforce.

## 13. Custom domains and DNS

- `railway domain <name> -s <service>` (or the dashboard) returns two records: a **CNAME** that routes and a **TXT** that proves ownership. Both are required: without the TXT the domain returns 404 even after the CNAME resolves (docs: networking/domains/working-with-domains#custom-domains). Mind the linked-environment trap (§2).
- Root (apex) domain: needs a DNS host with CNAME flattening or ALIAS records (#adding-a-root-domain). A wildcard domain gets two CNAMEs and one TXT.
- Certificates come from Let's Encrypt. A CAA record that does not allow Let's Encrypt blocks issuance. Let's Encrypt allows 5 duplicate certificates per domain per week and then blocks for 7 days: never delete and re-add a domain to "retry" (docs: networking/troubleshooting/ssl).
- **Cloudflare:** SSL/TLS mode **Full, not Full (Strict)**; Flexible loops on Railway's HTTP→HTTPS redirect (ERR_TOO_MANY_REDIRECTS). A certificate stuck validating behind the orange cloud: proxy off (grey), let Railway issue, proxy back on.
- The domain's target port must match the port the app listens on; `railway domain ... -p <port>` sets it.
- Plan limits: custom domains need a paid plan; Pro is limited to 20 domains per service by default.
