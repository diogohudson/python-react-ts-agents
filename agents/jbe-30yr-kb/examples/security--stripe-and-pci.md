# jbe-30yr examples — security.md § stripe-and-pci

Section: `## Stripe & PCI Compliance`. Rules §1-3. Grounded in the real quotery.io code (api/ Finix/Stripe proxy — never a raw PAN in the SPA; server stores only the `pi_*` token).

### §1 — Collect card data with Stripe Elements/Stripe.js so the raw PAN never touches your own servers; never post raw card numbers to your own backend, which expands PCI DSS scope.

**Simple — right**
```js
import { loadStripe } from "@stripe/stripe-js"

// The SPA never touches a PAN. It fetches a client secret from OUR backend
// (which calls Stripe server-side with a key), then Stripe.js confirms.
const stripe = await loadStripe("pk_live_...")
const { error } = await stripe.confirmPayment({
  clientSecret: fetchedFromOurBackend,
  elements,
})
if (error) showError(error.message)
```

**Simple — wrong** — violates: "never post raw card numbers to your own backend, which expands PCI DSS scope"
```js
fetch("/api/charge", {
  method: "POST",
  body: JSON.stringify({ card_number: "4242424242424242", cvc: "123", exp: "12/29" }),
})
```
Why it fails: The raw PAN, CVC, and expiry are serialized and POSTed to your own `/api/charge` endpoint and stored/logged on your server. Your infrastructure now processes, transmits, and stores cardholder data, which pulls it into PCI DSS scope (SAQ-D) and creates breach liability for data you never needed.

**Complex — right**
Uses the project pattern of a backend-proxied intent: the SPA (`ui/src/features/quotes/...`) asks the API for a `payment_intent_id`/client secret and only ever holds the token (`pi_xxx`), never the PAN.
```tsx
// ui/src/features/checkout/use-payment-intent.ts — React 19 + TanStack Query 5
import { useMutation } from "@tanstack/react-query"

export function useCreatePaymentIntent() {
  return useMutation({
    mutationFn: async (quoteId: string): Promise<{ clientSecret: string }> => {
      // Calls the Django proxy endpoint; it returns Stripe's ephemeral secret.
      const res = await fetch(`/api/quotes/${quoteId}/online-payment/intent`, {
        method: "POST",
        credentials: "include", // HttpOnly session cookie, not a token in JS
      })
      if (!res.ok) throw new Error("Payment intent failed")
      return res.json()
    },
  })
}
```
```tsx
// ui/src/features/checkout/PaymentForm.tsx
import { Elements, PaymentElement, useStripe, useElements } from "@stripe/react-stripe-js"

function CheckoutForm() {
  const stripe = useStripe()
  const elements = useElements()
  const createIntent = useCreatePaymentIntent()

  async function pay() {
    const { clientSecret } = await createIntent.mutateAsync(quoteId)
    await stripe!.confirmPayment({ elements: elements!, clientSecret }) // raw PAN never leaves Stripe.js
  }
  return <PaymentElement />
}
```
Backend proxy side (`api/finance/services/quote_payment_refund.py` uses `stripe.PaymentIntent.*` server-side — same shape for intent creation): the server holds the secret key, calls Stripe, and returns only the `clientSecret`. Reference: api/finance/services/quote_payment_refund.py:94 (provider-aware, Stripe payment carries a PaymentIntent id).

**Complex — wrong**
```ts
import { useState } from "react"
// ui/src/features/checkout/LegacyCardForm.tsx
export function LegacyCardForm() {
  const [pan, setPan] = useState("")
  const [cvc, setCvc] = useState("")
  const [exp, setExp] = useState("")

  async function submit() {
    await fetch("/api/online-payment", {
      method: "POST",
      body: JSON.stringify({ pan, exp, cvc }), // raw card data straight to our backend
    })
  }
  return (
    <form onSubmit={submit}>
      <input value={pan} onChange={(e) => setPan(e.target.value)} placeholder="Card number" />
    </form>
  )
}
```
Why it fails: The PAN/CVC travel from React state into a JSON body destined for Django, which persists them (or a request logger captures them), dragging cardholder data into the app's own infrastructure and PCI scope. React event handlers and `.json()` do synchronous work in Node/browser — a compiler or bundler pass here never keeps the value out of the wire. The whole point of Stripe Elements is the iframe isolates the PAN off your domain.

### §2 — Keep every card-involved page and all subresources on TLS 1.2+ HTTPS (with HSTS) so PANs are always encrypted in transit; never serve checkout or app resources over plain HTTP or deprecated TLS.

**Simple — right**
```bash
# Strict Transport Security forces the browser to only ever use HTTPS.
# 365 days, include subdomains, preload for a public app.
"Strict-Transport-Security: max-age=31536000; includeSubDomains; preload"
"Content-Security-Policy: upgrade-insecure-requests"
```

**Simple — wrong** — violates: "never serve checkout or app resources over plain HTTP or deprecated TLS"
```bash
# App reachable over http:// and TLS 1.0 still enabled on the checkout host.
nginx:  listen 80;           # plain HTTP — tokens in flight unprotected
        ssl_protocols TLSv1; # deprecated TLS 1.0
```
Why it fails: Any card page fetched over the cleartext `http://` or negotiated with TLS 1.0 lets a network attacker strip the connection (SSL stripping) or read the request/response, exposing the PAN and the auth session over the wire. HSTS would have pinned the browser to HTTPS, and capping `ssl_protocols` at TLS 1.2+ would have rejected the weak handshake.

