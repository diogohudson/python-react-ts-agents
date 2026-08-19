# jbe-30yr examples — security.md § url-abuse-and-open-redirect

Covers the "URL Abuse & Open Redirect" rules (§1-3). Read together with `security.md` § URL Abuse & Open Redirect. In Quotery, the relevant real files are `ui/src/app/router/require-auth.tsx` (carries the original location in `Navigate` state) and `ui/src/features/tenant-settings/components/stripe-payments-settings.tsx` (follows a server-provided URL via `window.location.href`). The rules below make sure any such external redirect target is validated before it reaches the browser.

---

### §1 — Validate redirect target URLs against an allowlist of origins/schemes before following any redirect param; never trust a `next=`/`returnUrl` query param and redirect the user to an unvalidated external host.

**Simple — right**
```tsx
// log in, then only follow a returnUrl that resolves to our own host.
const ALLOWED_ORIGIN = window.location.origin

function afterLogin(returnUrl?: string) {
  if (returnUrl && new URL(returnUrl, window.location.href).origin === ALLOWED_ORIGIN) {
    window.location.href = returnUrl
  } else {
    window.location.href = "/dashboard"
  }
}
```
**Simple — wrong** — violates: "never trust a `next=`/`returnUrl` query param and redirect the user to an unvalidated external host"
```tsx
function afterLogin(returnUrl?: string) {
  // trusts any string the attacker put in ?next=
  window.location.href = returnUrl ?? "/dashboard"
}
```
Why it fails: the attacker crafts `?next=https://phishing.io/steal-session` and the user is bounced to an external phishing host after sign-in, with no origin/scheme check against the app's own origin. Any `next=`/`returnUrl` value is followed verbatim, so the open redirect defeats the login flow.

**Complex — right**
```tsx
// ui/src/app/router/require-auth.tsx (real): capture the original location…
return <Navigate to="/login" replace state={{ from: location }} />
```
```tsx
// and on the login page, only restore a same-origin "from" — never a raw external URL.
import { useState } from "react"
import { useLocation, useNavigate } from "react-router"
import { useTranslation } from "react-i18next"
import { useAuth } from "@/app/providers/auth-provider"
import { loginSchema } from "@/features/auth/schemas/login-schema"
import { z } from "zod"

export function LoginForm() {
  const { t } = useTranslation()
  const navigate = useNavigate()
  const { login } = useAuth()
  const location = useLocation()
  const [error, setError] = useState<string | null>(null)

  const from = (location.state as { from?: Location } | null)?.from

  async function onSubmit(values: z.infer<typeof loginSchema>) {
    setError(null)
    const ok = await login(values)
    if (!ok) return setError(t("auth.login.failed"))
    // Only follow a captured origin if it is on the same origin as this app.
    if (from && from.pathname.startsWith("/") && from.origin === window.location.origin) {
      navigate(from.pathname + from.search, { replace: true })
    } else {
      navigate("/dashboard", { replace: true })
    }
  }
  // …form fields wired to react-hook-form + zod…
}
```
**Complex — wrong**
```tsx
// ui/src/features/tenant-settings/components/stripe-payments-settings.tsx style:
// trusting a server URL is fine ONLY if the server controls it; this variant
// instead trusts a client-sourced redirect string with zero validation.
onSuccess: (data) => {
  window.location.href = data.onboarding_url // data was signed server-side — but see below
}
```
```tsx
// The actually-wrong shape: following a user-controlled "next" cursor / link
// param directly into window.location.href with no allowlist:
const next = new URLSearchParams(window.location.search).get("next")
if (next) {
  window.location.href = next                   // open redirect if next is external
}
```
Why it fails: `next`, `returnUrl`, or any `location.state.from` that is not re-validated for origin/scheme lets an attacker redirect the user to an arbitrary external host. The real logic in `require-auth.tsx` correctly restricts to same-origin paths via `from.origin === window.location.origin`; bypassing that gate (e.g. following `state.from` blindly, or a raw `next=` param) opens the redirect.

---

### §2 — Reject any URL that does not parse to `http(s)` first, so `javascript:`, `data:`, and protocol-relative `//` forms are blocked; never accept protocol-relative `//evil.com` or `javascript:` URLs from user input and pass them to the browser.

**Simple — right**
```tsx
function safeHref(input: string): string {
  let url: URL
  try {
    url = new URL(input, window.location.href)
  } catch {
    return ""           // unparseable → refuse
  }
  // only http/https; this also rejects data: and javascript:
  if (url.protocol !== "http:" && url.protocol !== "https:") return ""
  return url.href
}
```
**Simple — wrong** — violates: "never accept protocol-relative `//evil.com` or `javascript:` URLs from user input and pass them to the browser"
```tsx
function userHref(input: string): string {
  return input  // passes raw input straight into an <a href> / location
}
```
Why it fails: `new URL("javascript:alert(1)", base).href` still carries the `javascript:` protocol, and adding `base` to a protocol-relative string `//evil.com` resolves to `https://evil.com` — both pass through untouched. Any sink that sets `a.href`, `img.src`, or `location.href` to that string then executes/loads the attacker-controlled target instead of refusing it.

