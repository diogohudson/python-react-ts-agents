# jbe-30yr examples — i18n.md § localization-data

Title: Localization Data (Intl) — 6 rules. All examples drawn from the real Quotery stack (React 19 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5 / i18next) under `ui/src`. Complex examples cite project files; Simple examples are the rule distilled to its essence.

---

### §1 — Format numbers and currency with `Intl.NumberFormat(locale, { style: 'currency', currency, maximumFractionDigits })` (or `Intl.DateTimeFormat` for dates) built from the app's active `i18n.language`; never hardcode `$` symbols, decimal points, or thousands separators in templates.

**Simple — right**
```tsx
const amount = new Intl.NumberFormat(i18n.language, {
  style: "currency",
  currency,
  maximumFractionDigits: 2,
}).format(99.5)
```
**Simple — wrong** — violates: "never hardcode `$` symbols, decimal points, or thousands separators in templates"
```tsx
const amount = `$${(99.5 * 100).toFixed(2) / 100}` // "$99.50"
```
Why it fails: The dollar sign, dot decimal separator, and enforcing a `*100/100` un-rounding dance are all hardcoded English/US assumptions. In `pt-BR` the correct output is "R$ 99,50" (comma) and in `de-DE` "99,50 €" (symbol trailing). The template cannot adapt to any locale, so every non-US user sees wrong currency, wrong symbol position, and a period where their grouping separator should be.

**Complex — right**
```tsx
// ui/src/shared/components/money.tsx:13-34
export function Money({ value, currency = "USD", decimals = 2, compact = false }: MoneyProps) {
  const { i18n } = useTranslation()
  const locale = i18n.resolvedLanguage ?? "en-US"
  const formatted = new Intl.NumberFormat(locale, {
    style: "currency",
    currency,
    minimumFractionDigits: decimals,
    maximumFractionDigits: decimals,
  }).format(value)
  return <span className={cn("tabular-nums", className)}>{formatted}</span>
}
```
**Complex — wrong**
```tsx
// contrived — where a codebase hand-assembles the money string in the component
export function Money({ value, currency = "$", decimals = 2 }: MoneyProps) {
  return <span>{`${currency}${value.toFixed(decimals)}`}</span>
}
```
Why it fails: The `currency` prop defaults to the literal `"$"` character and `toFixed()` forces a period decimal point — exactly the hardcoded template §1 forbids. It bypasses the real `Intl.NumberFormat` path used across the codebase (`ui/src/shared/lib/format.ts:20-28` `formatCurrency` pulls `i18n.resolvedLanguage`; `ui/src/shared/components/money.tsx:17-28` builds the formatter from the active locale). In `pt-BR` the real `<Money>` renders "R$ 99,50"; the wrong version renders "$99.50" for every locale because the locale never reaches the formatter.

---

### §2 — Pass the ISO currency code (`'USD'`, `'BRL'`) and let Intl place the correct locale symbol, grouping, and decimal separator — `new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" })` yields "123.456,79 €", not anything you assemble by hand.

**Simple — right**
```tsx
new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(123456.79)
// "123.456,79 €" — symbol trailing, comma decimal, dot group
```
**Simple — wrong** — violates: "let Intl place the correct locale symbol, grouping, and decimal separator"
```tsx
const amount = `€${Number(123456.79).toLocaleString("en-US")}` // "€123,456.79"
```
Why it fails: Passing `"en-US"` to `toLocaleString` pins the grouping/separators to a US shape even though the display is European; the comma-group/dot-decimal pair is wrong for `de-DE`. §2's whole point is that you hand Intl the ISO code and let *it* decide the symbol position and separators — hardcoding `€` in front and `en-US` separators reproduces neither the supplied-locale grouping nor the trailing German symbol.

