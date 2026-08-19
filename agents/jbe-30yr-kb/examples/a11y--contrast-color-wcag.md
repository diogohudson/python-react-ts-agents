# jbe-30yr examples — a11y.md § contrast-color-wcag

### §1 — Ensure text has at least a 4.5:1 contrast ratio against its background (WCAG 1.4.3), with 3:1 minimum for large text (18pt/24px or 14pt/18px bold) — low-contrast grey-on-white body text fails this

**Simple — right**
```tsx
<p className="text-sm text-gray-800">Total due: $1,240.00</p>
```
**Simple — wrong** — violates: "Ensure text has at least a 4.5:1 contrast ratio against its background (WCAG 1.4.3), with 3:1 minimum for large text (18pt/24px or 14pt/18px bold)"
```tsx
<p className="text-sm text-gray-300">Total due: $1,240.00</p>
```
Why it fails: gray-300 on white computes to roughly a 2.4:1 ratio — well under the 4.5:1 WCAG 1.4.3 floor for normal text. "Total due" is 14px normal-weight body text (not 18pt/24px, not 14pt/18px bold, so the 3:1 large-text carve-out does not apply), so the legible gray-800 (which alone is ~12.6:1) is what passes. Anything at or lighter than gray-400 (~3.0:1) on a white background cannot meet 4.5:1 and drops the four-error threshold for low-vision users.

**Complex — right**
The quotery.io AI proposal card swaps unselected option rows to `text-muted-foreground` (the muted token) while keeping the selected row at full `text-foreground`, and the contrast pair that matters is the muted token against its `bg-card` canvas — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/components/ai-proposal-card.tsx:145`:
```tsx
<span
  className={`text-sm font-medium flex-1 flex items-center gap-1.5 ${
    isSelected ? "text-foreground" : "text-muted-foreground"
  }`}
>
  {getVizEmoji(widget.viz_type)} {widget.name}
  ...
</span>
```
**Complex — wrong** — violates: "Ensure text has at least a 4.5:1 contrast ratio against its background (WCAG 1.4.3), with 3:1 minimum for large text (18pt/24px or 14pt/18px bold)"
```tsx
// Widget tiles panel — dimming unselected peers is fine, but the *dimmed* value must stay ≥4.5:1
<span
  className={`text-sm flex-1 flex items-center gap-1.5 ${
    isSelected ? "text-foreground" : "text-gray-400"
  }`}
>
  📊 {widget.name}
</span>
```
Why it fails: the unselected state is now gray-400 on `bg-card` (typically white/very light), which is around 3.0:1 — the classic "I dimmed it to show it's inactive" mistake. The rule's intent (and the real `ai-proposal-card.tsx:145`) keeps that dimmed peer at `text-muted-foreground`, a token chosen to clear 4.5:1 on the card background; dropping to a bare gray-400 silently replaces a passing contrast pair with a failing one whenever the theme's muted token or background changes. The dim distinction must come from a token that still passes 4.5:1, not from picking a lighter grey by hand.

### §2 — Give UI components and their state indicators (borders, checked/selected marks, toggle/thumb handles) at least a 3:1 contrast ratio against adjacent colors per WCAG 1.4.11 Non-text Contrast

**Simple — right**
```tsx
{/* A selected checkmark at indigo-600 against white passes 3:1 non-text on the mark itself */}
<div className="flex h-6 w-6 items-center justify-center rounded bg-indigo-600 text-white">
  <Check className="h-4 w-4" />
</div>
```
**Simple — wrong** — violates: "Give UI components and their state indicators (borders, checked/selected marks, toggle/thumb handles) at least a 3:1 contrast ratio against adjacent colors per WCAG 1.4.11"
```tsx
{/* Selected mark tinted with a 20% alpha — the fill no longer clears 3:1 */}
<div className="flex h-6 w-6 items-center justify-center rounded bg-indigo-100 text-indigo-200">
  <Check className="h-4 w-4" />
