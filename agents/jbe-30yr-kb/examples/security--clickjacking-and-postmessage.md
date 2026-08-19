# jbe-30yr examples — security.md § clickjacking-and-postmessage

### §1 — Set the `frame-ancestors` CSP directive (e.g. `'none'` or `'self'`) to control who can embed the page in a frame; never leave no `frame-ancestors` header so any third-party site can iframe your pages for clickjacking.

**Simple — right**
```js
// Set the CSP response header so only your own origin may frame the page.
res.setHeader(
  "Content-Security-Policy",
  "frame-ancestors 'none';" // or "'self'" to allow same-origin embedding
)
```

**Simple — wrong** — violates: "never leave no `frame-ancestors` header"
```js
res.setHeader("Content-Security-Policy", "default-src 'self'; script-src 'self'")
// frame-ancestors is absent -> any attacker site can <iframe src="https://app.quotery.io">
// and overlay silent "confirm payment" buttons over content the user thinks is the real app.
```

Why it fails: `frame-ancestors` defaults to permitting all ancestors when omitted, so an attacker can wrap the page in a transparent iframe and trap clicks (clickjacking). Without an explicit `'none'`/`'self'` allowlist, the policy is a no-op for framing.

**Complex — right**
Real: `api/public_api/urls.py:48-50` sets `frame-ancestors` only on the Swagger view that must be embeddable, scoped to the exact allowed hosts:
```python
# api/public_api/urls.py — only the docs view is meant to be framed
@method_decorator(xframe_options_exempt, name="dispatch")
class FrameableSwaggerView(SpectacularSwaggerView):
    """Swagger UI embeddable in an iframe from the Quotery landing page."""

    def dispatch(self, request, *args, **kwargs):
        response = super().dispatch(request, *args, **kwargs)
        response["Content-Security-Policy"] = (
            "frame-ancestors https://quotery.io https://www.quotery.io "
            "http://localhost:5174 http://localhost:5173"
        )
        return response
```
Every other endpoint still gets the global `X_FRAME_OPTIONS = "DENY"` with no `frame-ancestors` — i.e. non-frameable by default, framed only where the app explicitly opts in.

**Complex — wrong**
```python
# api/config/settings/base.py
X_FRAME_OPTIONS = "DENY"
MIDDLEWARE = [
    "django.middleware.clickjacking.XFrameOptionsMiddleware",  # only X-Frame-Options, no CSP
]
```
```python
# a view that must be embedded but ships WITHOUT an explicit frame-ancestors allowlist
@method_decorator(xframe_options_exempt, name="dispatch")
class EmbeddableDashboardView(TemplateView):  # exempts XFO -> fully frameable
    pass  # no Content-Security-Policy frame-ancestors override added
```

Why it fails: dropping `xframe_options_exempt` on the render removes the `X-Frame-Options DENY` header, and because no `frame-ancestors` CSP directive is set as the replacement, the blanked ancestor policy defaults to open — the embeddable view can be framed by any third party. Modern browsers also ignore `X-Frame-Options` when a conflicting CSP is present, so the exempted view is wide open.

### §2 — Add `X-Frame-Options DENY/SAMEORIGIN` as a legacy fallback where `frame-ancestors` is not honored; never depend on `ALLOW-FROM`, which is obsolete and fails open in modern browsers.

**Simple — right**
```js
// X-Frame-Options is the legacy fallback; DENY closes framing entirely.
res.setHeader("X-Frame-Options", "DENY")
```

**Simple — wrong** — violates: "never depend on `ALLOW-FROM`"
```js
res.setHeader("X-Frame-Options", "ALLOW-FROM https://trusted.example.com")
// ALLOW-FROM was removed from the spec; Firefox and Chrome ignore it entirely -> fails OPEN.
```

Why it fails: `ALLOW-FROM` is obsolete and unsupported in Firefox/Chrome (only old Edge honored it). The two real options are `DENY` or `SAMEORIGIN`; anything else silently degrades to no protection, leaving the page frameable.