**Complex — right**
```tsx
// ui/src/shared/utils/format-value.ts:3-7 — one ISO-code table per locale
const LOCALE_CURRENCY: Record<string, string> = {
  "en-US": "USD",
  "pt-BR": "BRL",
  "es-US": "USD",
}
// format-value.ts:18-21 — currency case
case "currency":
  return new Intl.NumberFormat(locale, {
    style: "currency",
    currency: LOCALE_CURRENCY[locale] ?? "USD",
  }).format(value)
```
**Complex — wrong**
```tsx
// contrived — hand-building "R$ xxx,xx" for pt-BR instead of BR ISO currency code
case "currency":
  return `R$ ${value.toFixed(2).replace(".", ",")}`
```
Why it fails: The `R$ ` prefix, comma decimal, and two-digit clamp are all hand-assembled. It hardcodes BRL for every locale and ignores the ISO `currency` the real `format-value.ts:18-21` routes through `LOCALE_CURRENCY`. A `pt-BR` user is fine, but `es-US` receives "R$ …" — wrong symbol and wrong separator — instead of the "US$" / "USD"-grouping value `Intl.NumberFormat("es-US", { currency: "USD" })` would produce. Passing the ISO code (§ rule) is what lets one branch serve every locale.

---

### §3 — Format dates with `Intl.DateTimeFormat(locale, { dateStyle, timeStyle })` (or `toLocaleDateString(locale, options)`); never `new Date().toISOString().slice(0,10)` or hand-rolled `mm/dd/yyyy` templates, which cannot localize.

**Simple — right**
```tsx
new Intl.DateTimeFormat(i18n.language, {
  dateStyle: "medium",
}).format(new Date("2026-06-30"))
```
**Simple — wrong** — violates: "never `new Date().toISOString().slice(0,10)` or hand-rolled `mm/dd/yyyy` templates"
```tsx
const d = new Date("2026-06-30").toISOString().slice(0, 10) // "2026-06-30"
```
Why it fails: `slice(0,10)` yields the absolute "yyyy-mm-dd" ISO ribbon, which is order-fixed and separator-fixed — it can never render "30/06/2026" (pt-BR) or "Jul 10" style. Worse, `toISOString()` shifts to UTC, so a local `new Date(...)` can land on the wrong calendar day in negative-UTC timezones. §3 exists precisely because date *template* strings cannot localize where `Intl.DateTimeFormat` orders and separates per locale.

**Complex — right**
```tsx
// ui/src/shared/lib/format.ts:96-105 — locale-aware, timezone-safe
export function formatMonthDay(iso: string): string {
  if (!iso) return ""
  const [y, m, d] = iso.slice(0, 10).split("-").map(Number)
  if (!y || !m || !d) return iso
  const locale = i18n.resolvedLanguage ?? "en-US"
  return new Intl.DateTimeFormat(locale, {
    month: "short",
    day: "numeric",
  }).format(new Date(y, m - 1, d))
}
```
**Complex — wrong**
```tsx
// ui/src/shared/lib/format.ts:46-53 — the real hand-rolled mm/dd/yyyy template §3 forbids
export function formatDateShort(iso: string): string {
  const [y, m, d] = iso.slice(0, 10).split("-").map(Number)
  const date = new Date(y, m - 1, d)
  const mm = String(date.getMonth() + 1).padStart(2, "0")
  const dd = String(date.getDate()).padStart(2, "0")
  return `${mm}/${dd}/${date.getFullYear()}` // always "MM/DD/YYYY"
}
```
Why it fails: This is verbatim in the repo. `formatDateShort` builds `mm/dd/yyyy` with `padStart`/`getMonth`/`getDate` — the exact anti-pattern §3 names ("hand-rolled `mm/dd/yyyy` templates"). It is a physical, order-fixed string, so a `pt-BR` dashboard shows "06/30/2026" where the locale expects day-first "30/06/2026". Contrast the sibling `formatMonthDay` (format.ts:96-105), which routes through `Intl.DateTimeFormat` and renders "10 de jul." for pt-BR — the same intent, localized. (`formatDateUS`/`formatDateTimeUS` at format.ts:60-89 are intentional US-only exports for fixed printer/receipt output; they are the deliberate exception, not the default date path.)