**Complex — right**
The project applies HSTS on the Django prod settings and authenticates only via an HttpOnly cookie — both keep the token/credential out of cleartext transit and out of JS. Reference: api/config/settings/prod.py:16-18 and api/config/settings/base.py:282.
```python
# api/config/settings/prod.py (real quotery.io)
SECURE_SSL_REDIRECT = True               # never serve over plain HTTP
SECURE_HSTS_SECONDS = 60 * 60 * 24 * 365 # strict transport, 1 year
SECURE_HSTS_INCLUDE_SUBDOMAINS = True
SECURE_HSTS_PRELOAD = True
```
```python
# api/config/settings/base.py (real quotery.io) — auth rides an HttpOnly cookie
SESSION_COOKIE_HTTPONLY = True   # document.cookie cannot read the JWT
SESSION_COOKIE_SAMESITE = "Lax"
```
UI side: the SPA fetches with `credentials: "include"` (see §1) so no bearer token is embedded in a cleartext URL or replayed, and every `fetch` targets the same-origin HTTPS backend. Combine with a reverse proxy that refuses TLS < 1.2:
```nginx
ssl_protocols TLSv1.2 TLSv1.3;   # deprecated TLS 1.0/1.1 rejected
```

**Complex — wrong**
```python
# api/config/settings/prod.py
SECURE_SSL_REDIRECT = False   # http:// still accepted
SECURE_HSTS_SECONDS = 0       # HSTS disabled — no pinning
```
```ts
// ui/src/features/checkout/PaymentForm.tsx
fetch(`http://api.quotery.io/api/online-payment/intent`, ...) // hardcoded http://
```
Why it fails: With `SECURE_SSL_REDIRECT = False` and HSTS zeroed, the browser happily loads a checkout iframe or SPA bundle over `http://`, and the hardcoded `http://` base URL fires the intent (and any inline PaymentIntent secret) over cleartext. A MITM can inject a page that swaps the `document.baseURI`, downgrades the connection, or reads request bodies — putting the PAN and the client secret on the wire. Stripe also requires HTTPS on any page that mounts Elements, so this checkout would not even initialize.

### §3 — Treat card values as tokenized data after Stripe returns them and store/display tokens, never plaintext PANs; never persist raw primary account numbers anywhere in your infrastructure.

**Simple — right**
```js
// Save only Stripe's token/id, never the PAN.
const { paymentIntent } = await stripe.confirmPayment(...)
await fetch("/api/record", {
  method: "POST",
  body: JSON.stringify({ payment_intent_id: paymentIntent.id }), // "pi_000000..."
})
```

**Simple — wrong** — violates: "never persist raw primary account numbers anywhere in your infrastructure"
```js
await fetch("/api/record", {
  method: "POST",
  body: JSON.stringify({ card_number: "4242424242424242" }), // plaintext PAN saved to DB
})
```
Why it fails: The full 16-digit PAN is written into your storage layer as cardholder data. That puts the raw PAN at rest inside your infrastructure, where a DB dump or backup leak exposes it directly, and it is exactly the storage PCI DSS forbids — you are required to keep only the tokenized reference Stripe returned, never the PAN.

**Complex — right**
The project stores only the tokenized `pi_*` reference and surfaces `last4`/`brand` denormalized (no PAN at rest). Reference: api/finance/models/quote_payment.py:117, api/quotes/views/quote_payments.py:156-159.
```python
# api/finance/models/quote_payment.py (real quotery.io)
stripe_payment_intent_id = models.CharField(
    max_length=255, blank=True, default="",
    help_text=_("Stripe PaymentIntent ID (pi_xxx), set when paid_via='stripe'."),
)
```
```python
# api/quotes/views/quote_payments.py (real quotery.io) — tokenized id drives enrichment
if qp.stripe_payment_intent_id:
    enrichment = enrich_stripe_payment(qp.stripe_payment_intent_id, qp.stripe_charge_id)
    data.update(enrichment)
```
UI displays only the token's masked metadata (`brand`/`last4`) read back from the API — never a stored PAN:
```ts
// ui/src/features/clients/components/payments-tab.tsx:415 — paid_via gateway flag
const isStripePayment = payment.status === "paid" && payment.paid_via === "stripe"
// <span>{payment.brand} •••• {payment.last4}</span>   // masked, tokenized, no PAN
```

**Complex — wrong**
```python
# api/finance/models/quote_payment.py
class QuotePayment(models.Model):
    card_number = models.CharField(max_length=19)  # raw PAN column at rest
    card_cvc = models.CharField(max_length=4)      # CVC persisted too
```
```ts
// ui/src/features/quotes/api.ts
fetch("/api/online-payment", {
  method: "POST",
  body: JSON.stringify({ card_number: form.pan, stored_card: true }), // persists PAN
})
```
Why it fails: A Django model field literally named `card_number` (plus `card_cvc`) lands a plaintext PAN and card security code in the RDBMS and in any model serializer/list payload that includes them — raw primary account data persisted and re-served across your infrastructure. PCI DSS requires you to store only the token Stripe returned (`pi_xxx`), optionally the masked last4; holding the PAN at rest is the cardinal violation and the reason scope expands.
