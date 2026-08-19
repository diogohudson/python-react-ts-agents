# jbe-30yr examples — i18n.md § namespaces-and-lazy-loading

> Grounding: the quotery.io `ui` app. Its real i18n set-up (`ui/src/shared/i18n/index.ts`) ships a monolithic bundle: it `import`s every namespace for every locale (en-US, pt-BR, es-US, fr-FR) into one `resources` object and inits i18next with `ns: [...NAMESPACES]`. The code comment at `ui/src/shared/i18n/index.ts:7-8` even admits this: "Eagerly import every namespace × locale — the whole app is loaded in one bundle anyway; code-splitting namespaces is a future optimization." So §1, §4 and §6 describe the exact anti-pattern this file currently exhibits; the "right" blocks show the target state. §2 (scoped `useTranslation(ns)`) is what the app already does correctly — see `ui/src/app/layout/past-due-banner.tsx:70` (`useTranslation("billing")`).

### §1 — Split translation resources into per-feature namespaces (`checkout`, `billing`, `quote`) and load each through the backend on demand, instead of one monolithic `translation` namespace that blocks every locale.

**Simple — right**

Every feature owns a namespace and i18next loads that namespace only when a component asks for it:

```ts
// i18n.ts — single locale, one namespace loaded on demand via the HTTP backend
import i18n from "i18next"
import Backend from "i18next-http-backend"

void i18n.use(Backend).init({
  fallbackLng: "en",
  ns: ["common", "billing", "quote"],
  defaultNS: "common",
  backend: {
    loadPath: "/locales/{{lng}}/{{ns}}.json",
  },
})
```

**Simple — wrong** — violates: "one monolithic `translation` namespace that blocks every locale"

```ts
import i18n from "i18next"

// One giant namespace holding every screen's strings, shipped whole.
const resources = {
  en: { translation: { billingTitle: "Billing", quoteTitle: "Quote" } },
  es: { translation: { billingTitle: "Facturación", quoteTitle: "Cotización" } },
}
void i18n.init({ resources, lng: "en" })
```

Why it fails: there is a single `translation` namespace, so there is no way to load `billing` in isolation or defer `quote`. The moment i18n initializes, the whole locale bundle is present in memory and any future feature grows the same blob, so every locale's strings block every visit — the opposite of per-feature on-demand loading.

**Complex — right**

Replace the eager `import` wall in `ui/src/shared/i18n/index.ts` with an i18next HTTP backend that fetches only `{{lng}}/{{ns}}.json` when a namespace is first requested, and keep the per-feature namespace list that the app already uses:

```ts
import i18n from "i18next"
import Backend from "i18next-http-backend"
import { initReactI18next } from "react-i18next"
import { DEFAULT_LOCALE, SUPPORTED_LOCALES, type Locale } from "./types"
import { readLocaleCookie } from "./cookie"
import { fromBrowserLanguage } from "./detect"

export const NAMESPACES = [
  "common", "nav", "errors", "billing", "quote", "client_portal",
] as const

const initialLocale: Locale =
  readLocaleCookie() ?? fromBrowserLanguage() ?? DEFAULT_LOCALE

void i18n
  .use(Backend)
  .use(initReactI18next)
  .init({
    fallbackLng: DEFAULT_LOCALE,          // §6 fallback, not eager pre-shipping
    supportedLngs: [...SUPPORTED_LOCALES],
    lng: initialLocale,
    ns: [...NAMESPACES],
    defaultNS: "common",
    backend: {
      loadPath: "/locales/{{lng}}/{{ns}}.json", // fetched on demand
    },
  })
```

**Complex — wrong**

The current production file `ui/src/shared/i18n/index.ts:7-54` hard-imports every en-US namespace; `:58-105` every pt-BR namespace; `:107-154` every es-US namespace; `:156-203` every fr-FR namespace; and reassembles them all into one `resources` object at `:217-346` before calling `.init({ resources, ... })` at `:359-370`. That is ~48 namespaces × 4 locales pulled into the first bundle with no backend and no on-demand loading.

Why it fails: `ui/src/shared/i18n/index.ts:359-370` passes the fully assembled `resources` map to `.init`, so i18next resolves `billing`, `quote`, and every other namespace synchronously in the initial payload. There is no `i18next-http-backend` and no `loadPath`, so nothing can be deferred; adding any feature ships its strings to every user regardless of the page they hit and regardless of locale. The `resources` map is the concrete, currently-shipping manifestation of this rule's violation.

### §2 — Call `useTranslation(ns)` with the namespace(s) the component actually needs; a namespace-aware `t` keeps plain `t('key')` lookups scoped to that namespace rather than falling through globally.

**Simple — right**