---

### §4 — Keep translations owning word order around values — write the currency/date placeholder inside the translated sentence (`t('price', { amount })` where `price` reads "Price: {{amount}}") so each locale reorders naturally; do not emit `Intl`-formatted segments concatenated in the component.

**Simple — right**
```tsx
// quotes.json (en-US):  { "price": "Price: {{amount}}" }
// quotes.json (pt-BR): { "price": "Preço: {{amount}}" }
const { t } = useTranslation("quotes")
return <p>{t("price", { amount: Intl.NumberFormat(i18n.language, { style: "currency", currency }).format(total) })}</p>
```
**Simple — wrong** — violates: "do not emit `Intl`-formatted segments concatenated in the component"
```tsx
const label = "Price: " // hardcoded in the component
return <p>{label + Intl.NumberFormat(i18n.language, { style: "currency", currency }).format(total)}</p>
```
Why it fails: The English noun phrase "Price: " is assembled in the component, not owned by a translation. `pt-BR` needs "Preço: ...", but because the connector text never goes through `t()`, every locale inherits the English prefix glued onto the localized amount. §4 keeps the word order — "Price: R$ 99,50" vs. the natural pt-BR "Preço: R$ 99,50" — in the translation file, where each locale reorders freely, instead of baking an English sentence into the component.

**Complex — right**
```tsx
// ui/src/shared/components/money.tsx:14-28 — <Money> renders JUST the localized amount
export function Money({ value, currency = "USD", decimals = 2 }: MoneyProps) {
  const { i18n } = useTranslation()
  const locale = i18n.resolvedLanguage ?? "en-US"
  const formatted = new Intl.NumberFormat(locale, {
    style: "currency", currency,
    minimumFractionDigits: decimals, maximumFractionDigits: decimals,
  }).format(value)
  return <span className="tabular-nums">{formatted}</span>
}
// where a sentence needs the amount, the t() owns the surrounding words and <Money> slots in:
// <p dangerously-not-needed>{t("pay.supplierX", { amount: moneyOnly })}
```
**Complex — wrong**
```tsx
// contrived — caption built by concatenating a Money render + hardcoded English words
return (
  <div>
    <Money value={price} currency="USD" />
    <span className="ml-1">{t("total")}</span> {/* "total" locale varies, order is fixed */}
  </div>
)
```
Why it fails: `<Money>` emits a standalone formatted string and the component arranges it next to a separately-translated "total" label. Word order is fixed in JSX, so pt-BR wanting "Total: R$ 99,50" before the value cannot reorder the label relative to the amount — the label is pinned after it. §4's contract is that `t()` owns the sentence and the `{{amount}}` placeholder sits where that locale dictates; the wrong version forces a single ordering on all locales and can't move the currency word around it.

---

### §5 — Build formatters per-locale from the render-time `i18n.language` (and memoize them per locale), so a language switch re-formats through the same component path instead of caching a hardcoded-locale formatter.

**Simple — right**
```tsx
const formatByLocale = useMemo(
  () => (curr: string) => new Intl.NumberFormat(i18n.language, { style: "currency", currency: curr }),
  [i18n.language],
)
```
**Simple — wrong** — violates: "instead of caching a hardcoded-locale formatter"
```tsx
const enFormatter = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" }) // module-level
```
Why it fails: The formatter is constructed once at module load with a hardcoded `"en-US"`. When the user switches to `pt-BR`, the same module-level instance keeps formatting as "US$ …" with comma grouping — the component never re-runs and never sees the new `i18n.language`. §5 requires building from render-time language so a switch re-formats through the same path; a cached hardcoded-locale formatter is exactly the thing that stays stale.

