# jbe-30yr knowledge base — security
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## XSS & dangerouslySetInnerHTML

1. Render all user-supplied values as JSX expressions (text/attributes) so React escapes them by default; never interpolate raw user input through `dangerouslySetInnerHTML` or build HTML strings for it.
2. Treat `dangerouslySetInnerHTML` as a last resort reserved exclusively for markup from a completely trusted source; never assume stored/database user content is safe to inject.
3. Sanitize any untrusted HTML with DOMPurify BEFORE it enters `dangerouslySetInnerHTML`; never feed raw, unsanitized HTML and trust it "will be fine."
4. Re-sanitize HTML at the exact point of rendering and never mutate sanitized output afterward — appending or editing the sanitized HTML string downstream voids the sanitization.
5. Escape/encode dynamic content when injecting into `href`/`src` attributes and validate the URL scheme before use; block `javascript:` and `data:` URIs derived from user input.
6. Set the `require-trusted-types-for 'script'` CSP directive so only sanitized content reaches dangerous DOM APIs; do not rely on ad-hoc sanitization while leaving `innerHTML` sinks unenforced.

Detection:
```bash
grep -rn "dangerouslySetInnerHTML" --include=*.tsx --include=*.jsx -A2 .
grep -rnE "innerHTML\s*=|\.insertAdjacentHTML|document\.write" --include=*.tsx --include=*.jsx .
grep -rniE "\.append\(|\+=.*<\/" --include=*.ts tsx js jsx .
```

Examples: examples/security--xss-and-dangerouslysetinnerhtml.md (§1-6)

## Content-Security-Policy (CSP)

1. Set a strict CSP using nonces/hashes in `script-src` and lean on `strict-dynamic` for script loading; do not pave a long list of host sources into `script-src`.
2. Generate a fresh unpredictable nonce on every HTTP response and tag each inline script/style with it; never hard-code a static nonce or serve static HTML that cannot rotate the nonce per response.
3. Include `base-uri 'none'` and `object-src 'none'` in the strict CSP to block base-tag and embed abuse; do not omit them and leave `document-base-uri` and object injection unblocked.
4. Drop `unsafe-inline` from `script-src` once nonce/hash sources are present, since browsers ignore `unsafe-inline` then; never leave both `'nonce-...'` and `'unsafe-inline'` in `script-src`.
5. In dev, allow Vite's injected inline scripts/styles via a dev-mode nonce (Vite supports `html.cspNonce`); do not ship the same production strict CSP to dev and break Vite's inline dev injection.
6. Add the nonce to every script/style Vite emits in production HTML templates before they reach the browser; do not set a project-wide CSP that never lists the emitted bundle scripts and blocks them.

Detection:
```bash
grep -rn "Content-Security-Policy" . --include=*.html --include=*.ts --include=*.conf -r .
grep -rniE "unsafe-inline" . --include=*.conf --include=*.ts --include=*.html .
grep -rn "script-src" . --include=*.ts --include=*.html --include=*.py -A3 .
```

Examples: examples/security--content-security-policy.md (§1-6)

## Secrets & Tokens (VITE_ bundle, cookies)

1. Never put secrets in `VITE_`-prefixed env vars, since Vite bundles their values into the client bundle; never store API keys or DB credentials in `VITE_API_KEY` assuming they stay server-side.
2. Keep non-`VITE_` secrets in server-side env only, and proxy secret-touching calls through a backend or serverless/edge function; never call an external authenticated API directly from the SPA using a bundled secret.
3. Store authenticated session/token data in `httpOnly` `Secure` `SameSite` cookies rather than `localStorage`; never persist JWTs in `localStorage` where any XSS can read them.
4. Mark session cookies `HttpOnly` so `document.cookie` cannot expose the auth token to script; never leave auth cookies readable via JS with no `HttpOnly` flag.
5. Set `SameSite=Strict` (or `Lax`) plus `Secure` on session cookies and keep their lifetimes minimal; never send auth cookies with `SameSite=None` and no `Secure` on cross-site requests.
6. Serve the app over HTTPS and enforce HSTS so tokens in transit are never sent unencrypted; never serve pages/subresources over plain HTTP that expose bearer tokens in transit.

Detection:
```bash
grep -rnE "VITE_[A-Z_]+" --include=.env* . ; grep -rnE "import\.meta\.env\.VITE_.*(KEY|SECRET|TOKEN|PASSWORD)" --include=*.ts --include=*.tsx .
grep -rn "localStorage" --include=*.ts --include=*.tsx .
grep -rniE "httpOnly|sameSite|Set-Cookie" --include=*.ts --include=*.tsx --include=*.py .
```

Examples: examples/security--secrets-and-tokens.md (§1-6)

## URL Abuse & Open Redirect

1. Validate redirect target URLs against an allowlist of origins/schemes before following any redirect param; never trust a `next=`/`returnUrl` query param and redirect the user to an unvalidated external host.
2. Reject any URL that does not parse to `http(s)` first, so `javascript:`, `data:`, and protocol-relative `//` forms are blocked; never accept protocol-relative `//evil.com` or `javascript:` URLs from user input and pass them to the browser.
3. Normalize and parse URLs with the `URL` constructor and compare the resolved origin, not the raw string; never check for substrings like `'evil.com'` in a raw string that `//evil.com@trusted.com` bypasses.