```tsx
import { useTranslation } from "react-i18next"

export function BillingSummary() {
  const { t } = useTranslation("billing")
  return <p>{t("card.number")}</p>
}
```

`t("card.number")` looks up `billing.card.number`, not the default namespace.

**Simple — wrong** — violates: "a namespace-aware `t` keeps plain `t('key')` lookups scoped to that namespace rather than falling through globally"

```tsx
import { useTranslation } from "react-i18next"

export function BillingSummary() {
  const { t } = useTranslation() // no namespace → default namespace
  return <p>{t("card.number")}</p>
}
```

Why it fails: `useTranslation()` with no argument hard-pins the default namespace, so `t("card.number")` is resolved against `common.card.number` — not `billing.card.number`. The key either silently misses (falling through to fallback/raw key) or collides with a same-named `common` key; the component's strings are not scoped to the feature they belong to, defeating §1's per-feature split.

**Complex — right**

The quotery app already scopes `t` to the feature namespace at the call site — `ui/src/app/layout/past-due-banner.tsx:70`:

```tsx
// ui/src/app/layout/past-due-banner.tsx:70
import { useTranslation } from "react-i18next"

export function PastDueBanner() {
  const { t } = useTranslation("billing")
  return (
    <div className="flex items-center justify-between gap-4 px-4 py-3">
      <p>{t("pastDue.message")}</p>
      <button type="button" className="text-sm font-medium text-link underline">
        {t("pastDue.resolveLink")}
      </button>
    </div>
  )
}
```

Because `billing` is passed, every bare key resolves under `billing.*`.

**Complex — wrong**

```tsx
// ui/src/app/layout/past-due-banner.tsx:70 (hypothetical regression)
import { useTranslation } from "react-i18next"

export function PastDueBanner() {
  const { t } = useTranslation() // loses the "billing" ns scope
  return (
    <div className="flex items-center justify-between gap-4 px-4 py-3">
      <p>{t("billing.pastDue.message")}</p>          {/* ns pulled in by hand */}
      <button type="button" className="...">
        {t("billing.pastDue.resolveLink")}
      </button>
    </div>
  )
}
```

Why it fails: dropping the `"billing"` argument makes `t` fall back to `defaultNS` (`common` — `ui/src/shared/i18n/index.ts:367`), forcing the author to prefix every lookup with `billing.`. That manual prefix is exactly what §2's `keyPrefix`/`ns`-scoped `t` exists to remove; it re-introduces the dotted-prefix repetition the rule forbids and silently breaks if a prefixed key is ever mistyped.

### §3 — Gate rendering on translations being ready — with `useSuspense: false` use the `ready` boolean to render a loading state, and with Suspense wrap in `<Suspense fallback>`; never assume translations are present on the first render (that is what triggers spurious `saveMissing` writes).

**Simple — right**

```tsx
import { useTranslation } from "react-i18next"

export function BillingCard() {
  const { t, ready } = useTranslation("billing", { useSuspense: false })
  if (!ready) return <Skeleton className="h-6 w-40" />
  return <p>{t("card.numberLabel")}</p>
}
```

**Simple — wrong** — violates: "never assume translations are present on the first render (that is what triggers spurious `saveMissing` writes)"

```tsx
import { useTranslation } from "react-i18next"

export function BillingCard() {
  const { t } = useTranslation("billing", { useSuspense: false })
  return <p>{t("card.numberLabel")}</p> // reads before `ready`
}
```

Why it fails: with `useSuspense: false` the render fires while the namespace may still be loading. Reading `t("card.numberLabel")` before the resource arrives resolves to the raw key (or fallback), and with `saveMissing` enabled that first render is recorded as a "missing" key and written back to the backend — polluting the resource store with a key that only looked absent because the load had not finished.

**Complex — right**

Because the app must not block navigation, gate on the `ready` boolean and render a local spinner only until the feature namespace has loaded (this is the lazy-loaded counterpart to §1):

```tsx
import { useTranslation } from "react-i18next"
import { Button } from "@/components/ui/button"

export function InvoicePayButton({ invoiceId }: { invoiceId: string }) {
  // useSuspense:false — the page shell renders; only this card awaits its ns
  const { t, ready } = useTranslation("billing", { useSuspense: false })
  if (!ready) return <Button disabled className="h-9 animate-pulse" />

  return (
    <Button type="button" onClick={() => void payInvoice(invoiceId)}>
      {t("pay.markPaid")}
    </Button>
  )
}
```

**Complex — wrong**

```tsx
import { useTranslation } from "react-i18next"
import { Button } from "@/components/ui/button"

export function InvoicePayButton({ invoiceId }: { invoiceId: string }) {
  const { t } = useTranslation("billing", { useSuspense: false })
  // No `ready` gate — renders the instant the component mounts.
  return (
    <Button type="button" onClick={() => void payInvoice(invoiceId)}>
      {t("pay.markPaid")}
    </Button>
  )
}
```

