# jbe-30yr examples — i18n.md § interpolation-and-structure

### §1 — Render dynamic values with `t("key", { name })` and a `{{name}}` placeholder in the translation string — never build sentences by concatenating JS strings around a `t()` result, because concatenation destroys word order and forces translators to add words you already hardcoded.
**Simple — right**
```tsx
function Greet({ recipient }: { recipient: string }) {
  return <p>{t("greeting.hello", { name: recipient })}</p>
}
// locale: "greeting.hello": "Hello, {{name}}!"
```
**Simple — wrong** — violates: "never build sentences by concatenating JS strings around a t() result"
```tsx
function Greet({ recipient }: { recipient: string }) {
  return <p>{"Hello, " + t("greeting.name") + "!"}</p> // "Hello, John!" assembled in JS
}
```
Why it fails: The sentence skeleton ("Hello, ... !") lives in JS, so a translator for `pt-BR` ("Olá, {name}!") can move words the developer already fixed. The greeting comes from a single key with a `{{name}}` placeholder, and the word order around it is owned by the translation file, not by `+` concatenation in the render body.
**Complex — right**
```tsx
function ActionModal({ card }: { card: { client_name: string } }) {
  return (
    <DialogTitle>
      {/* ui/src/features/magic-desk/components/action-modal.tsx:183 — placeholder in the key */}
      {t("magic-desk:call_client", { name: card.client_name })}
    </DialogTitle>
  )
}
// locales/en-US/magic-desk.json:47 → "call_client": "Call {{name}}"
// locales/pt-BR/magic-desk.json      → "call_client": "Ligar para {{name}}"
```
**Complex — wrong**
```tsx
function ActionModal({ card }: { card: { client_name: string } }) {
  return (
    <DialogTitle>
      {"Call " + t("magic-desk:call_client") + " " + card.client_name}
    </DialogTitle>
  )
}
```
Why it fails: This builds "Call <name>" on the client by gluing the untranslated particle "Call" to the key. The Portuguese key `"Ligar para {{name}}"` can never be reached because the word "(Ligar) para" is baked into a JS literal; a translator would have to delete the hardcoded "Call" they cannot see. Word order is a translation concern and must live inside `{{...}}` placeholders in the resource string, exactly as §1 mandates.

### §2 — Resolve nested data via dotted interpolation (`I am {{author.name}}`) by passing the whole object (`t('key', { author })`) instead of flattening fields into many interpolated variables.
**Simple — right**
```tsx
function AuthorLine({ author }: { author: { name: string } }) {
  return <p>{t("post.authored_by", { author })}</p>
}
// "post.authored_by": "Written by {{author.name}}"
```
**Simple — wrong** — violates: "instead of flattening fields into many interpolated variables"
```tsx
function AuthorLine({ author }: { author: { name: string } }) {
  return <p>{t("post.authored_by", { authorName: author.name })}</p>
}
// "post.authored_by": "Written by {{authorName}}"
```
Why it fails: Flattening `author.name` into its own `{{authorName}}` variable duplicates work the placeholder already does and coerces the key's shape to match one access path. Pass the whole `author` object and let the dotted `{{author.name}}` reference it, so the same object can drive `{{author.name}}`, `{{author.email}}`, and `{{author.company}}` without an ever-growing interpolation-object arms race.
**Complex — right**
```tsx
function DeliveryAddress({ order }: { order: { delivery: { city: string } } }) {
  return (
    <span className="text-xs text-muted-foreground">
      {/* one object, dotted placeholders — no per-field flattening */}
      {t("delivery.ships_to", { delivery: order.delivery })}
    </span>
  )
}
// "delivery.ships_to": "Ships to {{delivery.city}}"  (es-US: "Envía a {{delivery.city}}")
```
**Complex — wrong**
```tsx
function DeliveryAddress({ order }: { order: { delivery: { city: string } } }) {
  const city = t(`delivery.city_${order.delivery.city}`) // ⛔ flattening + key-deriving
  return (
    <span className="text-xs text-muted-foreground">
      {t("delivery.ships_to_city_copy", { city })}
    </span>
  )
}
```
Why it fails: This flattens the nested `order.delivery.city` into a standalone interpolated string and even tries to mint a key from the value a priori — a strong anti-pattern. The dotted form `{{delivery.city}}` with a single object interpolant keeps one source of truth (the `order.delivery` object) and lets each locale apply its own grammar to the same data, instead of inventing per-city keys that can never be translated.

