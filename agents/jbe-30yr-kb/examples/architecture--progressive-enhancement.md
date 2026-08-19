# jbe-30yr examples — architecture.md § progressive-enhancement

### §1 — Build for content and basic functionality first so every user can access it regardless of browser features or connection speed, then layer on enhanced behavior.

**Simple — right**
```html
<a href="/quote/8f3c2a">View quote</a>
```
The content (the link) and the basic functionality (navigating to the quote page) exist in plain HTML. A user with no JavaScript, a disabled script toggle, or a 2G connection can still click the anchor and reach the page.

**Simple — wrong**
```html
<a href="#" id="view-quote">View quote</a>
<script>
  document.getElementById("view-quote").addEventListener("click", (e) => {
    e.preventDefault()
    app.router.go("/quote/8f3c2a")
  })
</script>
```
Why it fails: the *only* behavior is wired to JS. If the script does not load or runs late, the anchor points at `#` and clicking it does nothing — there is no baseline; the content exists but the basic functionality is gone.

**Complex — right**
Uses the real codebase pattern of a native `<form action>` baseline inside a React component, mirroring the referral form's native submit (`/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/referral/components/referral-form.tsx:46`), but where a `<noscript>` fallback still submits to the server action:
```tsx
// features/quote/components/quote-declined.tsx (representative)
import { useTranslation } from "react-i18next"
import { useRejectQuoteMutation } from "../hooks"

interface Props { quoteId: string }

export function QuoteDeclined({ quoteId }: Props) {
  const { t } = useTranslation("quote")
  const reject = useRejectQuoteMutation()
  return (
    // Native form keeps a working POST path when JS is not present.
    <form
      action={`/api/quotes/${quoteId}/decline`}
      method="post"
      onSubmit={(e) => {
        e.preventDefault()
        void reject.mutateAsync({ quoteId })
      }}
    >
      <p className="text-sm text-muted-foreground">
        {t("quote:declined_hint")}
      </p>
      {/* Enhanced button swaps to the client mutation only after JS loads. */}
      <button
        type="submit"
        className="mt-2 rounded-md bg-destructive px-3 py-1.5 text-sm text-white"
        disabled={reject.isPending}
      >
        {reject.isPending ? t("common:working") : t("quote:decline")}
      </button>
      <noscript>
        <p className="mt-2 text-xs text-muted-foreground">
          {t("quote:requires_js_note")}
        </p>
      </noscript>
    </form>
  )
}
```
The content (the rejection action) and the basic functionality (a server POST) exist without JavaScript. React and the mutation are the *enhancement* layer, not the foundation.

**Complex — wrong**
```tsx
export function QuoteDeclined({ quoteId }: Props) {
  const reject = useRejectQuoteMutation()
  return (
    <div className="space-y-3">
      <p>Decline this quote?</p>
      <button
        type="button"
        onClick={() => void reject.mutateAsync({ quoteId })}
      >
        Decline now
      </button>
    </div>
  )
}
```
Why it fails: there is no `<form>` and no `action`/`method` — the only path to decline the quote is the `onClick` handler. Until the JS bundle hydrates, the button is inert and the action is unreachable. Content is there, but the basic functionality depends entirely on the enhancement.

---

### §2 — Rely on native elements and URLs (anchors, forms, links) for baseline behavior, then enhance them with client-side behavior when JavaScript arrives.

**Simple — right**
```html
<form action="/contact" method="post">
  <input type="email" name="email" required />
  <button type="submit">Send</button>
</form>
```
Baseline behavior is a native form submission that works with no script. Upon load, JavaScript can intercept the submit and `fetch` it (or navigate), but the fallback is already correct.

**Simple — wrong**
```html
<button id="send">Send</button>
<script>
  document.getElementById("send").addEventListener("click", async () => {
    await fetch("/contact", { method: "POST", body: new FormData(...) })
  })
</script>
```
Why it fails: interactions that should be native form submission start as a bare `<button>`. Without JS the click does nothing, and there is no `action`/`method` as a baseline. The enhancement replaced the native element instead of building on it.

**Complex — right**
Uses the real codebase pattern of a native submit form enhanced by a client mutation — the referral form keeps `<form onSubmit={handleSubmit}>` and only calls `e.preventDefault()` inside the handler (`/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/referral/components/referral-form.tsx:46-47`):
```tsx
// features/ar/components/payment-form.tsx (representative of the AR form)
import { useState, type FormEvent } from "react"
import { useTranslation } from "react-i18next"
import { useCreatePaymentMutation } from "../hooks"
import { Button } from "@/shared/ui/button"

export function AddPaymentForm({ invoiceId }: { invoiceId: string }) {
  const { t } = useTranslation("ar")
  const create = useCreatePaymentMutation()
  const [amount, setAmount] = useState("")

  const onFormSubmit = async (e: FormEvent): Promise<void> => {
    e.preventDefault()
    if (!amount || Number(amount) <= 0) return
    await create.mutateAsync({ invoiceId, amount_cents: Math.round(Number(amount) * 100) })
    setAmount("")
  }

  return (
    <form action={`/api/ar/payments/${invoiceId}`} method="post" onSubmit={onFormSubmit} className="space-y-3">
      <label htmlFor="amount" className="text-sm font-medium">
        {t("ar:payment.amount")}
      </label>
      <input
        id="amount"
        name="amount"
        value={amount}
        onChange={(e) => setAmount(e.target.value)}
        className="w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
      />
      <Button type="submit" disabled={create.isPending}>
        {create.isPending ? t("common:processing") : t("ar:payment.submit")}
      </Button>
    </form>
  )
}
```
The native form action + method provide a baseline POST; `onSubmit` + `preventDefault` enhance it to run the client mutation with optimistic/disabling state. Non-JS users still submit; JS users get the enhanced flow.