**Complex — right**
Real: `api/config/settings/base.py:280` sets the global Django default, and `landing_page/nginx.conf:9` repeats it at the edge so the header is present even before a request reaches Django:
```python
# api/config/settings/base.py
X_FRAME_OPTIONS = "DENY"
```
```nginx
# landing_page/nginx.conf
add_header X-Frame-Options "DENY" always;
```
`always` makes nginx emit the header on every response (including errors), so the production landing page is never frameable.

**Complex — wrong**
```nginx
# landing_page/nginx.conf
server {
  # ...
  add_header X-Frame-Options "ALLOW-FROM https://quotery.io";  # obsolete directive
  proxy_pass http://api;
}
```

Why it fails: modern browsers do not implement `ALLOW-FROM`, so the landing page receives a header that provides zero clickjacking protection while giving maintainers false confidence. The same exact-header requirement applies: use `DENY` or `SAMEORIGIN` or omit the header entirely and rely on `frame-ancestors`.

### §3 — Rely on HTTP headers for frame-blocking rather than naive frame-buster scripts, which attackers can defeat; never use `if(top!=self){top.location=self.location}` alone as the clickjacking defense.

**Simple — right**
```js
// Let the server reject framing; the page does not need JS for this.
res.setHeader("X-Frame-Options", "SAMEORIGIN")
res.setHeader("Content-Security-Policy", "frame-ancestors 'self'")
```

**Simple — wrong** — violates: "never use `if(top!=self){top.location=self.location}` alone"
```html
<script>
  if (top != self) { top.location = self.location; }  // frame-buster only
</script>
```

Why it fails: an attacker framed your page can (a) run first via `sandbox`+same-origin tricks or set `self.location` restrictions, (b) hide the buster in a `srcdoc`/`seamless` frame, or (c) block top-level navigation with `beforeunload`/`sandbox` flags so `top.location` never changes. The buster is client code the attacker controls context for — only the HTTP headers are trusted.

**Complex — right**
Real: `api/public_api/urls.py:48-50` header-based framing control scoped per-view, plus the sandbox test `api/public_api/tests/test_docs_headers.py` that asserts the default `X-Frame-Options: DENY` is still applied elsewhere:
```python
# api/public_api/tests/test_docs_headers.py
def test_other_endpoints_protected_by_xfo(self):
    """Other endpoints must still be protected by X-Frame-Options DENY."""
    self.assertIn("X-Frame-Options", response)
    self.assertEqual(response["X-Frame-Options"], "DENY")
```
No frame-buster `<script>` exists anywhere in the app — framing policy is entirely a server/header concern.

**Complex — wrong**
```tsx
// ui/src/pages/dashboard.tsx — a frame-buster as the ONLY defense
export default function DashboardPage() {
  useEffect(() => {
    if (window.top !== window.self) {
      window.top!.location = window.self.location // rely on JS to "break out"
    }
  }, [])
  // ...no CSP frame-ancestors and no header-level DENY anywhere...
  return <DashboardApp />
}
```

Why it fails: `frame-ancestors`/`X-Frame-Options` are absent, so the browser happily frames the dashboard; the `top.location` assignment is exactly the pattern the warning calls out, and an attacker can neutralize it (sandbox without `allow-top-navigation`, intercept with `beforeunload`). The page is clickjackable regardless of what the script attempts.

### §4 — Before acting on any `window.postMessage` event, verify `event.origin` (and `event.source`) matches an expected sender; never process `message.data` without checking `event.origin`, which opens a cross-site scripting hole.

**Simple — right**
```js
window.addEventListener("message", (event) => {
  if (event.origin !== "https://app.quotery.io") return // gate before reading data
  const msg = event.data
  // only now is it safe to act on msg
})
```

**Simple — wrong** — violates: "never process `message.data` without checking `event.origin`"
```js
window.addEventListener("message", (event) => {
  const { type, token } = event.data   // processed before origin check (none exists)
  if (type === "auth") doLogin(token)  // any site token, any origin runs this
})
```

Why it fails: any origin — including `https://evil.example` or a `data:`/`srcdoc` frame — can `postMessage` arbitrary objects to your window. Without an origin gate, attacker-controlled `event.data` reaches privileged handlers (e.g. a login that accepts an injected token), which is a cross-site scripting class hole. `event.origin` must be validated before any `event.data` access.

