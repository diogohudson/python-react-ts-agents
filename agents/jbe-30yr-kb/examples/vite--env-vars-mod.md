# jbe-30yr examples — vite.md § env-vars-mod

### §1 — Prefix every env var you want in client code with `VITE_` (default envPrefix) so it is statically exposed via `import.meta.env` after bundling; never expect an unprefixed variable to appear in import.meta.env.
**Simple — right**
```
import.meta.env.VITE_API_BASE_URL
```
**Simple — wrong** — violates: "never expect an unprefixed variable to appear in import.meta.env"
```
import.meta.env.API_BASE_URL
```
Why it fails: Vite's default `envPrefix` is `VITE_`. Only variables matching that prefix are statically inlined into the bundle and surfaced on `import.meta.env`. An unprefixed `API_BASE_URL` will be `undefined` in the client bundle — Vite strips it at build/transform time, so the code silently degrades to a fallback or throws.
**Complex — right**
```ts
// ui/src/features/insights/api.ts:374
const API_BASE = import.meta.env.VITE_API_BASE_URL ?? "http://localhost:8000";
```
**Complex — wrong**
```ts
// a value that needs to reach the client but is written without the prefix
const API_BASE = import.meta.env.API_BASE_URL ?? "http://localhost:8000";
```
Why it fails: `API_BASE_URL` is never on `import.meta.env` because it lacks the `VITE_` prefix. In production the browser bundle ships with the `http://localhost:8000` fallback hard-coded — every API call hits localhost instead of the deployed backend, and there is no bundle-time error to catch it. The real Quotery code correctly prefixes `VITE_API_BASE_URL` (`ui/src/features/insights/api.ts:374`) so the env reaches the client.

### §2 — Never put secrets (API keys, tokens) in VITE_* variables — they are inlined into the shipped bundle; serve secrets from a backend or serverless edge function; never ship a real API key as VITE_API_KEY.
**Simple — right**
```
# .env.template — placeholder only, real value injected server-side
VITE_GOOGLE_CLIENT_ID=
```
**Simple — wrong** — violates: "never ship a real API key as VITE_API_KEY"
```
VITE_STRIPE_SECRET_KEY=sk_live_51AbCdEfGh1234...
```
Why it fails: `VITE_STRIPE_SECRET_KEY` is inlined verbatim into the JS bundle. Anyone who views source / downloads the bundle can read the live Stripe secret and issue charges or refunds on the merchant's account. A secret key must live only on the backend (or a serverless edge function) and be called over the API, never shipped to the browser.
**Complex — right**
```ts
// public SSO clientId is safe because it is a public OAuth client identifier.
// The token exchange happens server-side, so no secret reaches the bundle.
// ui/src/app/main.tsx:9
const clientId = import.meta.env.VITE_GOOGLE_CLIENT_ID as string;
```
**Complex — wrong**
```ts
// a private key inlined into the client bundle
fetch("/api/v1/init", { headers: { "x-api-key": import.meta.env.VITE_STRIPE_SECRET_KEY } });
```
Why it fails: Even though the key is only sent in a request header, it is statically inlined into the bundle by Vite, so `grep` on the deployed JS recovers the raw secret. The correct shape (Quotery) keeps only public identifiers like the Google OAuth client id (`VITE_GOOGLE_CLIENT_ID`, an OAuth public client id) client-side; any truly secret credential is served and validated by the API, whose session factory is the only holder of real keys.

