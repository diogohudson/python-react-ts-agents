# jbe-30yr examples — a11y.md § aria-naming

### §1 — Provide an accessible name on any element that has no visible text source, especially icon-only buttons, with `aria-label` describing the action — an unlabeled SVG-only button is announced as just "button"

**Simple — right**
```tsx
<button aria-label="Close dialog">
  <svg aria-hidden="true"><path d="M..." /></svg>
</button>
```

**Simple — wrong** — violates: "an unlabeled SVG-only button is announced as just button"
```tsx
<button>
  <svg><path d="M..." /></svg>
</button>
```
Why it fails: The `<button>` has no text node and no naming attribute, so the accessible name computation finds nothing to name it and the screen reader announces "button" with a null name. The `<svg>` gives it no name either. The user cannot tell what the control does.

**Complex — right**
```tsx
import { useTranslation } from "react-i18next"
import { X } from "lucide-react"
import { Button } from "@/shared/ui/button"

export function SqlEditorHeader({ onClose }: { onClose: () => void }) {
  const { t } = useTranslation()
  return (
    <div className="flex items-center gap-2 border-b px-4 py-2">
      <span className="flex-1 text-sm font-semibold">
        {t("insights:sql_mode", { defaultValue: "SQL Mode" })}
      </span>
      <Button
        variant="ghost"
        size="icon"
        onClick={onClose}
        aria-label={t("common:close", { defaultValue: "Close" })}
      >
        <X className="h-4 w-4" />
      </Button>
    </div>
  )
}
```
Matches the production pattern at `ui/src/features/insights/components/sql-editor.tsx:202` — the `size="icon"` ghost button has zero visible text, so it carries a localized `aria-label` naming the close action.

**Complex — wrong**
```tsx
<Button variant="ghost" size="icon" onClick={onClose}>
  <X className="h-4 w-4" />
</Button>
```
Why it fails: The icon-only button relies entirely on the `X` glyph, which has no accessible text. The screen reader announces "button" with an empty name — the same failure as the Simple wrong case, and exactly the icon-only gap §1 targets. There is no `aria-label`, so a keyboard/screen-reader user cannot tell this closes the editor.

### §2 — Prefer `aria-labelledby` referencing a visible element whenever visible label text exists, and never set both `aria-labelledby` and `aria-label` on the same element; `aria-labelledby` silently wins and the `aria-label` is ignored

**Simple — right**
```tsx
<span id="field-label">Company name</span>
<input aria-labelledby="field-label" />
```

**Simple — wrong** — violates: "never set both aria-labelledby and aria-label on the same element"
```tsx
<input aria-labelledby="field-label" aria-label="Company" />
```
Why it fails: With both attributes present, the accessible-name computation applies precedence and `aria-labelledby` silently overrides `aria-label`. The `aria-label="Company"` you wrote is dead code that a future maintainer will trust; the announced name is whatever `#field-label` resolves to, so the two names can drift apart with no visible error.

**Complex — right**
```tsx
export function InvoiceNumberField({ id }: { id: string }) {
  return (
    <div className="flex flex-col gap-1.5">
      <label id={`${id}-label`} className="text-sm font-medium">
        {t("invoices:number", { defaultValue: "Invoice number" })}
      </label>
      <Input
        id={id}
        aria-labelledby={`${id}-label`}
        placeholder="INV-2026-0001"
      />
    </div>
  )
}
```
One naming source (`aria-labelledby` → the visible `<label>`), no competing `aria-label`, so the announced name always matches the on-screen text.

**Complex — wrong**
```tsx
<label id="inv-label">Invoice number</label>
<Input
  aria-labelledby="inv-label"
  aria-label={t("invoices:number", { defaultValue: "Invoice number" })}
/>
```
Why it fails: Both naming attributes are set on the same control. `aria-labelledby="inv-label"` wins and `aria-label` is ignored, so if the two translations ever diverge the screen-reader name silently becomes the label it references — and the redundant `aria-label` sits there claiming queue authority that §2 says it does not have.

### §3 — Respect the accessible-name precedence order (`aria-labelledby` > `aria-label` > native HTML label) and do not add `aria-label` when a native `<label>`/text content already yields an accurate name, since overriding it can replace a correct name with a stale one

**Simple — right**
```tsx
<label htmlFor="email">Email address</label>
<input id="email" type="email" />
```

**Simple — wrong** — violates: "do not add aria-label when a native label already yields an accurate name"
```tsx
<label htmlFor="email">Email address</label>
<input id="email" type="email" aria-label="Email" />
```
Why it fails: The native `<label>` would already produce the accurate name "Email address". Adding `aria-label="Email"` overrides it under the precedence order (`aria-label` beats the native label), replacing the correct, visible "Email address" with a shortened, now-stale "Email" that does not match the on-screen text.

**Complex — right**
```tsx
<div className="grid gap-1.5">
  <label htmlFor="pay": className="text-sm font-medium">
    {t("clients:payment_term", { defaultValue: "Payment term" })}
  </label>
  <Select defaultValue={paymentTerm}>
    <SelectTrigger id="pay">
      <SelectValue placeholder="Net 30" />
    </SelectTrigger>
    <SelectContent>…</SelectContent>
  </Select>
</div>
```
The native `<label>` provides the accessible name; no `aria-label` override exists to go stale or diverge from the visible copy. Radix's `SelectTrigger` inherits the name from the associated label.

