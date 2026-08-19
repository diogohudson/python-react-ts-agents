# jbe-30yr examples — security.md § secrets-and-tokens

Real-code anchors: `ui/src/app/main.tsx:9` (`VITE_GOOGLE_CLIENT_ID`), `ui/src/app/providers/posthog-provider.tsx:10-11` (`VITE_POSTHOG_KEY` / `VITE_POSTHOG_HOST`), `ui/src/shared/api/client.ts:8-11` (`withCredentials: true` + `/api/auth/refresh/`), `ui/src/features/client-portal/api.ts:21-24`, `ui/src/shared/theme/cookie.ts:66-76` (`SameSite=Lax` + `Secure`).

### §1 — Never put secrets in `VITE_`-prefixed env vars, since Vite bundles their values into the client bundle; never store API keys or DB credentials in `VITE_API_KEY` assuming they stay server-side.

**Simple — right**
```ts
// The PostHog write key is a PUBLIC identifier — it is safe because a client
// that identifies you in analytics is not a credential.
const POSTHOG_KEY = import.meta.env.VITE_POSTHOG_KEY as string | undefined
posthog.init(POSTHOG_KEY!, { api_host: import.meta.env.VITE_POSTHOG_HOST })
```
**Simple — wrong** — violates: "never store API keys or DB credentials in `VITE_API_KEY`"
```ts
const STRIPE_SECRET = import.meta.env.VITE_STRIPE_SECRET_KEY
const DB_PASSWORD = import.meta.env.VITE_DB_PASSWORD
```
Why it fails: Vite statically inlines every `import.meta.env.VITE_*` reference into the shipped `.js` bundle at build time. `STRIPE_SECRET` and `DB_PASSWORD` become plaintext constants any visitor can read from the devtools network panel or the compiled source map — the whole premise "they stay server-side" is false the moment the value is present in `import.meta.env.VITE_*`. §1 exists precisely because there is no `server-side` for a `VITE_` var.

**Complex — right**
```tsx
// ui/src/app/providers/posthog-provider.tsx:10-11 + :19
const POSTHOG_KEY = import.meta.env.VITE_POSTHOG_KEY as string | undefined
const POSTHOG_HOST = (import.meta.env.VITE_POSTHOG_HOST as string | undefined) || "https://app.posthog.com"
const IS_PROD = import.meta.env.PROD
const READY = !!(POSTHOG_KEY && IS_PROD)

export function PostHogProvider({ children }: { children: ReactNode }) {
  useEffect(() => {
    if (!READY) return
    posthog.init(POSTHOG_KEY!, { api_host: POSTHOG_HOST, capture_pageview: true })
  }, [])
  return <>{children}</>
}
```
Only genuinely-public identifiers (OAuth client ID `main.tsx:9`, PostHog write key) may ride in `VITE_*`. Any value that grants data access when exfiltrated — a Stripe secret, a Finix API key, the DB password, the Django `SECRET_KEY` — must live in the API/Django env, never in `ui/.env`.

**Complex — wrong**
```tsx
// A teammate in a hurry "to get the AR webhook working":
const FINIX_SECRET = import.meta.env.VITE_FINIX_API_SECRET as string
export function useFinixPayout() {
  return useMutation({
    mutationFn: () =>
      fetch("https://finix.example/create-disbursement", {
        headers: { "finix-secret": FINIX_SECRET },
      }),
  })
}
```
Why it fails: `VITE_FINIX_API_SECRET` is compiled into the client bundle and a secret capable of moving money is now readable by every logged-in page visitor. The Finix call also goes straight from the SPA to Finix's API, so the secret is both exposed in the bundle and used directly from browser code. §1's rule is broken at the point the secret is placed in a `VITE_` var.

### §2 — Keep non-`VITE_` secrets in server-side env only, and proxy secret-touching calls through a backend or serverless/edge function; never call an external authenticated API directly from the SPA using a bundled secret.

