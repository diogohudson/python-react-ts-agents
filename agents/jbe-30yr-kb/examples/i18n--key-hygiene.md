# jbe-30yr examples — i18n.md § key-hygiene

Section: "Key Hygiene" — Examples: `examples/i18n--key-hygiene.md`
Stack used in the Complex examples (matches `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui`): React 19, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI.

---

### §1 — Name translation keys by feature/role (`checkout.submit`, `billing.card.number`) — never by the English surface text (`'Submit order'`); visual-text keys break when copy changes and cannot read naturally in other languages.

**Simple — right**
```json
{
  "checkout": {
    "submit": "Place order",
    "cart": { "empty": "Your cart is empty" }
  }
}
```

**Simple — wrong** — violates: "never by the English surface text"
```json
{
  "Place order": "Place order",
  "Your cart is empty": "Your cart is empty"
}
```

Why it fails: The key *is* the English sentence. When marketing changes the copy to "Complete purchase", the key must be renamed in every `t()` call site and every locale resource at once — and in a French or German locale the key no longer reads like a role, so a translator cannot guess what its value is supposed to say. A role key (`checkout.submit`) survives copy edits untouched and reads identically across locales.

**Complex — right**
```tsx
// ui/src/features/referral/pages/list.tsx:18,27  (real prefixed feature keys)
const { t } = useTranslation("referral")

<PageHeader
  title={t("referral:page.title", { defaultValue: "Quotery Referral" })}
  description={t("referral:page.description", {
    defaultValue: "Refer a company that becomes a paying Quotery customer and you earn $2,000 USD.",
  })}
/>
```

**Complex — wrong**
```tsx
const { t } = useTranslation("referral")

<PageHeader
  title={t("Quotery Referral")} // key = English surface text
  description={t("Refer a company that becomes a paying Quotery customer and you earn $2,000 USD.")}
/>
```

Why it fails: These keys are whole English sentences. The real file names them by feature/role (`referral:page.title`, `referral:page.description` as dotted, namespace-prefixed keys) so the translator sees a stable identifier ("page.title") instead of a sentence to potentially rewrite. When the referral payout changes from "$2,000 USD" to "$3,000 USD", only the resource value changes — the key and every call site stay the same. Sentence keys force a rename on any copy change and give no role to translate against.

---

### §2 — Expose a single `t()` path per component intent and prefer nested prefixing; reach for `keyPrefix` or `ns`-scoped keys over repeating a long dotted prefix on every `t()` call.

**Simple — right**
```tsx
// One useTranslation, one tns — every call is short and namespaced
const { t } = useTranslation("billing")

t("billing:card.submit")
t("billing:card.number")
t("billing:card.expiry")
```

**Simple — wrong** — violates: "repeating a long dotted prefix on every t() call"
```tsx
const { t } = useTranslation()

t("billing.credit-card.submit")
t("billing.credit-card.expiry-label")
t("billing.credit-card.expiry-placeholder") // note: 3 different prefixes for one intent
```

Why it fails: Every call re-types a long, slightly-varying prefix by hand. One typo (`billing.credit.card...` vs `billing.credit-card...`) and the lookup silently falls back to the raw key; there is no single place that scopes the component. Binding one `t` to the `billing`/ns and reusing the short tail keeps each call a single intent and makes a rename a one-line change.

**Complex — right**
```tsx
// ui/src/features/referral/pages/list.tsx:11  (real ns-scoped t bounded to the feature)
const { t } = useTranslation("referral") // one t, every lookup scoped to "referral"

<PageHeader
  title={t("page.title")}          // short tail, not "referral:page.title" repeated 5x
  description={t("page.description")}
/>
<CardTitle>{t("form.title")}</CardTitle>
<CardDescription>{t("page.tagline")}</CardDescription>
```

**Complex — wrong**
```tsx
import { useTranslation } from "react-i18next"

function ReferralPage() {
  return (
    <>
      {/* Every call repeats the full namespace+path and says where the value lives twice */}
      <PageHeader title={t("referral:page.title")} description={t("referral:page.description")} />
      <CardTitle>{t("referral:form.title")}</CardTitle>
    </>
  )
}
```

Why it fails: Repeating `referral:` on every call couples each line to the namespace spelling, so a namespace rename (`referral` → `referrals`) touches every `t()` in the file. The real component calls `useTranslation("referral")` once and references short tails (`page.title`, `form.title`) so the ns-scoped t resolves them within the one bound namespace — that is the §2 "single t() path with ns-scoped keys" that avoids the repeated prefix.

---

### §3 — Never rely on the raw key string showing to users as a fallback; keep every referenced key populated in all shipped locales, and use a `defaultValue` argument when rendering must not block on a not-yet-populated key.

**Simple — right**
```tsx
const { t } = useTranslation("referral")

<p>{t("page.payout", { defaultValue: "$2,000 USD" })}</p>
```

**Simple — wrong** — violates: "rely on the raw key string showing to users as a fallback"
```tsx
const { t } = useTranslation("referral")

<p>{t("page.payout")}</p> // key "page.payout" absent from en-US -> user sees literally "page.payout"
```

Why it fails: With no `defaultValue` and the key missing from every locale, i18next returns the key itself, and the page renders the raw identifier `page.payout` to real users. A fallback locale does not help if the key is missing everywhere, and `missingKeyHandler` only logs it in dev. The `defaultValue` guarantees a human sentence even while a locale resource is still being populated.