### §3 — Keep the default `escapeValue: true` so interpolated values are HTML-escaped to mitigate XSS; escape only with the explicit unescape form `{{- value}}`, which disables escaping per-Key and only when the content is trusted.
**Simple — right**
```tsx
t("comment.body", { body }) // body rendered escaped by default
// "comment.body": "{{body}}"
```
**Simple — wrong** — violates: keep `escapeValue: true` so interpolated values are HTML-escaped
```tsx
t("comment.body", { body }, { interpolation: { escapeValue: false } })
```
Why it fails: Disabling escaping for this one call means a `body` value containing `<img src=x onerror=alert(1)>` is rendered as live markup, an XSS sink. The default `escapeValue: true` would turn the angle brackets into `&lt;`/`&gt;` and render it as inert text. There is no "this field never has markup" promise you can make for a user-supplied comment body.
**Complex — right**
```tsx
function QuoteRichtext({ snippet }: { snippet: string }) {
  // Trusted: snippet is a sanitized server-side build of the signed-quote PDF HTML.
  // The unescape form {{- }} is scoped to THIS key only — escapeValue stays true globally.
  return <p>{t("quote.preview_snippet", { snippet })}</p>
}
// "quote.preview_snippet": "<strong>Preview</strong> — {{- snippet}}"
```
**Complex — wrong**
```tsx
function QuoteRichtext({ snippet }: { snippet: string }) {
  // ⛔ global escapeValue:false — ui/src/shared/i18n/index.ts:368 ships this today,
  // but every OTHER key now inherits raw interpolation, so a single unsanitized
  // {{field}} anywhere becomes an XSS vector.
  return <p>{t("quote.preview_snippet", { snippet })}</p>
}
```
Why it fails: With `interpolation: { escapeValue: false }` in the i18n init, the `snippet` value (whatever it contains) is inserted unescaped, and so is every other `{{...}}` value in the app — the escape is off for all keys, not just the one that legitimately needs raw HTML. The rule's correct form scopes rawness to one trusted key via `{{- value}}` and leaves the global default true; flipping the global flag trades one convenience for a whole-app injection surface. (See the real config at `ui/src/shared/i18n/index.ts:368` — if the comment "React already escapes" is the justification, the section rule still treats global `escapeValue: false` as the thing to audit in review.)

### §4 — Never disable escaping globally (`interpolation: { escapeValue: false }`); if a single value truly must be raw HTML, unescape that one key and escape the input yourself.
**Simple — right**
```tsx
i18n.use(initReactI18next).init({ interpolation: { escapeValue: true } })
```
**Simple — wrong** — violates: "Never disable escaping globally"
```tsx
i18n.use(initReactI18next).init({ interpolation: { escapeValue: false } })
```
Why it fails: Turning escaping off once at init applies to every `t()` call in the app, so any `{{field}}` whose value ultimately derives from user data becomes a potential XSS sink. The correct posture is per-key: reuse §3's `{{- value}}` only where raw HTML is genuinely required, leaving the global default at `true`.
**Complex — right**
```tsx
// format-value.ts is the home for values that must never be injected as markup —
// see ui/src/shared/utils/format-value.ts:9:
export function formatValue(value: number, format: ValueFormat, locale = "en-US") {
  return new Intl.NumberFormat(locale, { style: "currency", currency: LOCALE_CURRENCY[locale] })
    .format(value)
}

function Price({ amount }: { amount: number }) {
  // formatted to a plain string, then placed INSIDE a {{...}} placeholder →
  // escaped on render, nothing raw. Global escapeValue stays true.
  return <p>{t("invoice.total", { total: formatValue(amount, "currency", i18n.language) })}</p>
}
```
**Complex — wrong**
```tsx
function Price({ amount }: { amount: number }) {
  return <p dangerouslySetInnerHTML={{ __html: `R$ ${n}` }} />
  // ⛔ one-off raw injection: global escaping can't help, and neither the
  // currency symbol nor the value is escaped or Intl-formatted.
}
```
Why it fails: Bypassing `t()` and dumping `dangerouslySetInnerHTML` bypasses *all* interpolation escaping — the value, the symbol, and any crafted payload render as live HTML. The rule wants a single trusted value unescaped with `{{- }}` *and* that value escaped by the caller; building raw HTML strings in the component when a translated `{{total}}` placeholder is available is exactly the shape §4 exists to forbid.

