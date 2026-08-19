# jbe-30yr examples — security.md § content-security-policy

### §1 — Strict `script-src` via nonces/hashes + `strict-dynamic`; don't pave host-source lists
**Simple — right**
```
Content-Security-Policy: default-src 'self';
  script-src 'nonce-RANDOM_ONE_TIME' 'strict-dynamic' https:;
  style-src 'self' 'nonce-RANDOM_ONE_TIME'; base-uri 'none'; object-src 'none'
```
**Simple — wrong** — violates: "do not pave a long list of host sources into `script-src`"
```
Content-Security-Policy: script-src 'self' https://cdn.example.com
  https://cdn2.example.com https://analytics.example.com https://maps.example.com;
```
Why it fails: every hard-coded host in `script-src` is a standing load-injection surface — if any one of those hosts is ever compromised or the JSONP-style endpoint is abused, it can execute script under the app's origin. The strict-dynamic/nonce model whitelists nothing by domain; only individual scripts carrying the one-time nonce (or scripts the trusted entry already loaded) can run, so a compromised unrelated host cannot load code into the page.
**Complex — right**
```ts
// vite.config.ts — Quotery ui (Vite 8). cspNonce lets index.html templates
// reference a per-response nonce injected by the hosting layer. Compare with
// the current file: ui/vite.config.ts has NO html.cspNonce today.
export default defineConfig({
  // ...
  html: {
    cspNonce: "n%s0meN0nCe__", // placeholder; the hosting layer replaces %s
  },
  plugins: [react(), tailwindcss()],
});
```
```ts
// Middleware that emits a FRESH nonce per response and injects it before the
// browser parses the HTML. Never a static string.
export function cspMiddleware(req: Request): Headers {
  const nonce = crypto.randomBytes(16).toString("base64"); // unpredictable per response
  const csp = [
    "default-src 'self'",
    `script-src 'nonce-${nonce}' 'strict-dynamic'`,
    `style-src 'self' 'nonce-${nonce}'`,
    "base-uri 'none'",
    "object-src 'none'",
  ].join("; ");
  const headers = new Headers();
  headers.set("Content-Security-Policy", csp);
  headers.set("X-Nonce", nonce); // consumed by the HTML templating layer
  return headers;
}
```
**Complex — wrong**
```ts
// Streaming a long allowlist of hosts instead of a nonce. Grows forever and
// relaxes to whatever the ad/analytics vendors need.
const csp = [
  "default-src 'self'",
  "script-src 'self' https://www.googletagmanager.com https://snap.licdn.com https://us-assets.i.posthog.com https://cdn.custom-host.com",
  "style-src 'self' 'unsafe-inline'",
  "base-uri 'self'",
].join("; ");
res.setHeader("Content-Security-Policy", csp);
```
Why it fails: this is exactly the host-source soup §1 forbids. Google Tag's auto-injected loader, the LinkedIn pixel, PostHog, and every future vendor get a permanent execution grant, so the CSP provides only "don't load unknown hosts" defense — it cannot stop any single trusted host from being a script delivery vector, and adding the next tag means editing the header. A nonce + `strict-dynamic` grants execution only to the scripts the page actually trusts at response time.