**Simple — right**
```ts
// The secret lives in Django's env (settings.SECRETS) and only the API can
// read it. The SPA posts a business object; the backend injects the credential.
await api.post("/api/integrations/spruce/export", payload)
```
**Simple — wrong** — violates: "never call an external authenticated API directly from the SPA using a bundled secret"
```ts
await fetch("https://spruce.example/export", { headers: { Authorization: `Bearer ${import.meta.env.VITE_SPRUCE_TOKEN}` } })
```
Why it fails: the SPA reaches the third-party API itself and substitutes a bundled `VITE_` token for server-side handling. The token is public in the bundle, and the call side-steps whatever scoping/audit the backend imposes. §2 requires the secret-bearing hop to live server-side so the credential is never in browser context.

**Complex — right**
```tsx
// ui/src/shared/api/client.ts:8-11 — the browser client talks ONLY to the
// origin backend over authenticated cookies, never to a vendor with a secret.
const api = axios.create({ baseURL: import.meta.env.VITE_API_BASE_URL, withCredentials: true })

// ui/src/features/quotes/components/IntegrationsTab.tsx:33 — the SPA asks the
// backend to render the vendor export; the backend holds the vendor credential.
const base = import.meta.env.VITE_API_BASE_URL ?? ""
const spreadsheetUrl = `${base}/api/quotes/${quoteId}/documents/spruce.csv`
const link = await api.post("/api/integrations/spruce/export", { quote_id: quote.id })
```
Secret-touching work (Finix disbursements, Stripe charges, Spruce exports) is dispatched to `/api/*` with `withCredentials: true`; the Django tier authorizes the user and uses its own server-side secrets. The SPA never sees or transports a credential.

**Complex — wrong**
```tsx
async function chargeClient(amountUsd: number) {
  // Calls the stripe backend proxy? No — hits Stripe DIRECTLY with a key
  // compiled into the client bundle.
  const res = await fetch("https://api.stripe.com/v1/charges", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${import.meta.env.VITE_STRIPE_SECRET_API_KEY}`,
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: new URLSearchParams({ amount: String(amountUsd), currency: "usd" }),
  })
  return res.json()
}
```
Why it fails: an account-changing Stripe call is made straight from the SPA using `VITE_STRIPE_SECRET_API_KEY`, so the secret is bundled and the charge path bypasses the API's authn/authz checks. §2 is violated twice: the secret is in a `VITE_` var and an authenticated external API is called directly from browser code.

### §3 — Store authenticated session/token data in `httpOnly` `Secure` `SameSite` cookies rather than `localStorage`; never persist JWTs in `localStorage` where any XSS can read them.

**Simple — right**
```ts
// The session lives in an httpOnly cookie the browser sends automatically.
// The SPA only routes requests; no token is held in JS.
await api.post("/api/auth/login/", creds) // Set-Cookie: session=...; HttpOnly; Secure; SameSite=Lax
```
**Simple — wrong** — violates: "never persist JWTs in `localStorage`"
```ts
localStorage.setItem("access_token", token)
// subsequent calls: Authorization: `Bearer ${localStorage.getItem("access_token")}`
```
Why it fails: a persistent token in `localStorage` is readable by any XSS that runs in the page (the exact class of bug the XSS § of this KB covers). An attacker `document.location='?...' + localStorage.getItem("access_token")` exfiltrates the session. §3 requires the token to live in an `httpOnly` cookie, which `document.cookie` and JS in general cannot read.

**Complex — right**
```tsx
// ui/src/shared/api/client.ts:8-11 + :29-39 — auth is cookie-driven:
export const api = axios.create({
  baseURL: import.meta.env.VITE_API_BASE_URL ?? "",
  withCredentials: true,
})