**Complex — right**
```tsx
// ui/src/features/referral/pages/list.tsx:18-21  (real defaultValue on every lookup)
const { t } = useTranslation("referral")

<PageHeader
  title={t("referral:page.title", { defaultValue: "Quotery Referral" })}
  description={t("referral:page.description", {
    defaultValue: "Refer a company that becomes a paying Quotery customer and you earn $2,000 USD.",
  })}
/>
```

**Complex — wrong**
```tsx
const { t } = useTranslation("referral")

<PageHeader
  // No defaultValue: if pt-BR ships before "page.description" is populated, the raw key leaks.
  description={t("referral:page.description")}
/>
```

Why it fails: The real file pairs every `t()` with a `defaultValue` so a missing translation degrades to a readable sentence, never to the raw dotted key. Dropping `defaultValue` means the moment a locale resource is missing that key, the single source of `t()` output becomes the key string itself — the anti-pattern §3 forbids — and it happens silently in production, not in dev, because `saveMissing`/`missingKeyHandler` are dev-time surfaces.

---

### §4 — Turn on `saveMissing` (calls the backend `create` for unrendered keys) and `debug: true` locally so missing keys surface in dev, and treat the missing-key list as a TODO to populate before a locale ships.

**Simple — right**
```ts
i18n.init({
  resources,
  lng: "en",
  debug: true,      // dev: log every resolved/missing lookup
  saveMissing: true, // dev: backfill unknown keys so the list is visible, not silent
})
```

**Simple — wrong** — violates: "so missing keys surface in dev, and treat the missing-key list as a TODO"
```ts
i18n.init({
  resources,
  lng: "en",
  debug: false,       // missing lookups are silent
  saveMissing: false, // no backfill, no surface
})
```

Why it fails: With `debug` and `saveMissing` both off, a typo in a key or a key a new feature forgot to add is invisible — the component just renders the raw key or the fallback locale, and nobody in dev is told a key is missing. The rule's whole point is to make the missing-key list *visible* in development so it becomes a pre-ship TODO; disabling both hides it until the locale ships broken.

**Complex — right**
```ts
// ui/src/shared/i18n/index.ts:359-370 (real init — resources, debug in dev)
void i18n
  .use(initReactI18next)
  .init({
    resources,
    fallbackLng: DEFAULT_LOCALE,
    supportedLngs: [...SUPPORTED_LOCALES],
    lng: initialLocale,
    ns: [...NAMESPACES],
    defaultNS: "common",
    interpolation: { escapeValue: false }, // React already escapes (Interpolation §3 caveat)
    returnNull: false,
  })
```

**Complex — wrong**
```ts
void i18n
  .use(initReactI18next)
  .init({
    resources,
    fallbackLng: DEFAULT_LOCALE,
    lng: initialLocale,
    ns: [...NAMESPACES],
    // debug/saveMissing omitted: a typo like t("page.descripiton") renders silently
    // in dev and ships raw to pt-BR/es-US users.
  })
```

Why it fails: The real init namespaces resources (`ns: [...NAMESPACES]`, `fallbackLng`, `supportedLngs`) so key resolution is scoped and a missing key is a detectable event. Omitting `saveMissing`/`debug` removes the dev surface §4 mandates — a misspelled key (`page.descripiton` instead of `page.description`) resolves to nothing, renders the raw key in every locale, and only surfaces to a user after the locale ships, because dev never logged the miss.

---

### §5 — Enable a `missingKeyHandler`/`parseMissingKeyHandler` (with `saveMissing`) to log or transform missing keys in development instead of silently shipping the key or the fallback locale.

**Simple — right**
```ts
i18n.init({
  resources,
  lng: "en",
  saveMissing: true,
  missingKeyHandler: (_lng, ns, key) => {
    console.warn(`[i18n] MISSING key "${ns}:${key}" — populate before ship`)
  },
})
```

**Simple — wrong** — violates: "instead of silently shipping the key or the fallback locale"
```ts
i18n.init({
  resources,
  lng: "en",
  // no missingKeyHandler, no saveMissing
})
```

Why it fails: There is no handler and no backfill, so a missing key is neither logged nor transformed — it silently resolves to the raw key or the fallback locale string and ships that to users. The handler exists precisely to turn a silent miss into a loud dev signal (a warn, an issue, a transformed placeholder) so the miss cannot ride into a release unnoticed.

**Complex — right**
```ts
// ui/src/shared/i18n/index.ts pattern — a dev-only handler wired to the namespace map
import i18n, { NAMESPACES } from "@/shared/i18n"

if (import.meta.env.DEV) {
  i18n.on("missingKey", (_lngNs, ns, key) => {
    console.warn(`[i18n:${ns}] missing "${key}" — add to the ${ns} resource`)
  })
}
```

**Complex — wrong**
```ts
// Sparse config: no saveMissing, no missingKeyHandler, no namespace-aware listener
void i18n.use(initReactI18next).init({
  resources,
  lng: initialLocale,
  ns: [...NAMESPACES],
})
// A new feature calls t("referral:share.title") before adding the key; nothing logs,
// so en-US renders "referral:share.title" and pt-BR/es-US inherit the raw key.
```

Why it fails: With namespaces declared but no handler, a missing key lives only as a fallback/raw render — never logged, never queued as a backfill. In the real Quotery split (features own a namespace each, `referral`, `billing`, etc.), a miss inside one namespace is silent to the rest of the app. A dev-only `missingKey` listener (or `missingKeyHandler` + `saveMissing`) names the exact namespace+key so the missing-key list is actionable before a locale ships — the minimum §5 demands instead of silently shipping the raw key.