### §2 — Fresh unpredictable nonce per HTTP response; never hard-code a static nonce
**Simple — right**
```
// Server sets a NEW value every response:
nonce = base64(crypto.randomBytes(24))
Content-Security-Policy: script-src 'nonce-<nonce>' 'strict-dynamic'
```
**Simple — wrong** — violates: "never hard-code a static nonce"
```
Content-Security-Policy: script-src 'nonce-Abc123Static'
```
Why it fails: a nonce is only a capability token if it is unpredictable and rotates per response. `'nonce-Abc123Static'` is a constant that any attacker who has seen the HTML once can reuse — including via an XSS or a compromised third-party script — to run arbitrary code; it is functionally no better than `'unsafe-inline'` with extra steps.
**Complex — right**
```ts
// Quotery landing_page — HTML templating that injects the per-response nonce
// into the module-script tags. The nonce comes from the response middleware,
// never from a build constant.
import { renderToString } from "react-dom/server";

export function renderShell(assets: Record<string, string>, nonce: string): string {
  // <script type="module" src="/assets/entry-<hash>.js" nonce="<nonce>"></script>
  const moduleTag = `<script type="module" src="${assets["main"]}" nonce="${nonce}"></script>`;
  return `<!doctype html>...<div id="root"></div>${moduleTag}</body></html>`;
}

// Each request calls: renderShell(assets, freshNonce)  — the nonce differs
// between users and between reloads.
```
**Complex — wrong**
```ts
// Hard-coding the nonce into the built HTML (or a repo constant) so it is
// identical on every response and every deployment.
export const APP_NONCE = "Q3ny85xN9f4lBq"; // burned into index.html at build time
```
```html
<!-- dist/index.html — the value is baked in, so every visitor gets the same
     token and it is trivially discoverable in the page source. -->
<script nonce="Q3ny85xN9f4lBq" type="module" src="/assets/main-abc123.js"></script>
```
Why it fails: a nonce baked into the distributed HTML never changes, so it is a static capability any reader of the page source can extract and reuse. §2 requires the nonce to be generated unpredictably on every HTTP response — build-time constants and static HTML cannot rotate it, which is the entire point of the mechanism.

### §3 — `base-uri 'none'` and `object-src 'none'`; don't leave base-tag/embed unblocked
**Simple — right**
```
Content-Security-Policy: default-src 'self'; script-src 'nonce-x' 'strict-dynamic';
  base-uri 'none'; object-src 'none'
```
**Simple — wrong** — violates: "do not omit them and leave `document-base-uri` and object injection unblocked"
```
Content-Security-Policy: default-src 'self'; script-src 'self' 'strict-dynamic'
```
Why it fails: with `base-uri` unset the browser honors a `<base href="https://evil.example/">` tag an attacker can inject, which rewrites the base URL for every relative `src`/`href` in the document — turning your `src="/assets/app.js"` into `https://evil.example/assets/app.js` and hijacking script/page loading. Without `object-src 'none'`, `<object data="https://evil.example/exe.swf">` (or a plugin-driven embed) can load and execute unwanted content — a classic clickjacking/2-DIV overlay and legacy-plugin vector.
**Complex — right**
```ts
// Quotery landing_page/render.yaml currently has base-uri 'self' and
// frame-ancestors but omits object-src. A strict form:
const CSP = [
  "default-src 'self'",
  `script-src 'nonce-${nonce}' 'strict-dynamic'`,
  "style-src 'self' 'nonce-${nonce}'",
  "img-src 'self' data: https:",
  "font-src 'self'",
  "connect-src 'self' https://api.quotery.io",
  "base-uri 'none'",      // no <base> rewriting, not even 'self'
  "object-src 'none'",    // no object/embed/applet null payloads
  "frame-ancestors 'none'",
  "form-action 'self'",
].join("; ");
```
**Complex — wrong**
```ts
// Quotery landing_page/render.yaml:69-72 — shipped header that leaves both
// base-tag and object injection unblocked:
`value: "default-src 'self'; script-src 'self' 'unsafe-inline' https://us-assets.i.posthog.com https://snap.licdn.com; style-src 'self' 'unsafe-inline'; img-src 'self' data: https:; font-src 'self'; connect-src 'self' https://api.quotery.io https://us.i.posthog.com https://us-assets.i.posthog.com https://px.ads.linkedin.com; frame-ancestors 'none'; base-uri 'self'; form-action 'self'"`
```
Why it fails: `base-uri 'self'` still allows a same-origin `<base>` swap that can redirect relative resource loads, and — more importantly — there is no `object-src`, so `<object>`/`<embed>`/`<applet>` defaults (the CSP default for object-src is `default-src`, but here default-src 'self' + no explicit block leaves a non-`none` allowance and, per spec, object-src falls back to default-src → `'self'`). §3 requires literal `base-uri 'none'` and `object-src 'none'`; anything short of `'none'` leaves the two abuse channels reachable.