**Complex — wrong**
```tsx
export function AddPaymentForm({ invoiceId }: { invoiceId: string }) {
  const create = useCreatePaymentMutation()
  const [amount, setAmount] = useState("")
  return (
    <div className="space-y-3">
      <input aria-label="Amount" value={amount} onChange={(e) => setAmount(e.target.value)} />
      <button type="button" onClick={() => void create.mutateAsync({ invoiceId, amount_cents: Number(amount) * 100 })}>
        Record payment
      </button>
    </div>
  )
}
```
Why it fails: a `<div>` container, a bare `type="button"`, and a `Mutation` call with no underlying `<form>`/`action`/`method`. The server-side record-payment request exists only as a client-side mutation reachable when JS runs; there is no native element or URL acting as the baseline.

---

### §3 — Enhance iteratively rather than building the same feature two independent ways for JS and non-JS users.

**Simple — right**
```html
<a href="#filters">Show filters</a>
```
The anchor is a real URL fragment; clicking toggles an inline `<details>` region. JavaScript only *sweetens* this by adding smooth scrolling or animation — it reuses the same element and behavior rather than building a second path.

**Simple — wrong**
```html
<div id="js-only-filters"><!-- rendered by JS --></div>
<div id="noscript-filters">
  <details><summary>Filters</summary></details>
</div>
```
Why it fails: this is the same feature (filters) implemented two independent ways — a JS-rendered div and a `<noscript>` copy. Both must be kept in sync, sized, styled, and tested separately; the two implementations drift and one always falls behind. The rule says enhance *one* thing iteratively, not fork it.

**Complex — right**
One component whose baseline is the native anchor, with `Link` from `react-router` used as the progressive enhancement (same href, added client-side navigation):
```tsx
// features/quotes/components/quote-link.tsx (representative)
import { useTranslation } from "react-i18next"
import { Link } from "react-router" // from react-router 8.3

interface Props {
  quoteId: string
  number: number
  clientName: string
}

export function QuoteLink({ quoteId, number, clientName }: Props) {
  const { t } = useTranslation("quotes")
  return (
    // <Link> renders a real <a href> — the URL is the baseline.
    <Link
      to={`/quotes/${quoteId}`}
      className="text-sm font-medium text-primary hover:underline"
      aria-label={t("quotes:open_quote", { number, clientName })}
    >
      QT-{number} — {clientName}
    </Link>
  )
}
```
There is one element: an anchor whose `href` is the URL. The enhancement (SPA navigation, no full page reload) is layered on *the same* `<a>` by `react-router`'s `Link`. No parallel JS-only and non-JS copies exist.

**Complex — wrong**
```tsx
export function QuoteRow({ quoteId, number, clientName }: Props) {
  const navigate = useNavigate()
  return (
    <div className="flex items-center gap-2">
      <button
        type="button"
        onClick={() => navigate(`/quotes/${quoteId}`)}
        className="text-white underline"
      >
        QT-{number}
      </button>
      <noscript>
        <a href={`/quotes/${quoteId}`}>QT-{number}</a>
      </noscript>
    </div>
  )
}
```
Why it fails: the JS path is a `<button type="button">` calling `useNavigate`, and the non-JS path is a separate `<noscript><a>` rendered only when scripts are absent. Two independent implementations of the same navigation must be maintained in lockstep — exactly the duplication §3 forbids. The single native anchor should be the one element, enhanced once.

---

### §4 — Treat the potential absence of JavaScript (until it loads) as the default, since it is not guaranteed at first paint.

**Simple — right**
```html
<noscript><meta http-equiv="refresh" content="0; url=/quote?fallback=1" /></noscript>
```
The page is authored assuming JS may be absent at first paint, and offers a working non-JS escape even before any script runs. CSS/media content renders fine regardless.

**Simple — wrong**
```html
<head>
  <link rel="stylesheet" href="app.css" />
</head>
<body>
  <div id="root"></div>
</body>
```
Why it fails: the entire UI is one empty `#root` div meant to be populated by React. Until the JS loads (which is not guaranteed at first paint), the user sees a blank page — progressive enhancement was never considered. Content must exist before the enhancement mounts.

**Complex — right**
The app shell renders real content server-side (or as static HTML) and only hydrates, so the page is not blank while the bundle loads — matching a component that renders its actual data container and defers only enrichment:
```tsx
// app/main.tsx (representative, real entry shape)
import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import { QueryClient, QueryClientProvider } from "@tanstack/react-query"
import { Route, Router } from "react-router/dom"
import { App } from "./app"

const queryClient = new QueryClient({
  defaultOptions: { queries: { staleTime: 60_000 } },
})

const root = document.getElementById("root")
if (root && root.innerHTML.trim().length > 0) {
  // Root already carries SSR'd / static markup — hydrate, don't wipe it.
  createRoot(root).hydrateRoot(
    <StrictMode>
      <QueryClientProvider client={queryClient}>
        <Router>
          <Route path="/" element={<App />} />
        </Router>
      </QueryClientProvider>
    </StrictMode>,
  )
}
```
The baseline content is in the `#root` innerHTML before any script executes; React `hydrateRoot` only layers interactivity. If JS is slow or absent, the content is already on screen — the absence of JS is treated as the default until hydration confirms otherwise.

**Complex — wrong**
```tsx
// app/main.tsx
import { StrictMode } from "react"
import { createRoot } from "react-dom/client"

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
```
Why it fails: `createRoot(...).render` unconditionally *supplants* the container — any pre-existing static content is thrown away and replaced by whatever React produces. At first paint, before the module graph resolves, `<div id="root">` is empty and the user gets a blank screen. §4 demands the content exist independent of JS; this render call assumes JS is present and throws away the baseline.