**Complex — wrong**
```tsx
<label htmlFor="pay">Payment term</label>
<Select defaultValue={paymentTerm}>
  <SelectTrigger id="pay" aria-label={t("clients:payment_term_short", { defaultValue: "Term" })}>
    <SelectValue placeholder="Net 30" />
  </SelectTrigger>
  <SelectContent>…</SelectContent>
</Select>
```
Why it fails: The `<label>` already names the trigger accurately ("Payment term"), but the `aria-label` wins by precedence and substitutes a reduced, hard-coded "Term". If the label copy is later edited/translated, the `aria-label` no longer matches — a stale name that §3 exists to prevent.

### §4 — Never apply `aria-label` to roles in the prohibited list — paragraph, generic, code, term, emphasis, presentation, and other structural/inline roles where naming is not supported

**Simple — right**
```tsx
<p>Total: 3 items</p>
```
The paragraph's text content is already its name; `<p>` is not a naming target so no `aria-label` belongs on it.

**Simple — wrong** — violates: "paragraph, generic, ... roles where naming is not supported"
```tsx
<p aria-label="Cart total">3 items</p>
```
Why it fails: The `paragraph` role does not support naming — accessible names are not exposed for it. The `aria-label` is dropped from the accessibility tree, so it either vanishes or, worse, signals an intent that the AT cannot honor; the text "3 items" (already present) is what gets announced regardless.

**Complex — wrong**
```tsx
<DialogTitle className="flex-1 text-base font-semibold text-center">
  {isAiMatch && (
    <span
      className="inline-flex items-center"
      title={t("quotes:detail.product_picker_ai_match_tooltip", {
        defaultValue: "AI-suggested match",
      })}
      aria-label={t("quotes:detail.product_picker_ai_match_tooltip", {
        defaultValue: "AI-suggested match",
      })}
    >
      <Sparkles className="h-4 w-4 text-violet-500" aria-hidden="true" />
    </span>
  )}
  {title}
</DialogTitle>
```
Why it fails: This mirrors the real markup at `ui/src/features/quotes/components/ProductPickerDialog.tsx:98-109` — `aria-label` is placed on a `<span>`, whose default role is `generic`, a role in §4's prohibited list that does not support an accessible name. The `aria-label` is not exposed by assistive tech; the intent is better carried by the `title` attribute (a tooltip, not a name) or by moving the label to a real naming target. (Per the section, prefer `aria-labelledby` on a truly-named control, or convey the AI-match hint as `title`/visible text rather than an unsupported `aria-label` on the inline `<span>`.)

### §5 — Mark purely decorative or redundant content — duplicate icons, `aria-hidden` visuals inside already-labeled buttons, inline SVGs in a button that has an `aria-label` — with `aria-hidden="true"` and, where they are the focused element, `focusable="false"` so the screen reader does not double-announce

**Simple — right**
```tsx
<button aria-label="Close dialog">
  <svg aria-hidden="true" focusable="false"><path d="M..." /></svg>
</button>
```
The SVG is decorative: `aria-hidden="true"` removes it from the accessibility tree and `focusable="false"` keeps it from stealing keyboard focus, so AT announces the single name "Close dialog".

**Simple — wrong** — violates: "inline SVGs in a button that has an aria-label" double-announce
```tsx
<button aria-label="Close dialog">
  <svg><path d="M..." /></svg>
</button>
```
Why it fails: The button already carries `aria-label="Close dialog"`, but the `<svg>` is left in the tree. The screen reader can announce the glyph (or its title/other child content) in addition to the label, producing a double announcement — exactly the redundant-content the rule flags.

**Complex — right**
```tsx
import { useTranslation } from "react-i18next"
import { X } from "lucide-react"
import { DialogClose } from "@/shared/ui/dialog"

export function ProductPickerDialogHeader({ title }: { title: string }) {
  const { t } = useTranslation()
  return (
    <div className="flex items-center gap-3 border-b border-border px-4 py-2.5">
      <DialogTitle className="flex-1">{title}</DialogTitle>
      <DialogClose className="rounded-sm opacity-70 hover:opacity-100">
        <X className="h-4 w-4" aria-hidden="true" />
        <span className="sr-only">Close</span>
      </DialogClose>
    </div>
  )
}
```
Matches the production pattern at `ui/src/features/quotes/components/ProductPickerDialog.tsx:113-116`: the `X` glyph is `aria-hidden="true"` (decorative inside an already-named control) and a visually-hidden `<span className="sr-only">Close</span>` supplies the single text name — no double announcement.

**Complex — wrong**
```tsx
import { useTranslation } from "react-i18next"
import { X } from "lucide-react"
import { Button } from "@/shared/ui/button"

export function SqlEditorHeader({ onClose }: { onClose: () => void }) {
  const { t } = useTranslation()
  return (
    <Button variant="ghost" size="icon" onClick={onClose}
      aria-label={t("common:close", { defaultValue: "Close" })}>
      <X className="h-4 w-4" />
    </Button>
  )
}
```
Why it fails: This is the real code at `ui/src/features/insights/components/sql-editor.tsx:202-204` (and the same shape at `photo-viewer-modal.tsx:44-53`). The `size="icon"` button is correctly named with `aria-label`, but the `X` glyph is not `aria-hidden`. A screen reader may surface that redundant glyph content on top of the `aria-label`, risking the double announcement §5 targets — the fix is `aria-hidden="true"` (and `focusable="false"`) on the glyph.