async function refreshAccessToken(): Promise<void> {
  if (!refreshInFlight) {
    refreshInFlight = api
      .post("/api/auth/refresh/")            // same-origin cookie, no token in JS
      .then(() => undefined)
      .finally(() => { refreshInFlight = null })
  }
  return refreshInFlight
}
```
The JWT never transits JS: the browser stores the session in an `httpOnly` cookie, `withCredentials: true` attaches it cross-origin (client portal), and `/api/auth/refresh/` rotates it server-side (`client-portal/api.ts:21-24`). `grep` for `localStorage` in this repo finds only non-auth UI state (`query-persister.ts`, theme/user prefs) — never a session token.

**Complex — wrong**
```tsx
// ui/src/features/auth/pages/login.tsx — a bad refactor that caches the JWT:
const onLoginSuccess = async (tokens: { access: string; refresh: string }) => {
  localStorage.setItem("quotery.access", tokens.access)   // XSS-readable session
  localStorage.setItem("quotery.refresh", tokens.refresh)
  queryClient.invalidateQueries({ queryKey: ["auth", "me"] })
}
```
Why it fails: both the access and the (longer-lived) refresh JWT now sit in `localStorage`, readable by any injected script. A single stored-XSS or supply-chain `posthog-js`-style payload can read `quotery.access` and hijack the session with no password and no user action. §3 demands these live in `httpOnly` cookies instead.

### §4 — Mark session cookies `HttpOnly` so `document.cookie` cannot expose the auth token to script; never leave auth cookies readable via JS with no `HttpOnly` flag.

**Simple — right**
```
Set-Cookie: session=abc; HttpOnly; Secure; SameSite=Lax; Path=/; Max-Age=3600
```
**Simple — wrong** — violates: "never leave auth cookies readable via JS with no `HttpOnly` flag"
```
Set-Cookie: session=abc; Secure; SameSite=Lax
```
Why it fails: without `HttpOnly`, `document.cookie` returns `session=abc`, so the auth token is a `readable` page-level string any XSS can steal — the session is no more protected than `localStorage`. §4's whole point is that the `HttpOnly` attribute keeps the cookie off `document.cookie` regardless of whether JS is compromised.

**Complex — right**
```tsx
// ui/src/shared/theme/cookie.ts:66-76 shows the attribute pattern the repo
// uses for preference cookies — the SESSION cookie must apply the same but
// ADD HttpOnly, and session HttpOnly is a django/server concern, not a
// document.cookie write (a JS write cannot set HttpOnly):
document.cookie =
  [`${THEME_COOKIE}=${encodeURIComponent(theme)}`, `Max-Age=${ONE_YEAR_SECONDS}`, "Path=/", "SameSite=Lax"].join("; ") + secure