</div>
```
Why it fails: WCAG 1.4.11 keys on the state indicator, not the decorative fill — a checked/selected mark that is a pale `bg-indigo-100` fill with an even paler `text-indigo-200` glyph is a mark that barely differs from its own interior, let alone reaches the 3:1 limit against the adjacent background. Because the alpha is folded into pale tints, the ratio stays below 3:1 regardless of the background it sits on. The solid `bg-indigo-600 text-white` mark is what carries the detectable, 3:1-clear indicator.

**Complex — right**
The quotery.io delivery-address form keys an input's postal-code validity to its border and ring rather than to color phrasing alone, and points both at the `emerald-500` token so the authored indicator state stays contrast-clear — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/clients/components/delivery-address-form.tsx:282`:
```tsx
<Input
  {...field}
  className={
    showError && "border-destructive focus-visible:ring-destructive",
    postalIsValid && "border-emerald-500 focus-visible:ring-emerald-500",
  }
/>
```
**Complex — wrong** — violates: "Give UI components and their state indicators (borders, checked/selected marks, toggle/thumb handles) at least a 3:1 contrast ratio against adjacent colors per WCAG 1.4.11"
```tsx
// A valid-state border tinted down to /30 alpha against a white card — the indicator has faded below 3:1
<Input
  {...field}
  className={postalIsValid ? "border-emerald-500/30" : ""}
/>
```
Why it fails: the valid-state indicator is a transparent `border-emerald-500/30` against an off-white/very-light card — a 30%-alpha emerald border composes to a washed-out pastel that fails to clear the 3:1 non-text floor, so a sighted user can no longer reliably tell "valid" from the unfocused/unfilled state. The real `delivery-address-form.tsx:282` keeps the indicator at a solid `border-emerald-500` (and pairs it with `focus-visible:ring-emerald-500` for the focused authored indicator), which is the 3:1-honest phrasing. Legibility of the state mark is the rule; alpha-tinting a state border to make it "subtle" is exactly the contrast shrink 1.4.11 exists to catch.

### §3 — Provide a visible focus indicator on focus with the author-supplied indicator at 3:1 contrast against adjacent colors (WCAG 1.4.11/2.4.7), and never let it be obscured by an overlapping element

**Simple — right**
```tsx
<button className="focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-blue-600 focus-visible:ring-offset-2">
  Save draft
</button>
```
**Simple — wrong** — violates: "Provide a visible focus indicator on focus with the author-supplied indicator at 3:1 contrast against adjacent colors (WCAG 1.4.11/2.4.7), and never let it be obscured by an overlapping element"
```tsx
<button className="focus-visible:outline-none">Save draft</button>
```
Why it fails: `focus-visible:outline-none` (or a global `outline: 0`) removes the only focus affordance without providing any replacement author-supplied indicator. Keyboard users tab to "Save draft" and get no visual cue at all — which fails both 2.4.7 (focus visible) and, because there is no indicator to apply the 3:1 test to, the contrast spirit of 1.4.11. The fix is the ring + offset pair: `focus-visible:ring-2` supplies the indicator and `ring-offset-2` guarantees it is not flush-hidden against the button's own edge or an overlapping sibling.