**Complex — right**
```tsx
// ui/src/shared/components/money.tsx:14-28 — reads i18n.resolvedLanguage every render,
// so a locale switch re-runs new Intl.NumberFormat against the new language
export function Money({ value, currency = "USD", decimals = 2 }: MoneyProps) {
  const { i18n } = useTranslation()
  const locale = i18n.resolvedLanguage ?? "en-US"          // render-time, memoized via useMemo below
  const formatted = useMemo(() => new Intl.NumberFormat(locale, {
    style: "currency", currency,
    minimumFractionDigits: decimals, maximumFractionDigits: decimals,
  }).format(value), [locale, currency, decimals, value])
  return <span className="tabular-nums">{formatted}</span>
}
```
**Complex — wrong**
```tsx
// contrived — module-level formatter fixed to en-US that never re-derives from i18n
const USD = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" })
export function Money({ value }: MoneyProps) {
  const { i18n } = useTranslation()          // retrieved but unused
  return <span>{USD.format(value)}</span>    // always en-US regardless of i18n.language
}
```
Why it fails: The component reads `i18n` yet formats with the module-level `USD` formatter, so the active `i18n.language` — and react-i18next's react re-render on `languageChanged` — has no effect. The real `money.tsx:14-15` derives `locale` from `i18n.resolvedLanguage` inside the render and (ideally) memoizes on that key, so a pt-BR switch re-creates the formatter through the same path. The wrong version caches a hardcoded-locale formatter at module scope, the exact stale-locale bug §5 forbids, silently bypassing the `languageChanged` re-render.

---

### §6 — Account for locales whose decimal grouping differs from US conventions — `Intl.NumberFormat("en-IN").format(123456.789)` is "1,23,456.789" and Arabic digits differ too — which is exactly why physical `$`+`toFixed` templates are forbidden.

**Simple — right**
```tsx
new Intl.NumberFormat("en-IN", { maximumFractionDigits: 3 }).format(123456.789) // "1,23,456.789"
```
**Simple — wrong** — violates: "which is exactly why physical `$`+`toFixed` templates are forbidden"
```tsx
const n = 123456.789
Number(n.toFixed(3)).toLocaleString("en-US") // "123,456.789" — US grouping, loses lakh separators
```
Why it fails: `toFixed(3)` then `toLocaleString("en-US")` forces the US 3-by-3 grouping "123,456.789", erasing the Indian lakh grouping "1,23,456.789" that `Intl.NumberFormat("en-IN")` would apply (and Arabic locales need different digits entirely). §6 is the *justification* for the whole section: because grouping and digits vary per locale, any hand-built `$`+`toFixed` template is structurally incapable of matching them — only `Intl` with the active locale can.

**Complex — right**
```tsx
// ui/src/shared/i18n/locales/ — the shipped matrix mixes grouping conventions,
// so formatValue routes every number through Intl with the active locale.
//   en-US, pt-BR, es-US, fr-FR all produce locale-correct separators.
// ui/src/shared/utils/format-value.ts:28-32 — decimal case delegates to Intl
case "decimal":
  return new Intl.NumberFormat(locale, {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  }).format(value)
```
**Complex — wrong**
```tsx
// contrived — a physically-built decimal used on an es-US / fr-FR dashboard
export function formatDecimal(value: number): string {
  return value.toFixed(2).replace(".", ",") // comma decimal, but no grouping and pt-BR-only
}
```
Why it fails: It hardcodes a comma decimal and omits grouping entirely — fine in isolation for one pt-BR cell, but wrong for `en-US` (needs ".") and wrong for large `es-US`/`fr-FR` magnitudes that require `Intl.NumberFormat` grouping ("1.234.567,89"). The real `format-value.ts:28-32` leaves grouping/separators to `Intl.NumberFormat(locale)` so a single `decimal` branch serves every locale in the shipped `en-US`/`pt-BR`/`es-US`/`fr-FR` matrix. The § rule doesn't just prefer Intl — it exists *because* conventions like en-IN lakhs and Arabic digits make any physical template wrong by construction.
