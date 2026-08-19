# jbe-30yr examples — design-system.md § build-vs-repeat

### §1 — Start from a headless/primitive foundation and build the bespoke logic on top, repeating the pattern per use case until repetition is actually demonstrated.

**Simple — right**
Build the first instance inline; write the bespoke logic directly on the headless primitive, and only reach for extraction once a second real consumer shows up.
```tsx
function QuoteStatusCell({ status }: { status: QuoteStatus }) {
  return (
    <span className="inline-flex items-center gap-1.5 text-sm">
      <span className="size-1.5 rounded-full bg-primary" />
      {t(`quote.status.${status}`)}
    </span>
  )
}
```
**Simple — wrong** — violates: "Start from a headless/primitive foundation and build the bespoke logic on top, repeating the pattern per use case until repetition is actually demonstrated."
```tsx
// A brand-new "StatusDot" abstraction for the FIRST consumer.
export function StatusDot({ tone }: { tone: "neutral" | "ok" }) {
  return <span className={`size-1.5 rounded-full ${tone === "ok" ? "bg-primary" : "bg-muted"}`} />
}
```
Why it fails: §1 says do NOT extract before repetition is demonstrated — there is exactly one caller, so this is premature abstraction. It invents a variant/tone language nobody asked for and hoists it into the shared dir before a single repeated use case exists. The bespoke cell should stay local until a second table genuinely repeats the tone logic.

**Complex — right**
Repeat the bespoke pattern per use case. When a second dashboard (e.g. `AROverviewPage`) shows the same "dot + label + status" pattern, only then extract the shared part.
```tsx
// features/finance/components/ar-overview-page.tsx (React 19, TanStack Query 5)
export function AROverviewPage() {
  const { data } = useQuery({
    queryKey: ["ar", "overview"],
    queryFn: fetchAROverview,
  })
  return (
    <section className="space-y-4">
      <PageHeader title={t("ar.overview.title")} description={t("ar.overview.sub")} />
      {data?.ages.map((bucket) => (
        // First repeat of the "dot + label" pattern — replicate inline, don't extract yet.
        <div key={bucket.id} className="flex items-center gap-1.5 text-sm">
          <span className="size-1.5 rounded-full bg-primary" aria-hidden />
          {bucket.label}
          <Money value={bucket.total} />
        </div>
      ))}
    </section>
  )
}
```
**Complex — wrong**
```tsx
// features/clients/components/clients-page.tsx — premature extraction on day one.
export function ClientsPage() {
  return (
    <StatusDot tone="ok" label={t("clients.active")} caption={String(activeCount)} />
  )
}
```
Why it fails: §1 is violated because "repetition is actually demonstrated" never happens — a first consumer of `StatusDot` is invented before a second dashboard was ever built. The bespoke dot logic is smuggled straight into the shared namespace, so the component has no real shape to evolve from; any later consumer will fork it. In quotery.io's real code the proven route is the opposite (§1): bespoke cells live in `src/features/<name>/components/` until a genuinely repeated use case (like `EmptyState`, used 77× across features) pulls the shared layer out.

### §2 — Extract a reusable component only when you find yourself using the same component in multiple places in the app.

**Simple — right**
Defer extraction until the second real consumer arrives.
```tsx
// First consumer: inline the table-empty markup.
function LineItemsTable({ rows }: { rows: LineItem[] }) {
  if (rows.length === 0)
    return (
      <div className="flex flex-col items-center py-10 text-center">
        <FontAwesomeIcon icon={faInbox} className="text-muted-foreground" />
        <p className="mt-2 text-sm text-muted-foreground">{t("table.empty")}</p>
      </div>
    )
  return <table>{/* ... */}</table>
}
```
**Simple — wrong** — violates: "Extract a reusable component only when you find yourself using the same component in multiple places in the app."
```tsx
// Immediately exported and placed in shared/ for a single caller.
export function EmptyState({ icon, copy }: { icon: string; copy: string }) {
  return (
    <div className="flex flex-col items-center py-10 text-center">
      <FontAwesomeIcon icon={icon} className="text-muted-foreground" />
      <p className="mt-2 text-sm text-muted-foreground">{copy}</p>
    </div>
  )
}
```
Why it fails: §2's rule names "multiple places" as the trigger, and here there is one caller. Exporting it into the shared namespace before a second consumer exists means the icon-copy props were guessed, not derived from real repetition — the exact shape the first real second consumer will disagree with.