**Complex — right**
Quotery's form suite wires error and focus states through the same ring idiom, giving the focused input an authored `focus-visible:ring-destructive` indicator with the offset that keeps it from being swallowed by adjacent chrome — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/clients/components/delivery-address-form.tsx:258`:
```tsx
<Input
  {...field}
  className={error ? "border-destructive focus-visible:ring-destructive" : ""}
/>
```
**Complex — wrong** — violates: "Provide a visible focus indicator on focus with the author-supplied indicator at 3:1 contrast against adjacent colors (WCAG 1.4.11/2.4.7), and never let it be obscured by an overlapping element"
```tsx
// Custom button without ring-offset — the ring corners under an absolutely-positioned dropdown overlay
<div className="relative">
  <button className="focus-visible:ring-2 focus-visible:ring-blue-600 focus-visible:ring-offset-0">
    Actions
  </button>
  {open && <div className="absolute inset-x-0 top-full z-10 ...">...</div>}
</div>
```
Why it fails: the indicator exists (ring-blue-600) but has no ring-offset, and a `z-10` dropdown overlays the button's lower edge when open — so exactly when the user has focused and opened "Actions," the ring is partially or fully obscured by the overlapping list. An indicator that 3:1-clear but painted underneath a covering element is unusable: the rule's "never let it be obscured" clause is a separate, independently-checked requirement from the contrast value. Keeping `ring-offset-2` (or any offset that lifts the ring clear of neighbors) is what keeps the authored indicator perpetually visible, matching how the real `delivery-address-form.tsx:258` never drops its ring into a covering layer.

### §4 — Do not rely on color hue alone to convey meaning (WCAG 1.4.1 Use of Color) — always pair color with text, icons, patterns, or other non-color cues, such as marking a form error with both a red border and an error message/icon

**Simple — right**
```tsx
{errors.shipping && (
  <p className="mt-1 text-sm text-red-600">
    <AlertCircle className="mr-1 inline h-4 w-4" aria-hidden />
    {errors.shipping}   {/* the message carries the meaning, not just the hue */}
  </p>
)}
```
**Simple — wrong** — violates: "Do not rely on color hue alone to convey meaning (WCAG 1.4.1 Use of Color) — always pair color with text, icons, patterns, or other non-color cues"
```tsx
<input
  className={errors.shipping ? "border-red-500 border-2" : "border border-gray-300"}
  aria-invalid={!!errors.shipping}
/>
```
Why it fails: the only signal that "Shipping" is invalid is the red border — no icon, no text, no pattern, and the `border-red-500` vs `border-gray-300` difference is invisible to a color-blind user and to anyone on a monochrome display. WCAG 1.4.1 explicitly bans communicating state via hue alone. The right pattern pairs the border with an error message plus an icon (or a bold weight / asterisk) so the meaning survives color; note `aria-invalid` alone is not a visible non-color cue — it augments, it does not substitute for a perceivable indicator.

**Complex — right**
The quotery.io postal-code banner both borders the alert in `destructive` AND writes a full sentence of meaning into the bubble, plus a leading alert icon whose glyph is `aria-hidden` because the text already names the problem — never color-only — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/clients/components/delivery-address-form.tsx:232-241`:
```tsx
<div
  role="alert"
  className="flex items-start gap-2 rounded-md border border-destructive/40 bg-destructive/10 px-3 py-2 text-sm text-destructive"
>
  <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden />
  <span>
    {t("detail.addresses.form.postal_code_tax_banner", {
      defaultValue:
        "A valid postal code is required so we can calculate the correct tax for this quote.",
    })}
  </span>
</div>
```
**Complex — wrong** — violates: "Do not rely on color hue alone to convey meaning (WCAG 1.4.1 Use of Color) — always pair color with text, icons, patterns, or other non-color cues"
```tsx
// Error state keyed to hue only — border turns red, but no message or icon appears with it
<Input
  {...field}
  className={error ? "border-destructive" : ""}
/>
```
Why it fails: the input's invalid state is conveyed solely by `border-destructive` — no inline message, no `aria-describedby` text, no icon, no pattern or weight change. A user who cannot perceive the red tint (protanopia/deuteranopia, its most common form, makes red nearly vanish against the adjacent accent) never learns the value is rejected, which is the precise failure 1.4.1 exists to prevent. Contrast the real banner at `delivery-address-form.tsx:234`: it borders in destructive **and** renders the explanatory sentence plus the AlertTriangle glyph — the meaning is carried by text that can never be lost to hue perception, and the icon is `aria-hidden` precisely because the visible sentence already conveys it (double-instancing would be decorative noise).