Why it fails: `useSuspense: false` means React does not suspend to wait for the namespace, and ignoring the returned `ready` boolean reads `t("pay.markPaid")` at mount time. The first click-able label is the raw key or fallback locale, and if `saveMissing` is on (as §4 of "Key Hygiene" recommends for dev) that eager read is recorded as a phantom missing key for a resource that is simply still in flight — the exact write the rule warns against.

### §4 — Never block the whole app render on all namespaces or all locales being loaded; lazy-load the namespace a feature needs and show a local loading fallback only until that namespace is ready.

**Simple — right**

```tsx
// Only this feature triggers its namespace; the shell renders regardless.
export default function BillingPage() {
  return (
    <Suspense fallback={<BillingSkeleton />}>
      <BillingDetail /> {/* BillingDetail calls useTranslation("billing") */}
    </Suspense>
  )
}
```

**Simple — wrong** — violates: "Never block the whole app render on all namespaces or all locales being loaded"

```tsx
function App() {
  const { t, ready } = useTranslation(ALL_NAMESPACES, { useSuspense: false })
  if (!ready) return <AppSkeleton /> // entire app waits for every ns
  return <RootRoutes />
}
```

Why it fails: gating the whole app on `ready` for every namespace serializes the user experience on the slowest of them. A single stalled `billing` or `quote` load holds up `RootRoutes` and every screen's shell — blocking the entire render on all namespaces is the front-end equivalent of the monolithic bundle §1 prohibits.

**Complex — right**

Keep the app shell independent and scope the Suspense boundary to the feature that needs the namespace:

```tsx
import { Suspense, lazy } from "react"

// BillingDetail uses useTranslation("billing") and is the ONLY importer of that ns.
const BillingDetail = lazy(() => import("@/features/billing/BillingDetail"))

// ui/src/features/billing/BillingLayout.tsx (representative)
export function BillingLayout() {
  return (
    <div className="mx-auto w-full max-w-5xl space-y-6 px-4 sm:px-6">
      <Suspense fallback={<BillingSkeleton />}>   {/* local, not app-wide */}
        <BillingDetail />
      </Suspense>
    </div>
  )
}
```

Only while `billing` is in flight does the local `BillingSkeleton` show; nav, layout, and every other feature render immediately.

**Complex — wrong**

```tsx
// ui/src/app/PortalApp.tsx:23 (representative regression) — gating the portal root
import { useTranslation } from "react-i18next"

export function PortalApp() {
  const { ready } = useTranslation(ALL_NAMESPACES, { useSuspense: false })
  if (!ready) return <FullScreenLoader />
  return <PortalContent /> // every portal route waits on every namespace
}
```

Why it fails: `ready` is forced to become `true` only after every namespace resolves, so the portal's first screen is blank until `billing`, `quote`, `client_portal`, and all the rest finish — even a route that only needs `client_portal`. That blocks the whole app render on all namespaces, which is precisely what §4 forbids; a local Suspense boundary per feature is the correct scope.

### §5 — Keep every supported locale populated for every namespace — for the shipped set (en-US, pt-BR, es-US) all translation files must contain the same keys so no locale silently falls back; an unpopulated locale renders the fallback/raw key.

**Simple — right**

```json
// locales/pt-BR/billing.json
{ "pay": { "markPaid": "Marcar como pago" } }
```

```json
// locales/es-US/billing.json — same key, translated
{ "pay": { "markPaid": "Marcar como pagada" } }
```

```json
// locales/en-US/billing.json — same key, source
{ "pay": { "markPaid": "Mark as paid" } }
```

**Simple — wrong** — violates: "an unpopulated locale renders the fallback/raw key"

```json
// locales/pt-BR/billing.json — key missing that the other locales have
{ "pay": { } }
```

```json
// locales/es-US/billing.json — key present
{ "pay": { "markPaid": "Marcar como pagada" } }
```

Why it fails: for locale `pt-BR`, `t("pay.markPaid")` has no string, so i18next silently falls back to the fallback locale (`en-US`) or renders the raw key `pay.markPaid`. The pt-BR user sees English or a raw key instead of Portuguese — a silent population gap that no compile error surfaces.

**Complex — right**

The quotery app ships en-US, pt-BR, es-US (plus fr-FR) and must keep the key sets in sync across all of them. The durable check is a mechanical diff of the key sets per namespace — not eyeballing:

