# jbe-30yr examples — a11y.md § heading-hierarchy

### §1 — Structure headings in strict reading order without skipping levels, descending from a single `h1` that describes the page topic; jumping from `h1` straight to `h3` or competing multiple `h1` elements breaks the outline that screen readers build for navigation

**Simple — right**
```tsx
<h1>Client list</h1>
<h2>Active clients</h2>
<h3>New this week</h3>
<h2>Archived clients</h2>
```
**Simple — wrong** — violates: "jumping from `h1` straight to `h3` … breaks the outline"
```tsx
<h1>Client list</h1>
<h3>New this week</h3>
<h3>Active clients</h3>
```
Why it fails: The outline jumps from level 1 straight to level 3, so the screen reader cannot tell the reader that "New this week" and "Active clients" are subdivisions of "Client list" — the skipped `h2` level severs the hierarchy and the outline shows them as floating top-level descendants.

**Complex — right**
```tsx
// ui/src/features/clients/pages/detail.tsx — ClientDetailPage
// One <h1> names the page topic; each tab section descends one level.
export function ClientDetailContent({ client }: ClientDetailContentProps) {
  return (
    <div className="p-6 space-y-5 max-w-4xl">
      {/* single h1 describing the page topic */}
      <h1 className="text-2xl font-semibold truncate">{client.name}</h1>

      <section>
        <h2>Details</h2>
        <h3>Contact information</h3>
        {/* …fields sorted details, quotes, payments below… */}
      </section>

      <section>
        <h2>Quotes</h2>
        {/* …quote history… */}
      </section>
    </div>
  )
}
```
**Complex — wrong**
```tsx
export function ClientDetailContent({ client }: ClientDetailContentProps) {
  return (
    <div className="p-6 space-y-5 max-w-4xl">
      <h1 className="text-2xl font-semibold truncate">{client.name}</h1>
      <h1 className="text-lg font-semibold">Details</h1>      {/* second competing h1 */}
      <h4 className="text-sm font-semibold">Contact information</h4> {/* h1→h4 jump */}
      <section>
        <h1 className="text-lg font-semibold">Quotes</h1>      {/* third h1 */}
      </section>
    </div>
  )
}
```
Why it fails: Three sibling `h1` elements compete to be the page's single topic heading — a screen-reader outline shows three top-level landmarks with no parent, so a user cannot tell that "Details" and "Quotes" belong under the client name. The `h4` after `h1` skips levels 2 and 3, severing the outline. The correct form (detail.tsx:217) keeps one `h1` per page and descends `h2`/`h3` inside.

### §2 — Attach a region's accessible name to a real heading by referencing it with `aria-labelledby` on the container, so the visible heading text becomes the region's name instead of duplicating the heading text in an `aria-label`

**Simple — right**
```tsx
<section aria-labelledby="contact-heading">
  <h2 id="contact-heading">Contact information</h2>
  {/* … */}
</section>
```
**Simple — wrong** — violates: "duplicating the heading text in an `aria-label`"
```tsx
<section aria-labelledby="contact-heading" aria-label="Contact information">
  <h2 id="contact-heading">Contact information</h2>
  {/* … */}
</section>
```
Why it fails: The region already gets its name from the visible heading via `aria-labelledby`; the added `aria-label="Contact information"` is dead weight — `aria-labelledby` silently wins in the naming precedence order, so the extra attribute does nothing and the heading text is no longer the single source of the region name, risking a stale copy if the heading wording changes.

**Complex — right**
```tsx
import { useTranslation } from "react-i18next"

export function PaymentsSummary() {
  const { t } = useTranslation("clients")
  const summaryId = "payments-summary-heading" // stable id the label reference points at
  return (
    <section aria-labelledby={summaryId} className="space-y-3">
      <h2 id={summaryId} className="text-lg font-semibold">
        {t("payments.summary_title", { defaultValue: "Payment summary" })}
      </h2>
      <dl>{/* …totals… */}</dl>
    </section>
  )
}
```
**Complex — wrong**
```tsx
import { useTranslation } from "react-i18next"

export function PaymentsSummary() {
  const { t } = useTranslation("clients")
  return (
    <section
      aria-label={t("payments.summary_title", { defaultValue: "Payment summary" })}
      className="space-y-3"
    >
      <h2 className="text-lg font-semibold">
        {t("payments.summary_title", { defaultValue: "Payment summary" })}
      </h2>
      <dl>{/* …totals… */}</dl>
    </section>
  )
}
```
Why it fails: The region name is typed twice through the translation lookup — once in `aria-label` and once in the heading. The heading is not referenced, so the region's name is a standalone string with no live connection to the visible `h2`; when the copy in the locale file is edited, `aria-label` and the heading can silently drift, and screen readers announce a name that no longer matches the visible text.

### §3 — Use the true heading elements `h1`–`h6` for headings and never style non-heading text with CSS to look like a heading; a `<span class="h1">` is invisible to the accessibility tree and AT users lose the heading navigation landmarks

**Simple — right**
```tsx
<h2 className="text-lg font-semibold text-foreground">Payment method</h2>
```
**Simple — wrong** — violates: "never style non-heading text with CSS to look like a heading"
```tsx
<span className="h2 text-lg font-semibold text-foreground">Payment method</span>
```
Why it fails: A `<span>` has the generic role and carries no heading semantics, so it never enters the accessibility tree as a heading. Screen-reader users cannot jump to it with heading navigation or read a document outline from it — it is visually a heading but structurally a plain span, so the heading landmarks the outline would expose are lost.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/stripe-payments-settings.tsx:208
export function StripePaymentsSettings() {
  return (
    <div className="space-y-6">
      <h2 className="text-xl sm:text-2xl font-bold text-foreground leading-tight">
        Payments
      </h2>
      {/* actual h3 for each nested group keeps the outline intact */}
      <div className="space-y-4">
        {sections.map(s => (
          <section key={s.key}>
            <h3 className="text-sm font-semibold text-foreground mb-0.5">{s.title}</h3>
            {s.content}
          </section>
        ))}
      </div>
    </div>
  )
}
```
**Complex — wrong**
```tsx
export function StripePaymentsSettings() {
  return (
    <div className="space-y-6">
      <span className="text-xl sm:text-2xl font-bold text-foreground leading-tight">
        Payments
      </span>
      {/* a styled <span>, not a heading element */}
      <div className="space-y-4">
        {sections.map(s => (
          <section key={s.key}>
            <span className="text-sm font-semibold text-muted-foreground">
              {s.title}
            </span>
            {s.content}
          </section>
        ))}
      </div>
    </div>
  )
}
```
Why it fails: "Payments" and every section title are styled `<span>` elements with no heading semantics — none enters the accessibility tree as a heading (spot the pattern with `grep -rEn 'class="[^"]*h[1-6][^"]*"'`). A screen-reader user tabbing or rotating headings gets zero heading landmarks, so navigating the settings page becomes a linear read through every control instead of jumping section to section.