**Complex — right**
Extract only once real repetition shows up, keeping instance-specific calls in the per-feature file and lifting just the shared presentation (this mirrors quotery.io's real `EmptyState`, used 77× across features).
```tsx
// shared/components/empty-state.tsx — extracted AFTER two+ real consumers existed.
interface EmptyStateProps {
  icon?: ComponentType<{ className?: string }>
  title: string
  description?: string
  action?: ReactNode
}
export function EmptyState({ icon: Icon, title, description, action }: EmptyStateProps) {
  return (
    <div className="flex flex-col items-center justify-center gap-2 py-12 text-center">
      {Icon ? <Icon className="size-10 text-muted-foreground" /> : null}
      <div>
        <p className="text-sm font-medium">{title}</p>
        {description ? <p className="mt-1 text-xs text-muted-foreground">{description}</p> : null}
      </div>
      {action}
    </div>
  )
}
```
```tsx
// features/invoices/components/invoices-page.tsx — instance-specific bits stay here.
export function InvoicesPage() {
  return (
    <EmptyState
      icon={FileInvoiceIcon}
      title={t("invoices.empty.title")}
      description={t("invoices.empty.sub")}
      action={<Button onClick={() => navigate("/invoices/new")}>{t("invoices.new")}</Button>}
    />
  )
}
```
**Complex — wrong**
```tsx
// shared/components/fulfillment-summary.tsx — extracted while used in ONE place.
// (quotery.io has real single-use exports in shared/components like
//  fulfillment-summary and fulfillment-breakdown, each used by 1 file.)
export function FulfillmentSummary({ order }: { order: Order }) {
  return (
    <dl className="grid grid-cols-2 gap-2 text-sm">
      <dt>{order.fulfilledAt ? t("common.fulfilled") : t("common.pending")}</dt>
      <dd>{order.fulfilledAt ? new Date(order.fulfilledAt).toLocaleDateString() : "—"}</dd>
    </dl>
  )
}
```
Why it fails: §2's trigger "multiple places" is unmet — this is a single-use export. The `_summary`/`_breakdown` pair each have exactly one consumer in the real codebase, which is the single-use-component smell the section's own Detection command flags ("single-use component: … uses == 0"). The shape was guessed ahead of any repetition, so it will be forked the moment a genuinely second AR report needs a subtly different summary.

### §3 — Prefer utilities-in-HTML over component classes for routine styling, and only reach for extraction when a multi-property pattern genuinely repeats.

**Simple — right**
Use Tailwind utilities directly in the HTML for a one-off routine style.
```tsx
function DraftQuoteRow({ quote }: { quote: Quote }) {
  return (
    <tr>
      <td className="py-2 pr-3 text-sm">{quote.number}</td>
      <td className="py-2 pr-3 text-sm">{quote.clientName}</td>
    </tr>
  )
}
```
**Simple — wrong** — violates: "Prefer utilities-in-HTML over component classes for routine styling, and only reach for extraction when a multi-property pattern genuinely repeats."
```tsx
// A component class for a single, never-repeating padding combo.
const cells = "py-2 pr-3 text-sm"
function DraftQuoteRow({ quote }: { quote: Quote }) {
  return (
    <tr>
      <td className={cells}>{quote.number}</td>
      <td className={cells}>{quote.clientName}</td>
    </tr>
  )
}
```
Why it fails: §3 wants utilities-in-HTML for routine styling. Extracting `cells` into a named constant — or worse a `@utility`/component layer — is gold-plating for a one-off: it names a class that repeats nowhere else, so it adds a maintenance lookup without buying reuse. Only a genuinely repeated multi-property pattern earns extraction.

**Complex — right**
`+`/`-` spinner glyphs and a loading state are routine: after one-off use, only extract when the multi-property spinner pattern repeats (see §4). For a shared, repeated affordance quotery.io keeps the visual language in one place.
```tsx
// shared/lib/utils.ts — a repeated multi-property "interaction state" pattern.
// Derived from quotery.io's real interactionStates helper (used by Button et al).
export const interactionStates = {
  focusRing:
    "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2",
  disabled: "disabled:pointer-events-none disabled:opacity-50",
} as const
```
```tsx
// features/invoices/components/invoice-actions.tsx — routine styling stays inline.
export function InvoiceActions({ invoice }: { invoice: Invoice }) {
  return (
    <div className="flex items-center justify-end gap-2">
      <Button variant="ghost" size="sm">{t("invoice.view")}</Button>
      <Button variant="default" size="sm">{t("invoice.send")}</Button>
    </div>
  )
}
```
**Complex — wrong**
```tsx
// src/index.css — a component class named for a pattern that never repeats.
@layer components {
  .action-group {
    @apply flex items-center justify-end gap-2;
  }
}
```
```tsx
// features/invoices/components/invoice-actions.tsx
export function InvoiceActions() {
  return <div className="action-group">{/* ... */}</div>
}
```
Why it fails: §3 says reach for extraction only "when a multi-property pattern genuinely repeats." `flex items-center justify-end gap-2` is a routine one-off layout that appears in this single actions row; hoisting it to a named `@layer components` class is premature. quotery.io reserves `@layer components`/`@utility` (and `interactionStates`) for patterns that genuinely repeat across many consumers, not a per-page flex row.

### §4 — When you do build a composite, compose existing primitives and components (e.g. Spinner inside a Button) instead of re-implementing the primitive's behavior from scratch.

**Simple — right**
Compose a shared spinner inside the button rather than hand-rolling a new glyph.
```tsx
function SaveButton({ saving }: { saving: boolean }) {
  return (
    <Button type="submit" disabled={saving}>
      {saving ? <Spinner className="size-4" aria-hidden /> : null}
      {saving ? t("common.saving") : t("common.save")}
    </Button>
  )
}
```
**Simple — wrong** — violates: "When you do build a composite, compose existing primitives and components (e.g. Spinner inside a Button) instead of re-implementing the primitive's behavior from scratch."
```tsx
function SaveButton({ saving }: { saving: boolean }) {
  return (
    <button type="submit" disabled={saving}>
      {saving ? (
        // Hand-rolled rotation inline — re-implements Spinner's primitive behavior.
        <span className="inline-block size-4 animate-spin rounded-full border-2 border-muted border-t-primary" />
      ) : null}
      {saving ? t("common.saving") : t("common.save")}
    </button>
  )
}
```
Why it fails: §4 forbids re-implementing the primitive's behavior from scratch. The `animate-spin rounded-full border-t-…` glyph is the Spinner primitive's exact job; re-typing it inline not only duplicates logic but also bypasses the shared primitive (and the Button/Badge primitive the project already owns), so the next feature will paste its own flavor again.

**Complex — right**
This is quotient.io's real anti-pattern being fixed the §4 way. quotery.io hand-rolls `Loader2`/`animate-spin` glyphs in at least `src/features/insights/components/ai-chat.tsx:42`, `ai-proposal-card.tsx:160`, `live-preview.tsx:81`, and `delivery-address-form.tsx:293` — a repeated multi-property Spinner pattern that should be one shared primitive.
```tsx
// shared/ui/spinner.tsx — a real shared Spinner primitive (drawn from the repeated
// hand-rolled instances: same border-t / rounded-full / animate-spin anatomy).
import { cn } from "@/shared/lib/utils"
export function Spinner({ className }: { className?: string }) {
  return (
    <span
      className={cn(
        "inline-block animate-spin rounded-full border-2 border-muted border-t-primary",
        className,
      )}
      aria-hidden
    />
  )
}
```
```tsx
// features/insights/components/ai-proposal-card.tsx — compose the primitive.
export function AiProposalCard() {
  const { isPending } = useMutation(/* ... */)
  return (
    <Button variant="ai" disabled={isPending}>
      {isPending ? <Spinner className="size-4" aria-hidden /> : null}
      {isPending ? t("ai.generating") : t("ai.generate")}
    </Button>
  )
}
```
**Complex — wrong**
```tsx
// features/insights/components/ai-proposal-card.tsx — the pre-fix hand-rolled state.
// (Real code at src/features/insights/components/ai-proposal-card.tsx:160.)
export function AiProposalCard() {
  const { isPending, mutate } = useMutation(generateProposal)
  return (
    <button
      onClick={() => mutate()}
      disabled={isPending}
      className="inline-flex items-center justify-center gap-2 rounded-md bg-ai text-ai-foreground disabled:opacity-50"
    >
      {isPending ? (
        <span className="flex-shrink-0 size-4 border-2 border-violet-400/30 border-t-violet-400 rounded-full animate-spin" />
      ) : null}
      {isPending ? t("ai.generating") : t("ai.generate")}
    </button>
  )
}
```
Why it fails: §4 says compose the primitive instead of re-implementing it. The inline `border-t-violet-400 rounded-full animate-spin` glyph re-implements Spinner's exact behavior from scratch, and the surrounding markup re-implements Button's variant handling instead of composing `Button variant="ai"`. quotery.io repeats this hand-rolled spinner in 5+ feature files (ai-chat, ai-proposal-card, live-preview, delivery-address-form, stripe-payments-settings) — the precise §3/§4 case: a genuinely repeated multi-property pattern that should first become a shared `Spinner` primitive, then be composed inside `Button`, not re-typed per feature.