```bash
# ui/scripts/check-i18n-consistency.mjs (script the repo already relies on)
for ns in common billing quote client_portal; do
  en=$(for k in $(jq -r 'paths(scalars) | join(".")' "ui/src/shared/i18n/locales/en-US/$ns.json"); do echo "$k"; done | sort)
  pt=$(for k in $(jq -r 'paths(scalars) | join(".")' "ui/src/shared/i18n/locales/pt-BR/$ns.json"); do echo "$k"; done | sort)
  es=$(for k in $(jq -r 'paths(scalars) | join(".")' "ui/src/shared/i18n/locales/es-US/$ns.json"); do echo "$k"; done | sort)
  comm -3 <(echo "$en") <(echo "$pt") && echo "pt-BR/$ns out of sync"
  comm -3 <(echo "$en") <(echo "$es") && echo "es-US/$ns out of sync"
done
```

If a new key lands in en-US `billing.json`, the same key must land in pt-BR and es-US before the locale ships.

**Complex — wrong**

```tsx
// ui/src/features/billing/InvoicePayButton.tsx
import { useTranslation } from "react-i18next"

export function InvoicePayButton() {
  const { t } = useTranslation("billing")
  return <Button>{t("pay.markPaid")}</Button>
}
```

```json
// ui/src/shared/i18n/locales/es-US/billing.json — the new key was only added to en-US
{ "pay": { } }
```

Why it fails: `t("pay.markPaid")` was added to `en-US/billing.json` but never back-filled into `es-US/billing.json` (and the rest of the shipped set). The es-US user renders the fallback locale or the raw `pay.markPaid` key because the es-US namespace lacks the key, and the per-locale key-set diff in the repo's consistency check would flag the `billing` namespace as out of sync — the silent fallback §5 forbids across the en-US / pt-BR / es-US set.

### §6 — Load only the active locale's resource and rely on fallback to a default locale for missing segments, rather than shipping every language's strings up front on every page.

**Simple — right**

```ts
import i18n from "i18next"
import Backend from "i18next-http-backend"

void i18n
  .use(Backend)
  .init({
    fallbackLng: "en",
    lng: navigator.language.startsWith("es") ? "es" : "en",
    backend: { loadPath: "/locales/{{lng}}/{{ns}}.json" },
  })
```

Only the active language's JSON is fetched; anything absent falls back to `en`.

**Simple — wrong** — violates: "shipping every language's strings up front on every page"

```ts
const resources = {
  en: { nav: { title: "Account" } },
  es: { nav: { title: "Cuenta" } },
  pt: { nav: { title: "Conta" } },
}

void i18n.init({ resources, lng: "es" })
```

Why it fails: `pt`, `en`, and `es` strings are all in the initial bundle even though the user chose `es` and will never see `pt` this session. Every visitor downloads every language's strings on every page load, so the payload grows linearly with the number of languages even though only one is active — the eager shipping §6 says to avoid.

**Complex — right**

The correct Quotery target is the same lazy backend from §1: `loadPath` fetches only the active locale's namespace files (en-US, pt-BR, or es-US) and `fallbackLng` covers missing segments:

```ts
// ui/src/shared/i18n/index.ts (target state)
import i18n from "i18next"
import Backend from "i18next-http-backend"
import { initReactI18next } from "react-i18next"
import { DEFAULT_LOCALE, SUPPORTED_LOCALES, type Locale } from "./types"
import { readLocaleCookie } from "./cookie"
import { fromBrowserLanguage } from "./detect"

const initialLocale: Locale =
  readLocaleCookie() ?? fromBrowserLanguage() ?? DEFAULT_LOCALE

void i18n
  .use(Backend)
  .use(initReactI18next)
  .init({
    lng: initialLocale,                    // only this locale is fetched
    supportedLngs: [...SUPPORTED_LOCALES], // en-US, pt-BR, es-US
    fallbackLng: DEFAULT_LOCALE,           // missing segments → en-US
    ns: ["common", "billing", "quote", "client_portal"],
    defaultNS: "common",
    backend: { loadPath: "/locales/{{lng}}/{{ns}}.json" },
  })
```

**Complex — wrong**

The current production file `ui/src/shared/i18n/index.ts` does the opposite: `resources` at `:217-346` is populated with the eagerly-imported JSON for **en-US, pt-BR, es-US and fr-FR** (imports at `:7-203`), and `.init({ resources, ... })` at `:359-370` hands all four locales to the bundle up front. A user on en-US still downloads the entire pt-BR, es-US and fr-FR tree on the first request.

Why it fails: the `resources` map statically embeds every locale's strings into the initial JS payload with no `loadPath`, so there is no mechanism to fetch only the active locale. Any page load ships all four languages regardless of `readLocaleCookie()` / `fromBrowserLanguage()` outcome — bloating first-paint and defeating the default-locale fallback model §6 prescribes. The `resources`-object approach is precisely the "shipping every language's strings up front" anti-pattern; a `{{lng}}`-parameterized backend load path and `fallbackLng` are the fix.