Detection:
```bash
grep -rniE "(next|returnUrl|redirect|url|link)\s*=\s*.*searchParams|window\.location(\.href)?\s*=" --include=*.ts --include=*.tsx .
grep -rniE "includes\(['\"]//|startsWith\(['\"]//|indexOf\(['\"]//" --include=*.ts --include=*.tsx .
grep -rniE "location\.href|location\.assign|location\.replace" --include=*.ts --include=*.tsx .
```

Examples: examples/security--url-abuse-and-open-redirect.md (§1-3)

## CSRF & Input Validation

1. Validate every untrusted input with zod schemas (and `.parse` on the boundary) before using it in state or API calls; never consume raw user/URL/query data into state or requests without shape/type validation.

Detection:
```bash
grep -rnE "searchParams\.get|query\.|req\.query|window\.location\.search" --include=*.ts --include=*.tsx .
grep -rL "z\.object" $(grep -rlE "useParams|useSearchParams|\.searchParams" --include=*.ts --include=*.tsx .) 2>/dev/null
grep -rnE "as\s+(string|number|any)" --include=*.ts --include=*.tsx .
```

Examples: examples/security--csrf-and-input-validation.md (§1)

## Clickjacking & postMessage Origin Checks

1. Set the `frame-ancestors` CSP directive (e.g. `'none'` or `'self'`) to control who can embed the page in a frame; never leave no `frame-ancestors` header so any third-party site can iframe your pages for clickjacking.
2. Add `X-Frame-Options DENY/SAMEORIGIN` as a legacy fallback where `frame-ancestors` is not honored; never depend on `ALLOW-FROM`, which is obsolete and fails open in modern browsers.
3. Rely on HTTP headers for frame-blocking rather than naive frame-buster scripts, which attackers can defeat; never use `if(top!=self){top.location=self.location}` alone as the clickjacking defense.
4. Before acting on any `window.postMessage` event, verify `event.origin` (and `event.source`) matches an expected sender; never process `message.data` without checking `event.origin`, which opens a cross-site scripting hole.
5. Validate the syntax/structure of received postMessage data even after the origin is trusted; never trust message payload shape blindly because the sender origin came back as expected.

Detection:
```bash
grep -rn "addEventListener('message'\|addEventListener(\"message\"\|onmessage" --include=*.ts --include=*.tsx -A4 .
grep -rn "frame-ancestors\|X-Frame-Options" . -r --include=*.conf --include=*.ts --include=*.py .
grep -rniE "postMessage\(|top\.location|window\.top" --include=*.ts --include=*.tsx .
```

Examples: examples/security--clickjacking-and-postmessage.md (§1-5)

## Stripe & PCI Compliance

1. Collect card data with Stripe Elements/Stripe.js so the raw PAN never touches your own servers; never post raw card numbers to your own backend, which expands PCI DSS scope.
2. Keep every card-involved page and all subresources on TLS 1.2+ HTTPS (with HSTS) so PANs are always encrypted in transit; never serve checkout or app resources over plain HTTP or deprecated TLS.
3. Treat card values as tokenized data after Stripe returns them and store/display tokens, never plaintext PANs; never persist raw primary account numbers anywhere in your infrastructure.

Detection:
```bash
grep -rniE "card_number|pan|cardNumber|ccNumber|cc_number" --include=*.ts --include=*.tsx --include=*.py .
grep -rniE "Stripe\(|loadStripe|PaymentElement|CardElement|elements\.create" --include=*.ts --include=*.tsx .
grep -rniE "token\s*=|saveCard|CreatePaymentMethod|confirmCard" --include=*.ts --include=*.tsx .
```

Examples: examples/security--stripe-and-pci.md (§1-3)

## Dependency Supply-Chain Audit

1. Run `npm audit` on a package-lock (or shrinkwrap) tree and fix or triage any reported known vulnerabilities; never ship dependencies with known high/critical advisories unaddressed.
2. Commit and rely on a deterministic `package-lock.json` so the audited dependency tree is reproducible; never audit a lock-file-less install whose tree changes between builds.
3. Use `npm audit` signatures to verify registry signatures and provenance attestations of downloaded packages; never install packages with no integrity/signature verification for supply-chain tampering.
4. Gate CI on `npm audit` (e.g. `--audit-level=moderate`) so new vulnerable deps fail the build; never run audit only ad hoc and ignore results in CI.

Detection:
```bash
npm audit --omit=dev
git ls-files | grep -q package-lock.json || grep -rniE "package-lock" .gitignore .
grep -rniE "npm audit|--audit-level" .github/ package.json ci/ 2>/dev/null
```

Examples: examples/security--dependency-supply-chain.md (§1-4)

## Sources

https://react.dev/reference/react-dom/components/common#dangerously-set-inner-html
https://github.com/cure53/DOMPurify
https://developer.mozilla.org/en-US/docs/Web/HTTP/CSP
https://developer.mozilla.org/en-US/docs/Web/Security
https://github.com/vitejs/vite/issues/20531
https://vite.dev/guide/env-and-mode
https://github.com/h3js/h3/security/advisories/GHSA-fp4x-ggrf-wmc6
https://github.com/colinhacks/zod
https://cheatsheetseries.owasp.org/cheatsheets/Clickjacking_Defense_Cheat_Sheet.html
https://developer.mozilla.org/en-US/docs/Web/API/Window/postMessage
https://docs.stripe.com/security
https://docs.npmjs.com/cli/v10/commands/npm-audit