### §4 — Drop `unsafe-inline` from `script-src` once a nonce/hash is present; never both
**Simple — right**
```
Content-Security-Policy: script-src 'nonce-Ax92kf' 'strict-dynamic'
```
**Simple — wrong** — violates: "never leave both `'nonce-...'` and `'unsafe-inline'` in `script-src`"
```
Content-Security-Policy: script-src 'nonce-Ax92kf' 'unsafe-inline' 'strict-dynamic'
```
Why it fails: modern browsers ignore `unsafe-inline` when any nonce or hash is present in `script-src`, so leaving it in is a footgun — it signals to auditors that inline script is permitted, but it is dead weight that can silently flip semantics on older/quirky engines and misleads review tooling. More importantly, the moment a CSP parser variant that honors the later token appears, `unsafe-inline` becomes a live XSS enabler for the very scripts the nonce was meant to guard.
**Complex — right**
```ts
// A single place builds the CSP; 'unsafe-inline' never appears in the
// script-src branch once a nonce is present.
function buildCsp(nonce: string): string {
  return [
    "default-src 'self'",
    `script-src 'nonce-${nonce}' 'strict-dynamic' https: // no unsafe-inline`,
    `style-src 'self' 'nonce-${nonce}'`,
  ].join("; ");
}
```
**Complex — wrong**
```ts
// Quotery landing_page/render.yaml:69-72 ships exactly the forbidden pair:
//   script-src 'self' 'unsafe-inline' https://us-assets.i.posthog.com ...
// There is no nonce today, but if a nonce were added later while 'unsafe-inline'
// stays in the header, the two tokens would coexist and the CSP would be wrong
// per §4.
const header =
  "default-src 'self'; script-src 'nonce-ab12cd' 'unsafe-inline' https://us-assets.i.posthog.com https://snap.licdn.com;";