**Complex — right**
Real: both Microsoft SSO popup handlers check origin before every data read — `ui/src/features/auth/pages/login.tsx:345-353` and `ui/src/features/auth/components/sso-buttons.tsx:130-138`:
```tsx
// ui/src/features/auth/pages/login.tsx:345-353
const handler = (event: MessageEvent) => {
  if (event.origin !== window.location.origin) return   // §4 origin gate FIRST
  if (event.data?.type === "microsoft-auth") {
    window.removeEventListener("message", handler)
    if (event.data.error) reject(new Error(event.data.error))
    else resolve(event.data.access_token)
  }
}
window.addEventListener("message", handler)
```
The handler returns immediately unless `event.origin === window.location.origin`, so `event.data` from the popup (which must be same-origin) is the only data ever consumed, and the listener is detached after the first valid message.

**Complex — wrong**
```tsx
// ui/src/features/auth/components/sso-buttons.tsx — hypothetical removal of the origin gate
const handler = (event: MessageEvent) => {
  // event.origin check DELETED
  if (event.data?.type === "microsoft-auth") {
    resolve(event.data.access_token)   // trust any site's token
  }
}
window.addEventListener("message", handler)
```

Why it fails: removing the `event.origin !== window.location.origin` gate (present at the real `login.tsx:345` / `sso-buttons.tsx:131`) lets any cross-site frame deliver a `{ type: "microsoft-auth", access_token }` object that the app resolves as a legitimate login — a token hijack. Origin must be verified before `either` reading or acting on `event.data`.

### §5 — Validate the syntax/structure of received postMessage data even after the origin is trusted; never trust message payload shape blindly because the sender origin came back as expected.

**Simple — right**
```js
window.addEventListener("message", (event) => {
  if (event.origin !== "https://app.quotery.io") return
  const { type, id } = event.data ?? {}
  if (type === "claim" && typeof id === "string" && id.length > 0) {
    handleClaim(id)
  }
})
```

**Simple — wrong** — violates: "never trust message payload shape blindly"
```js
window.addEventListener("message", (event) => {
  if (event.origin !== "https://app.quotery.io") return   // origin OK...
  handleClaim(event.data.id)   // ...but id could be undefined/null/object/anything
})
```

Why it fails: origin proves the *sender*, not the *payload*. A trusted-origin script (or a buggy same-origin sender, or future code that forwards attacker data) can emit `{ id: null }`, `{ id: 5 }`, or `{}`; `handleClaim` then runs with malformed input. Shape validation is required even after the origin check.

**Complex — right**
Real: `ui/src/shared/lib/notification-sound-channel.ts:36-39` narrows the claimed object and validates `id`'s type before use:
```ts
// ui/src/shared/lib/notification-sound-channel.ts:35-39
channel.addEventListener("message", (e: MessageEvent) => {
  const data = e.data as { type?: string; id?: string } | null
  if (data?.type === "claim" && typeof data.id === "string") {
    rememberId(data.id)
  }
})
```
The cast to `{ type?, id? } | null`, the `?.` optional chaining for `null`/missing objects, and the explicit `typeof data.id === "string"` guard guarantee `rememberId` only ever sees a well-formed id. (BroadcastChannel carries no origin, so this channel keeps validation to the payload shape, which is the same §5 discipline applied to a `window` listener.)

**Complex — wrong**
```ts
// ui/src/shared/lib/notification-sound-channel.ts — cast without a runtime guard
channel.addEventListener("message", (e: MessageEvent) => {
  const data = e.data as { type: string; id: string }   // typed assertion ONLY
  if (data.type === "claim") {
    rememberId(data.id)   // id could be undefined or a non-string at runtime
  }
})
```

Why it fails: a TypeScript `as` cast is erased at runtime — it does no shape checking. When a sibling tab posts `{ type: "claim" }` (no `id`) or `{ type: "claim", id: 42 }`, the cast lies and `rememberId(undefined)` / `rememberId(42)` runs against a `Set<string>`. The real code avoids this with the `data?.type === "claim" && typeof data.id === "string"` conjunction (§N — validate structure, not just trust the type annotation).