### §3 — Read env as strings and coerce types yourself, since import.meta.env values are always strings even if the .env file wrote a number or boolean; never use a VITE_ number/boolean directly in arithmetic/conditionals without converting.
**Simple — right**
```
Number(import.meta.env.VITE_MAX_RETRIES ?? 3)
```
**Simple — wrong** — violates: "never use a VITE_ number/boolean directly in arithmetic/conditionals without converting"
```
import.meta.env.VITE_MAX_RETRIES + 1
```
Why it fails: `.env` is parsed as text, so `VITE_MAX_RETRIES=3` arrives as the string `"3"`. `"3" + 1` is string concatenation → `"31"`, not `4`. Any arithmetic or truthiness assumption silently misbehaves; you must coerce with `Number(...)` / `=== "true"`.
**Complex — right**
```ts
// ui/src/app/portal/isPortalHost.ts:13-22 — env values are strings, so they are
// split/trimmed and filtered, never trusted as a native set or array.
function envPortalHosts(): Set<string> {
  const raw = import.meta.env.VITE_PORTAL_HOSTS as string | undefined;
  if (!raw) return new Set();
  return new Set(
    raw
      .split(",")
      .map((h) => h.trim())
      .filter(Boolean),
  );
}
```
**Complex — wrong**
```ts
const PORTAL_ENABLED = import.meta.env.VITE_PORTAL_ENABLED; // ".env" wrote VITE_PORTAL_ENABLED=false
if (PORTAL_ENABLED) { renderPortal(); } // "false" is a truthy string!
```
Why it fails: `VITE_PORTAL_ENABLED=false` arrives as the string `"false"`, and any non-empty string is truthy, so the branch always runs. The real Quotery code bypasses this whole class of bug by treating `VITE_PORTAL_HOSTS` as a comma-split string (`isPortalHost.ts:16-21`) and not as a boolean or array. A numeric/boolean flag needs explicit coercion (e.g. `PORTAL_ENABLED === "true"`).

### §4 — Layer .env files for precedence (already-present process env wins, then .env.[mode]/[mode].local, then .env/.env.local) and gitignore the *.local ones that may carry secrets; never check .env.local into git or rely on it overriding a mode file or existing process env.
**Simple — right**
```
# .gitignore
**/.env
!**/.env.template
```
**Simple — wrong** — violates: "never check .env.local into git"
```
# .gitignore — .env.local is NOT ignored, so it gets committed
```
```
git add -A  # .env.local with a real key sneaks into the commit
```
Why it fails: `.env.local` carries developer-local (and often secret) values. If it is not gitignored it lands in the repository history and leaks to every collaborator and to CI. Quotery ignores `**/.env` and whitelists only the template (`ui/.gitignore:29-30`).
**Complex — right**
```ts
// Per-environment values live in checked-in .env.template and mode-specific
// .env.production, while developer secrets stay in gitignored .env.local.
```
```bash
# deploy injects the real value as process env (highest precedence).
# Vite: process env wins, then .env.production, then .env / .env.local.
VITE_API_BASE_URL=https://api.quotery.io
```
**Complex — wrong**
```ts
// .env.local checked in with a value meant to override production
// .env.production — but precedence does NOT work that way.
```
```bash
# ui/.env.local committed with VITE_API_BASE_URL=http://localhost:8900
# When built with --mode production, Vite still loads .env.production AND
# .env.production.local; it does not let the committed .env.local win over a
# mode file. The override promised by the committed file silently never applies.
```
Why it fails: Two independent failures. (1) Committing `.env.local` puts developer-only (or secret) values into git. (2) Even if committed, `.env.local` does NOT win over `.env.production` in a production build — mode files and process env take higher precedence, so the "override" is a no-op while creating a false sense of control. Quotery solves this by injecting the real host as process env at deploy time and keeping the checked-in template placeholder-free of values.

### §5 — Restart the dev server after editing any .env* file, since env changes are not hot-reloaded into a running Vite process; never edit .env and expect import.meta.env to update without a restart.
**Simple — right**
```
# edit ui/.env.template, then:
npm run dev   # fresh process reads the new env
```
**Simple — wrong** — violates: "never edit .env and expect import.meta.env to update without a restart"
```
# edit ui/.env, then keep the already-running `npm run dev` process alive
# and expect import.meta.env.VITE_API_BASE_URL to pick up the change
```
Why it fails: Vite reads env at server startup and inline-replaces `import.meta.env` at transform time. Editing a `.env*` file does not trigger a full restart, so the running process (and already-cached module transforms) still see the old value — the change appears to "do nothing" and you debug a stale value.
**Complex — right**
```ts
// ui/src/app/providers/query-provider.tsx:96-97 — build-time values baked in.
// When VITE_BUILD_ID / VITE_APP_VERSION change, the UI container must be
// rebuilt/re-started so the new value is captured.
const buildId = import.meta.env.VITE_BUILD_ID as string | undefined;
const appVersion = import.meta.env.VITE_APP_VERSION as string | undefined;
```
**Complex — wrong**
```bash
# Bump VITE_BUILD_ID in ui/.env.template while the ui dev container is still
# running (it runs `sleep infinity`, no dev server, no restart trigger), then
# check the running bundle and find the OLD build id still reported.
```
Why it fails: `import.meta.env.VITE_BUILD_ID` is resolved against the env captured when the process/bundle was built. The Quotery UI container is a `sleep infinity` session container (`CLAUDE.md`) — editing `.env` does not restart it, so `VITE_BUILD_ID`/`VITE_APP_VERSION` (`query-provider.tsx:96-97`) stay stale until a fresh build/start. The rule is a hard restart, not an edit-and-hope.