```
Why it fails: browsers drop `unsafe-inline` the moment a nonce/hash is present, but the header still advertises both to auditors, and any engine path that reads the token list sequentially can select the inline allowance. The safe, reviewable contract is: nonce present ⇒ `unsafe-inline` removed from `script-src`. Quotery's landing header currently relies on `'unsafe-inline'` (no nonce), so moving to nonces (§1/§2) must also delete the `'unsafe-inline'` token.

### §5 — Dev-mode: allow Vite's inline injected scripts via a dev nonce (`html.cspNonce`); don't break dev
**Simple — right**
```
// dev-only CSP that still names a nonce so Vite's injected inline
// HMR bootstrap script is allowed:
Content-Security-Policy: script-src 'nonce-devNonce' 'unsafe-eval' http://localhost:5174 ws://localhost:5174
```
**Simple — wrong** — violates: "do not ship the same production strict CSP to dev and break Vite's inline dev injection"
```
# One header served in ALL environments (prod and dev):
script-src 'nonce-<prod-static>' 'strict-dynamic'
```
Why it fails: Vite's dev server injects an inline module-bootstrap script into the served `index.html` and relies on `'eval'`-style transforms for HMR. If the same strict production CSP (which, lacking `'unsafe-eval'`, and with a build-time nonce that never lands on the dev-injected inline script) is applied during development, the HMR bootstrap is blocked, the page errors, and the team churns on a CSP-related dev outage that is purely environmental.
**Complex — right**
```ts
// Quotery ui/vite.config.ts — add a dev-mode nonce so Vite's injected inline
// scripts are covered by the CSP instead of blocked:
export default defineConfig(() => {
  const isDev = process.env.NODE_ENV !== "production";
  return {
    html: {
      // Vite@8 `html.cspNonce`: every inline <script>/<style> Vite injects in
      // dev and in build output carries this nonce attribute.
      cspNonce: "devModeNonce", // replaced per-env; dev uses its own
    },
    server: {
      ...(isDev
        ? { headers: { "Content-Security-Policy": "script-src 'nonce-devModeNonce' 'unsafe-eval' http://localhost:5174" } }
        : {}),
    },
    plugins: [react(), tailwindcss()],
  };
});
```
**Complex — wrong**
```ts
// ui/vite.config.ts — prod-strict CSP leaked into the dev server, with no
// cspNonce, so Vite's inline HMR bootstrap is not allow-listed:
export default defineConfig({
  html: {}, // NO cspNonce: Vite's dev inline script gets no nonce attribute
  server: {
    // Same strict prod header, served to localhost/dev:
    headers: {
      "Content-Security-Policy":
        "default-src 'self'; script-src 'nonce-<prodStatic>' 'strict-dynamic'; style-src 'self'",
    },
  },
  plugins: [react(), tailwindcss()],
});
```
Why it fails: the dev browser receives a strict CSP listing a prod-only static nonce that the shared `html` config never attaches to Vite's injected inline HMR script. Result: `Refused to execute inline script because it violates the following Content Security Policy directive` on every dev load. §5 wants a dev-mode nonce (and typically `'unsafe-eval'` for HMR) distinct from the production strict policy — development is allowed to be looser than prod, but the config must set `html.cspNonce` so Vite's inline injection is actually covered.

### §6 — Nonce every script/style Vite emits in production HTML templates; don't set a CSP that never lists emitted bundles
**Simple — right**
```html
<!-- Build output: every emitted <script>/<style> is tagged with the nonce -->
<script type="module" nonce="<perResponseNonce>" src="/assets/index-AbC123.js"></script>
<link nonce="<perResponseNonce>" rel="stylesheet" href="/assets/index-BbC456.css" />
```
**Simple — wrong** — violates: "do not set a project-wide CSP that never lists the emitted bundle scripts and blocks them"
```
Content-Security-Policy: script-src 'nonce-DIFFERENT_THING'
```
```html
<!-- emitted without a nonce at all, so the header cannot trust it -->
<script type="module" src="/assets/index-AbC123.js"></script>
```
Why it fails: the CSP nonce and the emitted HTML must match. If the header carries a nonce but the built `<script>`/`<style>` tags do not carry that value (or carry none), the browser refuses the app bundle outright — a blank page in production with a console CSP violation and no obvious cause, since the deployment succeeds.
**Complex — right**
```ts
// Quotery landing_page — HTML has a static module script + inline gtag and
// JSON-LD blocks. With html.cspNonce wired (see §5), Vite emits every bundle
// <script> and <style> carrying the nonce, and the server injects its own
// per-response nonce into the same tags:
const html = renderHtml({
  entryScript: `<script type="module" src="/assets/main-${commitSha}.js" nonce="${nonce}"></script>`,
  entryStyle: `<link rel="stylesheet" href="/assets/main-${commitSha}.css" nonce="${nonce}" />`,
  inlineGtag: `<script nonce="${nonce}">window.dataLayer=[];function gtag(){dataLayer.push(arguments)}gtag("js",new Date());</script>`,
});
// CSP:  script-src 'nonce-<nonce>' 'strict-dynamic'; style-src 'self' 'nonce-<nonce>'
```
**Complex — wrong**
```ts
// Quotery ui/index.html:16-21 — the SPA's single module script tag carries NO
// nonce. If a strict CSP (nonce-based) is enabled at the hosting edge, this is
// the exact "CSP that never lists the emitted bundle script" failure:
//   <script type="module" src="/src/app/main.tsx"></script>
// and landing_page/index.html has static inline gtag + JSON-LD scripts with no
// nonce either (lines ~55-74). A strict header would block all of them, and
// Quotery's own landing CSP instead papers over it with 'unsafe-inline'
// (render.yaml:70).
```
Why it fails: §6 is the contract between the CSP header and the built HTML — every script/style Vite emits (and any static inline scripts) must carry the one-time nonce the header trusts. Quotery's `ui/index.html` static module script and `landing_page/index.html` inline gtag/JSON-LD currently carry no nonce, and the landing header sidesteps the mismatch with `'unsafe-inline'` rather than tagging the emitted tags — which is the exact anti-pattern the rule calls out.