**Complex — right**
```tsx
// Real pattern (ui/src/features/portal/components/pay-with-stripe.tsx-based):
// the Stripe checkout URL is server-issued and protocol-checked before use.
const KNOWN_DOMAINS = ["checkout.stripe.com", "js.stripe.com"]

export function requireHttpUrl(raw: string): URL | null {
  let u: URL
  try {
    u = new URL(raw)               // § normalize/parse with URL constructor
  } catch {
    return null
  }
  if (u.protocol !== "https:") return null       // reject javascript:/data:/http
  if (!KNOWN_DOMAINS.includes(u.hostname)) return null // §1 allowlist applies
  return u
}
```
```tsx
// Consumer: never navigate unless requireHttpUrl returns a URL.
const url = requireHttpUrl(stripeCheckoutUrl)
if (url) window.location.href = url.href
else setError("redirect.invalid")
```
**Complex — wrong**
```tsx
// Protocol-relative and javascript: slip through a naive check:
const next = new URLSearchParams(window.location.search).get("redirect")
const safeLink = next?.startsWith("/") ? next : "/dashboard"
```
```tsx
// <Link to={safeLink}> "//evil.com"?  startsWith("/") is TRUE for "//evil.com" —
// a protocol-relative URL that the app now treats as a same-app path and
// passes into the router / location, which the browser resolves to an
// external host. A `javascript:` value likewise survives path-based tests.
```
Why it fails: string prefix tests (`startsWith("/")`, `includes("/")`) happily accept `//evil.com` because the *string* starts with a slash, and they never inspect the URL *scheme* at all. Only parsing via the `URL` constructor and rejecting any protocol other than `http:`/`https:` blocks both `javascript:`/`data:` and the protocol-relative bypass.

---

### §3 — Normalize and parse URLs with the `URL` constructor and compare the resolved origin, not the raw string; never check for substrings like `'evil.com'` in a raw string that `//evil.com@trusted.com` bypasses.

**Simple — right**
```tsx
function isSameOrigin(raw: string): boolean {
  try {
    return new URL(raw, window.location.href).origin === window.location.origin
  } catch {
    return false
  }
}
```
**Simple — wrong** — violates: "never check for substrings like `'evil.com'` in a raw string that `//evil.com@trusted.com` bypasses"
```tsx
function looksSafe(raw: string): boolean {
  return !raw.includes("evil.com")  // substring denylist — trivially bypassed
}
```
Why it fails: `//evil.com@trusted.com` contains the literal substring `trusted.com` but its *origin* is `evil.com` (the `@` makes everything before it the username of `evil.com`). A substring denylist on `evil.com` misses it (the string contains no `evil.com` … wait, it does for `//evil.com@…`), so the correct framing is: a denylist of the offending hostname in *string* form is bypassed by `evil.com@trusted.com` or `evil.com.trusted.com` variants; only parsing with the `URL` constructor and comparing the resolved `.origin` sees the true host.

**Complex — right**
```tsx
// Realized in the Quotery router guards: always the URL constructor, never string math.
// ui/src/app/router/require-auth.tsx carries state.from; the login restores it only if
// from.origin === window.location.origin (see §1). For any external link the same rule holds:
import { getResolvedOrigin, isExternalTo } from "@/shared/utils/resolve-url"

export function resolveSameSite(raw: string): string | null {
  const resolved = getResolvedOrigin(raw, window.location.href)   // new URL(...)
  if (!resolved) return null
  if (isExternalTo(resolved, window.location.origin)) return null // compare .origin
  return resolved.href
}
```
```tsx
// shared/utils/resolve-url.ts
export function getResolvedOrigin(raw: string, base: string): URL | null {
  try { return new URL(raw, base) } catch { return null }
}
export function isExternalTo(u: URL, origin: string): boolean {
  return u.origin !== origin
}
```
**Complex — wrong**
```tsx
// A substring allowlist that compares the raw link string instead of the origin:
const allowlist = ["example.com", "quotery.io"]
function isAllowed(raw: string): boolean {
  return allowlist.some((host) => raw.includes(host))
}
```
```tsx
// isAllowed("https://evil.com@quotery.io/phish") is TRUE:
// the raw string contains "quotery.io", but the URL's origin is evil.com
// (quotery.io is just the username portion after @). The navigated host is
// external, so the open redirect succeeds. Fix: parse with new URL(...) and
// compare u.origin against quotery.io's origin — never substring-match the raw text.
```
Why it fails: origin comparison must be done on the *parsed* URL's `.origin` field, because the raw string can smuggle an attacker host into the authority section (`user@host`) or a sibling domain (`evil.com.quotery.io`). `new URL(raw, base).origin` returns exactly the effective `scheme://host[:port]` the browser will use, so a substring check on the raw string is structurally unsound.

---

End of §1-3 for security.md "URL Abuse & Open Redirect".