```
Because a browser-side `document.cookie = ...` can never set `HttpOnly` (only a server `Set-Cookie` can), the auth cookie is issued by Django:
```
response.set_cookie("session", sid, httponly=True, secure=True, samesite="Lax", max_age=…)
```
The theme cookie above is a non-auth preference and correctly omits `HttpOnly`; the **session** cookie must not. `grep -rniE "httpOnly|sameSite"` confirms the SPA reads no auth token from `document.cookie` — it only reads non-sensitive prefs (`insights/api.ts:369` reads a CSRF cookie name, not a bearer).

**Complex — wrong**
```tsx
// A client-portal "stay signed in" patch that reaches for a JS-readable cookie:
function persistPortalSession(sid: string) {
  document.cookie = `portal_session=${sid}; Path=/; Secure; SameSite=Lax; Max-Age=604800`
}
```
Why it fails: this session cookie is written from JS, so it is necessarily NOT `HttpOnly` — `document.cookie` will hold `portal_session=<sid>`, exactly what §4 forbids. An XSS in the portal reads it and clones the signed-in session. The `HttpOnly` byte can only be applied by a server `Set-Cookie`, which is where the session bearer must be produced.

### §5 — Set `SameSite=Strict` (or `Lax`) plus `Secure` on session cookies and keep their lifetimes minimal; never send auth cookies with `SameSite=None` and no `Secure` on cross-site requests.

**Simple — right**
```
Set-Cookie: session=abc; HttpOnly; Secure; SameSite=Lax; Max-Age=900
```
**Simple — wrong** — violates: "never send auth cookies with `SameSite=None` and no `Secure`"
```
Set-Cookie: session=abc; SameSite=None
```
Why it fails: `SameSite=None` forces the cookie to be sent on every cross-site request, and without the mandatory `Secure` companion the browser rejects the cookie outright in modern browsers (a `None` cookie sent over HTTP is ignored), while any `None` auth cookie that does transmit is a top candidate for cross-site request forgery. §5 requires `Strict`/`Lax` plus `Secure` and a short lifetime.

**Complex — right**
```tsx
// The repo's real attribute shape for cookies (theme/login helpers) always
// pairs SameSite=Lax with a protocol-derived Secure flag:
const secure = window.location.protocol === "https:" ? "; Secure" : ""
document.cookie = [`${THEME_COOKIE}=${encodeURIComponent(theme)}`, "Max-Age=…", "Path=/", "SameSite=Lax"].join("; ") + secure
//            ^ ui/src/shared/theme/cookie.ts:66-76
```
For the SESSION cookie the backend is stricter and short-lived:
```
response.set_cookie("session", sid, httponly=True, secure=True, samesite="Lax", max_age=15*60)
# refresh rotates it; the auth surfaces keep lifetimes minimal per client.ts:29-39
```
Supplier and portal each keep a separate short session (`client-portal/api.ts:21-24`, "separate session lifetimes"), rotating on `/api/auth/refresh/`.

**Complex — wrong**
```tsx
// A cross-subdomain "single sign-on" effort that loosens the session cookie:
document.cookie = `quotery.sso=${jwtAccess}; Path=/; Domain=.quotery.io; SameSite=None; Max-Age=2592000`
```
Why it fails: `SameSite=None` ships the auth token on cross-site requests, `Domain=.quotery.io` widens its blast radius, and with `Secure` missing the browser refuses it over HTTP while any transmitted copy invites CSRF/SSRF-style reuse. §5 is violated on both the `None` and the missing-`Secure` axes, and the 30-day lifetime ignores "keep lifetimes minimal."

### §6 — Serve the app over HTTPS and enforce HSTS so tokens in transit are never sent unencrypted; never serve pages/subresources over plain HTTP that expose bearer tokens in transit.

**Simple — right**
```
Strict-Transport-Security: max-age=31536000; includeSubDomains
# All UI + portal + API requests use https://; the Vite app is served behind a TLS origin.
```
**Simple — wrong** — violates: "never serve pages/subresources over plain HTTP"
```ts
const api = `${window.location.protocol === "https:" ? "https" : "http"}://../api` // dev fallback baked into prod
```
Why it fails: any plain-HTTP page that attaches its session cookie (or a `.referrer`, or an unencrypted `Authorization` header) sends the bearer in cleartext where an on-path observer reads it. §6's HSTS tells browsers to refuse that downgrade, so omitting HSTS and tolerating HTTP leaks tokens in transit.

**Complex — right**
```tsx
// Production serves the app + API strictly over HTTPS; dev keeps VITE_API_BASE_URL
// on an explicit localhost origin so no real traffic rides plaintext:
const API_BASE = import.meta.env.VITE_API_BASE_URL ?? "http://localhost:8000"
// ui/src/features/insights/api.ts:374 — dev-only default; prod supplies https://…
const res = await fetch(`${API_BASE}/api/...`, { credentials: "include" })
```
The deployment (dev-quotery.io on Render, `HSTS` header + TLS terminated at the edge) guarantees every `.pdf`, `.csv`, quote-detail and portal token-bearing response travels over TLS. The SPA sets `withCredentials`/`credentials: "include"` (`client.ts:10`, `client-portal/api.ts:23`) so cookies — never plaintext tokens — carry auth, and HSTS prevents an HTTP downgrade from re-exposing the session.

**Complex — wrong**
```tsx
// A screenshot/print helper that emits absolute http:// URLs for embed + pdf:
const pdfUrl = `${window.location.protocol.startsWith("https") ? "https" : "http"}://export.quotery.io/api/quotes/${quote.id}/pdf/`
window.open(pdfUrl, "_blank") // falls back to plain HTTP when the page loads over http
```
Why it fails: when the tab ever loads over `http://` (no HSTS enforced yet, trusted-but-http link, or a proxy), the token-bearing cookie and any `Authorization` ride unencrypted to `export.quotery.io`. §6 forbids serving this page/subresource over plain HTTP; the real codebase pins `VITE_API_BASE_URL` / `VITE_FRONTEND_URL` to `https://` origins and relies on HSTS, never a per-tab protocol sniff that legitimizes HTTP.