### §6 — Choose deployment config with mode via `vite build --mode <name>`, which loads .env.<name> and sets import.meta.env.MODE to the flag, while PROD still tracks NODE_ENV; never confuse mode with NODE_ENV.
**Simple — right**
```
vite build --mode staging     # loads .env.staging, import.meta.env.MODE === "staging"
```
**Simple — wrong** — violates: "never confuse mode with NODE_ENV"
```
# expecting `vite build --mode staging` to flip NODE_ENV / import.meta.env.PROD
# like a production build — it does not
```
Why it fails: `--mode` only controls which `.env.<mode>` file is loaded and what `import.meta.env.MODE` reads. `import.meta.env.PROD` is derived from `NODE_ENV`, which Vite sets to `"production"` for the build regardless of the `--mode` flag. A `--mode staging` build still reports `PROD === true`, and treating "mode" and "production" as synonyms gives the wrong branch.
**Complex — right**
```ts
// ui/src/app/providers/posthog-provider.tsx:12 — gate analytics on the
// NODE_ENV-derived flag (PROD), not on the --mode choice.
const IS_PROD = import.meta.env.PROD;
// ... enable PostHog only when IS_PROD, regardless of staging/preview mode.
```
**Complex — wrong**
```ts
const useAnalytics = import.meta.env.MODE === "production"; // --mode staging build
```
Why it fails: In the real PostHog provider, `IS_PROD` comes from `import.meta.env.PROD` (`posthog-provider.tsx:12`), which follows `NODE_ENV`. Gate the *environment kind* on `PROD`, and use `MODE` only to pick which `.env.<mode>` file loaded — not as a synonym for "is production."

### §7 — Swap per-build public values by referencing them in index.html as `%VITE_SOME_KEY%` / `%MODE%`, which Vite replaces at transform time (unset names are left untouched); never hard-code a public constant in HTML that then disagrees with its import.meta.env counterpart after a --mode switch.
**Simple — right**
```html
<meta property="og:site_name" content="%VITE_PORTAL_SITE_NAME%" />
```
**Simple — wrong** — violates: "never hard-code a public constant in HTML that then disagrees with its import.meta.env counterpart"
```html
<meta property="og:site_name" content="Quotery" />
```
Why it fails: The hard-coded HTML value is fixed at authoring time. After a `--mode` switch the same public value in `import.meta.env` changes, but the HTML constant does not, so the two sources of truth drift apart. `%VITE_KEY%` is replaced by Vite at transform time from the loaded env, keeping HTML and `import.meta.env` consistent per build.
**Complex — right**
```html
<!-- Vite replaces %VITE_PORTAL_HOSTS% / %MODE% at transform time, so a
     --mode staging build injects the staging host into the static shell. -->
<meta name="application-name" content="%VITE_PORTAL_HOSTS%" />
<meta name="description" content="Deployed with mode %MODE%" />
```
```ts
// Same run reads the same env on the JS side — one source of truth per build.
const mode = import.meta.env.MODE; // matches what index.html got from %MODE%
```
**Complex — wrong**
```html
<!-- Hard-coded constant in index.html that ignores the running environment -->
<meta name="description" content="Quotery — supplier quoting platform" />
```
```ts
// ...while the app reads VITE_PORTAL_HOSTS for the same concept
const hosts = import.meta.env.VITE_PORTAL_HOSTS;
```
Why it fails: Quotery's portal host resolution relies on `import.meta.env.VITE_PORTAL_HOSTS` (`isPortalHost.ts:14`) to decide portal vs supplier hosting per environment. A static string baked into `index.html` cannot reflect that per-`--mode` decision: in a staging build the HTML still asserts a value that disagrees with the JS-side `VITE_PORTAL_HOSTS`. The fix is the `%VITE_SOME_KEY%` / `%MODE%` transform so both HTML and JS read the same env for the same build.