### §5 — Treat the placeholder as a pure insertion point — do NOT apply `toFixed`, `toLocaleString`, or word/format transformations inside the `t()` interpolation object; formatting belongs to the Intl layer (see Localization Data), not inside the interpolation call.
**Simple — right**
```tsx
t("invoice.subtotal", {
  amount: new Intl.NumberFormat(locale, { style: "currency", currency }).format(subtotal),
})
```
**Simple — wrong** — violates: "do NOT apply toFixed, toLocaleString, or word/format transformations inside the t() interpolation object"
```tsx
t("invoice.subtotal", { amount: subtotal.toFixed(2) })
```
Why it fails: `toFixed(2)` hardcodes two decimals and no thousands/localiazed-grouping, so `1234.5` becomes `1234.50` in every locale regardless of whether the target expects `1.234,50` (pt-BR) or `1,234.50` (en-US). Formatting work belongs to the Intl layer (a `formatValue()` helper), leaving the `{{amount}}` placeholder solely an injection point for an already-formatted string.
**Complex — right**
```tsx
// Real app: formatting is centralized in ui/src/shared/utils/format-value.ts:9-38,
// NOT inlined into t(). The component formats first, then interpolates.
function InvoiceLine({ line }: { line: { qty: number; unit: number } }) {
  const { t, i18n } = useTranslation("invoice")
  return (
    <p>
      {t("invoice.line_total", {
        total: formatValue(line.qty * line.unit, "currency", i18n.language),
      })}
    </p>
  )
}
// "invoice.line_total": "Line total: {{total}}"
```
**Complex — wrong**
```tsx
function InvoiceLine({ line }: { line: { qty: number; unit: number } }) {
  const { t, i18n } = useTranslation("invoice")
  return (
    <p>
      {t("invoice.line_total", {
        // ⛔ coerce + toFixed here, then hand the locale symbol/grouping to the dictionary
        total: (line.qty * line.unit).toFixed(2).toLocaleString(i18n.language).replace(".", ","),
      })}
    </p>
  )
}
```
Why it fails: The interpolation object is being abused as a formatting pipeline — `toFixed`, `toLocaleString`, and a manual `.replace(".", ",")` to fake pt-BR decimals. Locale-specific numeral rules (Indian `1,23,456`, Arabic digits, symbol placement) can never be reconstructed by regexes and escaping-mutation chains inside a `t()` argument. The correct flow is `formatValue()` → plain formatted string → single `{{total}}` insertion, matching exactly the `ui/src/shared/utils/format-value.ts` contract that formats with `Intl.NumberFormat` and returns a string.

### §6 — Use ICU-style placeholders (`{{count}}`, `{{name}}`) only, not ICU *format tags* — i18next does not evaluate `{name, plural}` formatting inside placeholders; pluralization and formatting are separate features.
**Simple — right**
```tsx
t("item.count", { count: items.length }) // "item.count": "{{count}} items"
```
**Simple — wrong** — violates: "i18next does not evaluate {name, plural} formatting inside placeholders"
```tsx
t("item.count", { count: items.length, ns: "item" }) // "... {count, plural, one{# item} other{# items}}"
```
Why it fails: Writing `{count, plural, one{# item} other{# items}}` *inside* the string looks like ICU but i18next leaves it as literal text — the braces are not a plural selector, they are just braces. Plural categories belong to the dedicated `_one`/`_other` suffix feature (see the Plurals section) and formatting belongs to Intl/`formatValue`, never to `{count, plural, ...}` tags in a plain i18next placeholder.
**Complex — right**
```tsx
function ApprovalCount({ selected }: { selected: number }) {
  return <p>{t("ai_selected_count", { count: selected })}</p>
}
// en-US (insights namespace): "ai_selected_count": "{{count}} selected" +
// "ai_selected_count_other": "{{count}} selected"  → the _one/_other suffix does plural.
// Matches the real call at ui/src/features/insights/components/ai-proposal-card.tsx:89
```
**Complex — wrong**
```tsx
function ApprovalCount({ selected }: { selected: number }) {
  // ⛔ manual, locale-insensitive branch in JS — and/or an ICU tag in the string
  return (
    <p>
      {selected > 1
        ? t("ai_selected_count", { count: selected }) // "… {count, plural, one{# item} other{# items}}"
        : t("ai_selected_count_one", { count: selected })}
    </p>
  )
}
```
Why it fails: Two failures at once: a hand-rolled `selected > 1 ? … : …` singular/plural branch (which the Plurals section bans — Arabic needs `_few`/`_many`, so the `> 1` cutoff is wrong there), plus `{count, plural, …}` format tags pasted into the string that i18next will never evaluate. Count-based text must be a single `{{count}}`-placeholder call that lets i18next pick the right `_one`/`_other`/`_zero` suffix; never branch on `>` or write ICU tags into an i18next key.
