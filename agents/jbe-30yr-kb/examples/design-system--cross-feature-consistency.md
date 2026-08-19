# jbe-30yr examples — design-system.md § cross-feature-consistency

Real project reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/`
- `index.css` — three-layer tokens (`--color-*` primitives + semantic roles) in the `@theme` block; dark mode re-overrides the same tokens inside `:root.dark`
- `shared/ui/button.tsx` — single shared primitive with a typed `variant | size` CVA API consumed by every feature via `@/shared/ui/button`
- `features/portal/components/payment-view.tsx`, `features/portal/pages/portal.tsx` — shared-surface consumers proving cross-feature token reuse
- `features/quotes/components/MobileGroupSection.tsx`, `features/quotes/pages/quote-detail.tsx` — a duplicated per-feature sticky-group-header treatment that bypasses the shared layer

---

### §1 — Force every feature to consume the shared semantic tokens and UI primitives so intent resolves consistently
**Simple — right**
```jsx
// primary intent → the shared semantic token, rendered by the shared primitive
<Button variant="primary">Save</Button>
<Card className="bg-card text-card-foreground">...</Card>
```
**Simple — wrong** — violates: "intent (primary action) resolves consistently instead of each feature hardcoding its own look"
```jsx
// the feature calls its own color/utility instead of the token
<button className="bg-navy-dark text-white">Save</button>
<Card className="bg-[#ffffff] text-[#0f172a]">...</Card>
```
Why it fails: the feature pins a literal hex/value for what is really `--color-primary` intent. Because it bypasses `--color-primary`, the same "primary action" renders navy in one feature and, after any token or theme flip, stays stale in another — the intent no longer resolves consistently (§1's own detection greps for exactly `bg-blue-` / `text-gray-` / raw hex inside `src/features`).

**Complex — right**
The portal payment surface is a shared consumer of app tokens, not a re-theme special case, so the region that MUST look identical to the public quote portal re-pins only the semantic tokens:
```tsx
// ui/src/features/portal/components/payment-view.tsx:132 — uses the consolidated surface token
<div className="bg-card ..." style={{ background: "var(--gradient-surface-hero)" }}>...</div>
```
```css
/* ui/src/index.css → .portal-payment-primary — and index.css:39-46 only touches tokens, no per-feature utility */
.portal-payment-primary { --color-primary: #0f172a; --color-primary-foreground: #ffffff; }
```
Why this stays consistent: the payment buttons render "EXACTLY like the public quote portal" because they read the *role* tokens (`--color-primary`/`--foreground`); re-binding one definition inside `.portal-payment-primary` updates every button there, and no feature snippet re-types the color.

**Complex — wrong**
A feature that hardcodes its own navy instead of consuming `--color-primary` will drift the moment the shared token changes:
```tsx
// Wrong: hardcoded literal pasted into the feature, divorced from the token
export function PayButton() {
  return <button className="bg-[#0f172a] text-white rounded-md px-4 py-2">Pay now</button>
}
```
Why it fails: `#0f172a` is `--color-primary`'s *value* (index.css:21), but referencing the value not the token means a rebrand or the dark-mode flip (index.css:126 re-pins `--color-primary` to `#f1f5f9` / `--foreground` to `#0e1628`) leaves this button permanently navy-on-light. Every feature that hardcodes its own hex silently forks the visual language the moment the allowed set — the `--color-*` semantic tokens in `@theme` — is reconfigured.

---

### §2 — Give all components a common, composable interface so APIs are predictable across features and teams
**Simple — right**
```jsx
// every shared primitive imports from one place, so the API reads the same everywhere
import { Button } from "@/shared/ui/button"
import { Dialog, DialogTrigger, DialogContent } from "@/shared/ui/dialog"
// variant/size are props, not bespoke per-feature knob names
<Button variant="ghost" size="sm" onClick={edit}>Edit</Button>
```
**Simple — wrong** — violates: "APIs are predictable across features and teams"
```jsx
// two features name the same concept differently → no common shape to learn
// feature A: <ConfirmButton primary small text="Save" />
// feature B: <Button variant="danger" emphasis="high" label="Save" />
```
Why it fails: identical intent (a Save button) is exposed through two invented prop vocabularies (`small` vs `size`, `primary` vs `variant`), so no pattern transfers between features and every new team reads a fresh contract. A common composable interface is what lets the same `<Button>` prop set drive every screen without a lookup.

**Complex — right**
The shared `Button` in this repo exposes one typed `variant | size` CVA contract that every feature reaches via `@/shared/ui/button`:
```tsx
// ui/src/shared/ui/button.tsx:14-56 — a single variant/size matrix, nothing per-feature
const buttonVariants = cva("...", { variants: { variant: { default: "...", ghost: "...", destructive: "..." }, size: { default: "h-9 px-4", sm: "h-8 px-3", lg: "h-11 px-8" } }, defaultVariants: { variant: "default", size: "default" } })
```
```tsx
// ui/src/features/quotes/components/worksheet-dialog.tsx:4 — same API, no local re-declaration
import { Button } from "@/shared/ui/button"
```
Every feature (quotes, clients, portal) consumes this one contract, so `variant="ghost" size="sm"` means the same thing everywhere without each feature redefining its own button API.

**Complex — wrong**
A feature wraps the shared primitive with a second, feature-local prop vocabulary that hides the composable interface:
```tsx
// Wrong: a per-feature wrapper that re-phrases the shared API and blocks composition
export function WizardFooter({ primaryLabel, subtle, compact }: { primaryLabel: string; subtle?: boolean; compact?: boolean }) {
  return (
    <footer className="flex justify-end gap-2">
      <Button variant="default" size="md" disabled={!subtle}>{/* ... */}</Button>
      <Button variant={subtle ? "ghost" : "primary"} size={compact ? "sm" : "md"}>{primaryLabel}</Button>
    </footer>
  )
}
```
Why it fails: `WizardFooter` both re-derives `variant` from boolean flags (`subtle`, `compact` → back to `variant`/`size`) and reintroduces ad-hoc names (`primaryLabel`, `size="md"`) the shared API doesn't have. Consumers now learn *this* component's bespoke map instead of the single `Button` contract, so the composable interface §2 demands ("APIs are predictable across features and teams") is replaced by a per-feature dialect that collapses the moment the shared variant names change.

---

### §3 — Keep one concept per component with a single responsibility to promote cross-feature reusability
**Simple — right**
```jsx
// one component, one job: render a labelled surface
export function Badge({ children, variant }) { return <span className={cn(badgeVariants({ variant }))}>{children}</span> }
// consumers stay dumb: the caller supplies the value, the badge only styles it
<Badge variant="success">Approved</Badge>
```
**Simple — wrong** — violates: "Keep one concept per component with a single responsibility"
```jsx
export function RowCell({ value, tone, canEdit, format, onEdit }) {
  // styling a value + deciding editability + formatting currency all in one part
  if (tone === "error") return <span className="text-destructive">{format(value)}</span>
  return canEdit ? <button onClick={onEdit}>{format(value)}</button> : <span>{format(value)}</span>
}
```
Why it fails: `RowCell` mixes three concepts — visual tone, edit affordance, and data formatting — so any feature that wants plain display must also accept edit/format props it never uses. Its reuse is limited to the one feature that happens to want all three together; the §3 detection greps for a component `used by varied features with divergent props` as the tell.

**Complex — right**
The shared `Card` is a presentation-only surface, while data formatting/styling lives out of it — consumers pass tokens through and the card just groups them:
```tsx
// ui/src/shared/ui/card.tsx — single concept: lay out a framed surface
export function Card({ className, ...props }: React.ComponentProps<"div">) {
  return <div className={cn("rounded-xl border border-border bg-card text-card-foreground shadow-sm", className)} {...props} />
}
```
The quote screen composes responsibilities (spacing, header, content) at the page, never asking `Card` to know about quotes:
```tsx
// compose in the caller; Card stays one job
<div className="space-y-2">
  <Card className="p-4">...line totals...</Card>
  <Card className="p-4">...footer...</Card>
</div>
```
Why it stays reusable: `Card` owns only the surface frame (`bg-card text-card-foreground`, border, radius, shadow). Spacing that is per-screen (`p-4`, `space-y-2`) is passed by the caller, so the same `Card` renders anywhere — page, dialog, mobile — without dragging quote-specific layout into the shared primitive.

**Complex — wrong**
One `QuoteLineCard` that is simultaneously the surface, the sticky-header, the row layout, and the edit affordance — reused only inside quotes, and unusable elsewhere:
```tsx
// Wrong: surface + sticky grouping + row layout + edit state fused into ONE part
export function QuoteLineCard({ groupName, isStickyActive, canEditItems, lines, onEdit }) {
  return (
    <div className={cn("rounded-t-lg", isStickyActive && "bg-gradient-to-br from-[#1f2a18] via-[#1a2640] to-[#172036] sticky top-0")}>
      <h3>{groupName}</h3>
      {lines.map((l) => canEditItems ? <button onClick={() => onEdit(l)}>{l.label}</button> : <span>{l.label}</span>)}
    </div>
  )
}
```
Why it fails: sticky-group positioning, the amber gradient surface, row rendering, and permission-gated editing are four responsibilities owned by one part — exactly why the real code keeps the sticky-group-header treatment out of the shared `Card/square` surface (see §4) and why `shared/ui/card.tsx` never learns `canEditItems` or `groupName`. Each divergent consumer this component collects (surface, grouping, permission) forces everyone else to pass props they don't need.

---

### §4 — Concentrate repeated component styling into @layer components / @utility so the visual language is defined once
**Simple — right**
```jsx
// the repeated multi-property look lives in ONE named utility/component-class, reused everywhere
@utility card-surface { @apply rounded-xl border border-border bg-card text-card-foreground shadow-sm; }
// every feature uses one name, not six re-typed utilities
<div className="card-surface">
```
**Simple — wrong** — violates: "defined once and reused consistently rather than re-typed per feature"
```jsx
// the identical look pasted into every feature that needs it
<section className="rounded-xl border border-border bg-card text-card-foreground shadow-sm">...</section>
<section className="rounded-xl border border-border bg-card text-card-foreground shadow-sm">...</section>
```
Why it fails: the value-set is duplicated at each call site, so a styling change (e.g. radius `rounded-xl` → `rounded-lg`, adding a shadow) must be found and edited at every copy. Duplicated classes drift: one feature gets the shadow bump, another isn't touched, and the "visual language" silently forks per feature — the §4 detection counts `uniq -c` on `className=` arrays to surface these repeated multi-property strings.

**Complex — right**
The repo consolidated three identical hero-surface call sites into one token instead of leaving three copies of the gradient:
```css
/* ui/src/index.css:27-29 — the definition is written ONCE */
--gradient-surface-hero: linear-gradient(145deg, #1e293b, #1a2332);
```
```tsx
// all three consumers reference the single token — ui/src/features/portal/components/payment-view.tsx:132
<div className="bg-card border border-border rounded-2xl p-4" style={{ background: "var(--gradient-surface-hero)" }}>...</div>
// and the other two call sites at portal/pages/portal.tsx:1154 and :1306 do the same
```
Why it stays consistent: the gradient's only definition lives at `index.css:28` (annotated "consolidated from 3 identical call sites"); the three features resolve `var(--gradient-surface-hero)`, so retheming the hero touches one token, not three pasted values. This is precisely the §4 "@utility / defined once" win expressed as a CSS custom property.

**Complex — wrong**
The same sticky-group-header treatment (amber gradient + ring border + glow) is re-typed verbatim in two quote feature files instead of one shared class/utility:
```tsx
// ui/src/features/quotes/components/MobileGroupSection.tsx:170-172
isStickyActive && [
  "bg-gradient-to-br from-[#1f2a18] via-[#1a2640] to-[#172036]",
  "border-l-[3px] border-l-ring",
  "shadow-[0_2px_20px_rgba(245,158,11,0.10),...]",
]
// ui/src/features/quotes/pages/quote-detail.tsx:506-508 — the SAME three-line paste
isStickyActive && [
  "bg-gradient-to-br from-[#1f2a18] via-[#1a2640] to-[#172036]",
  "border-l-[3px] border-l-ring",
  "shadow-[0_2px_20px_rgba(245,158,11,0.10),...]",
]
```
Why it fails: the sticky-group visual language exists twice (`MobileGroupSection.tsx:170-172` and `quote-detail.tsx:506-508`), each a raw literal paste. Changing the sticky-group gradient, ring, or glow means finding and editing two (soon more) copies independently — they will drift the moment one is tweaked. §4 says concentrate this multi-property treatment into one `@layer components` class / `@utility` (or a semantic token like the already-consolidated `--gradient-surface-hero`), so the "sticky group header" look is defined once and every feature mounts it by name. The comparison with `--gradient-surface-hero` at index.css:28 shows the project already endorses the single-definition route; the per-feature gradient pastes are the regression.
