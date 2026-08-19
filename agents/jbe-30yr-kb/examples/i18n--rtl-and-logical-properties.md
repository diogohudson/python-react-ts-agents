# jbe-30yr examples — i18n.md § rtl-and-logical-properties

### §1 — Set `dir="rtl"` (or `"ltr"`) and `lang` on the document/root per active locale so the writing mode is explicit for the browser; never leave `dir` unset across a locale switch.

**Simple — right**
```html
<html lang="ar" dir="rtl">
  <head><title>Quotery</title></head>
  <body><!-- ... --></body>
</html>
```

**Simple — wrong** — violates: "never leave `dir` unset across a locale switch"
```html
<html lang="ar">
  <body><!-- dir missing: writing mode is left undefined for the browser --></body>
</html>
```
Why it fails: `lang` alone does not set the writing mode. When `dir` is omitted the browser defaults it to `ltr`, so an Arabic UI stays left-to-right: flex/grid rows keep their LTR flow, list markers and text alignment render mirrored the wrong way, and the document never re-orients when the locale flips. The rule names both attributes because writing mode is an explicit document-level declaration, not inherited from `lang`.

**Complex — right**
```tsx
// src/shared/i18n/index.ts (real project — document.documentElement.lang is set on boot)
type Dir = "ltr" | "rtl"
const LOCALE_DIR: Record<Locale, Dir> = {
  "en-US": "ltr",
  "pt-BR": "ltr",
  "es-US": "ltr",
  "ar-SA": "rtl",   // RTL locale
  "he-IL": "rtl",   // RTL locale
}

export async function setLocale(locale: Locale): Promise<void> {
  await i18n.changeLanguage(locale)
  if (typeof document !== "undefined") {
    document.documentElement.lang = locale
    // dir must follow the locale so the writing mode flips with the UI
    document.documentElement.dir = LOCALE_DIR[locale] ?? "ltr"
  }
}
```
Reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/i18n/index.ts:373` and `:379` (the real file sets `lang` but not `dir`).

A complementary React hook so switching locale re-orients the tree even when a page mounts after the switch:
```tsx
// src/shared/hooks/useLocaleDir.ts
import { useEffect } from "react"
import { useTranslation } from "react-i18next"
import { LOCALE_DIR } from "@/shared/i18n"

export function useLocaleDir() {
  const { i18n } = useTranslation()
  useEffect(() => {
    document.documentElement.dir = LOCALE_DIR[i18n.language as Locale] ?? "ltr"
  }, [i18n.language])
}
```

**Complex — wrong**
```tsx
// src/shared/i18n/index.ts — sets lang only, never dir
export async function setLocale(locale: Locale): Promise<void> {
  await i18n.changeLanguage(locale)
  if (typeof document !== "undefined") {
    document.documentElement.lang = locale // lang updated, dir stays unset => always "ltr"
  }
}
```
Reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/i18n/index.ts:379` — this is exactly what the real project ships today.

Why it fails: After `setLocale("ar-SA")` the document reports `lang="ar-SA"` but `dir` is still `"ltr"` (the initial value), so every logical property (`margin-inline-start`, `text-align: start`, flex auto-flip) resolves against left-to-right. An entire RTL deployment would render left-aligned and left-anchored while *appearing* correctly configured because `lang` looks right. The rule is violated precisely because `dir` is left unset across the switch.

---

### §2 — Replace physical properties with logical ones — `margin-inline-start`, `padding-inline-end`, `border-inline-start`, `inset-inline`, `text-align: start` — so the layout flips automatically with `dir`; physical `left`/`right` stay pinned to screen side and break RTL.

**Simple — right**
```html
<div class="card">
  <p style="margin-inline-start: 8px;">Leading-edge gap</p>
</div>
<div class="row"
     style="padding-inline-end: 12px; border-inline-start: 2px solid blue;">
  Row with trailing padding and a start border
</div>
```

**Simple — wrong** — violates: "physical `left`/`right` stay pinned to screen side and break RTL"
```html
<div class="row" style="margin-left: 8px; border-left: 2px solid blue;">
  Row whose start gap and border are hard-pinned to the physical left
</div>
```
Why it fails: `margin-left` and `border-left` are tied to the physical left edge of the screen. In an RTL document the reading start is the *right* edge, so this gap and border stay on the left regardless of `dir`, leaving the leading (right) edge unspaced and the ornament in the wrong visual position. Logical properties resolve relative to the writing direction, so `margin-inline-start`/`border-inline-start` land on the correct edge automatically.

**Complex — right**
```tsx
// src/shared/components/typeahead-select.tsx — logical spacing for the trigger's trailing indicator
return (
  <Button
    variant="outline"
    className={cn(
      "flex h-9 w-full items-center justify-between rounded-md border border-input bg-background px-3 py-1.5 text-sm text-start",
      "hover:border-accent/50 hover:bg-muted/5",
      triggerClassName,
    )}
  >
    <span className="truncate text-muted-foreground">{placeholder}</span>
    <span className="ms-2 flex shrink-0 items-center gap-1.5">
      <ChevronsUpDown className="h-3.5 w-3.5 text-muted-foreground" />
    </span>
  </Button>
)
```
Reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/typeahead-select.tsx:178` — the real file uses `ml-2` (`margin-left`); the `ms-2` (`margin-inline-start`) form is the direction-safe replacement.

**Complex — wrong**
```tsx
// src/shared/components/typeahead-select.tsx — real file: physical margin + alignment
<Button
  variant="outline"
  className={cn(
    "flex h-9 w-full items-center justify-between rounded-md border border-input bg-background px-3 py-1.5 text-sm text-left",
    "hover:border-accent/50 hover:bg-muted/5",
    triggerClassName,
  )}
>
  <span className="truncate text-muted-foreground">{placeholder}</span>
  <span className="ml-2 flex shrink-0 items-center gap-1.5">
    <ChevronsUpDown className="h-3.5 w-3.5 text-muted-foreground" />
  </span>
</Button>
```
Reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/typeahead-select.tsx:178` (the `ml-2`), and `:166` (the `text-left`).

Why it fails: `ml-2` is `margin-left`. In an LTR dropdown the caret sits to the right of the placeholder — correct. In RTL the caret should sit to the *left* (the reading-trailing edge), but `margin-left` keeps forcing the same physical 8px gap and the `text-left` keeps the text pinned to the left starting edge, so the select's internal layout never mirrors. `ms-2` (`margin-inline-start`) + `text-start` re-resolve against `dir` with no per-direction override.

---

### §3 — Never mirror a physical class per-direction (e.g. `.rtl .ml-4 { margin-right }`) as a first response; prefer the logical-property equivalent that needs no override, so LTR and RTL share one rule.

**Simple — right**
```css
.card { margin-inline-start: 1rem; }
/* one rule; dir flips the edge — no direction-specific override needed */
```

**Simple — wrong** — violates: "Never mirror a physical class per-direction ... as a first response"
```css
.card { margin-left: 1rem; }
[dir="rtl"] .card { margin-left: 0; margin-right: 1rem; }
```
Why it fails: This adds a whole second rule just to undo the first, and it is only correct while the element sits in an element whose nearest ancestor has `dir="rtl"`. The override couples the CSS to DOM `dir` placement, must be duplicated for every physical property (`margin`, `padding`, `border`, `inset`, `left`/`right`), and silently breaks if the directional context changes (a nested LTR scope, a fragment rendered without the ancestor). A single `margin-inline-start` needs no override at all.

**Complex — right**
```tsx
// src/shared/components/notification-bell.tsx — badge pinned to the reading-trailing corner
<span
  className={cn(
    "absolute inline-end-0 inline-start-auto top-0.5 flex items-center justify-center",
    "rounded-full bg-destructive text-[10px] font-semibold text-destructive-foreground leading-none",
    "p-1",
  )}
/>
```
Reference shape: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/notification-bell.tsx:237` — the real file uses `absolute right-0.5 top-0.5`; the logical `inline-end-0` pins to the trailing edge in both directions with one rule.

**Complex — wrong**
```tsx
// notification-bell.tsx — physical right + a per-direction mirror
<span
  className={cn(
    "absolute right-0.5 top-0.5 flex items-center justify-center rounded-full",
    "bg-destructive text-[10px] font-semibold text-destructive-foreground leading-none",
    "p-1",
    // direction mirror bolted on as a first response
    "[dir='rtl']-right-auto [dir='rtl']-left-0.5",
  )}
/>
```
Reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/notification-bell.tsx:237` (`right-0.5`).

Why it fails: `absolute right-0.5` hard-pins the badge to the physical right of the bell. Rather than converting to the single `inset-inline-end`, the mirror piles two more arbitrary-variant classes (`[dir='rtl']-right-auto`, `[dir='rtl']-left-0.5`) on top. That hardcodes the assumption that the only directional context is the global `[dir]` at the root — it breaks when RTL renders inside an LTR scope or is ported to a nested bilingual region — and doubles the surface area for future edits to drift out of sync. One logical property replaces all three classes.

---

### §4 — Use `text-start`/`text-end` alignment (which resolves to left in LTR and right in RTL) instead of hardcoding `text-left`/`text-right` for alignment that should read with the text direction.

**Simple — right**
```html
<p class="text-start">Aligned with the reading start in both directions</p>
<div class="text-end">Trailing-aligned value</div>
```

**Simple — wrong** — violates: "instead of hardcoding `text-left`/`text-right`"
```html
<p class="text-left">Pinned to the left edge even in RTL</p>
<div class="text-right">Pinned to the right edge even in LTR</div>
```
Why it fails: `text-left`/`text-right` are physical. Alignment that should follow the reading direction (so it looks "natural" when the text direction flips) stays glued to the screen side, so an RTL paragraph is left-justified with its ragged edge on the right — the opposite of how that language reads. `text-start`/`text-end` resolve against `dir`, giving left in LTR and right in RTL with the same utility.

**Complex — right**
```tsx
// src/shared/components/typeahead-select.tsx — trigger text aligned to reading start
<Button
  variant="outline"
  className="flex h-9 w-full items-center justify-between rounded-md border
             border-input bg-background px-3 py-1.5 text-sm text-start"
>
  <span className="truncate text-muted-foreground">{placeholder}</span>
</Button>
```
Reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/typeahead-select.tsx:166` — the real file uses `text-left`.

**Complex — wrong**
```tsx
// src/shared/components/typeahead-select.tsx — real file: text-left on the trigger
<Button
  variant="outline"
  className={cn(
    "flex h-9 w-full items-center justify-between rounded-md border border-input bg-background px-3 py-1.5 text-sm text-left",
    interactionStates.focusRing,
  )}
>
  <span className="truncate text-muted-foreground">{placeholder}</span>
</Button>
```
Reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/typeahead-select.tsx:166` — this is the current shipped class.

Why it fails: `text-left` makes the placeholder and selection render left-justified regardless of `dir`. Shipped in an RTL locale the selected value would sit flush against the physical-left edge while every other control in the app reads from the right, so the select looks like a broken LTR island. Because the alignment is pinned (not inherited from the reading direction), the rule is violated for exactly the "alignment that should read with the text direction" case. `text-start` fixes it with no override.

---

### §5 — Let flexbox/grid flow directions auto-flip with `dir` for row layouts, and use logical sizing (`inline-size`/`block-size`) over physical `width`/`height` where a value depends on reading direction.

**Simple — right**
```html
<style>
  .toolbar { display: flex; flex-direction: row; }       /* auto-flips in RTL */
  .title   { inline-size: 12rem; }                        /* reading-direction width */
</style>
<div class="toolbar"><span class="title">Back</span> ...</div>
```

**Simple — wrong** — violates: "use logical sizing (`inline-size`/`block-size`) over physical `width`/`height` where a value depends on reading direction"
```html
<style>
  .title { width: 12rem; }
</style>
```
Why it fails: `width` is physical — it spans the block-direction-independent measurement of the box. When an RTL row re-flows, content that should measure along the reading axis (`inline-size`) is instead measured across the screen width, so the element can overhang or leave an asymmetric gutter that `dir` cannot repair. The rule does not ban `width` everywhere — only where the dimension genuinely tracks the reading direction; there the logical form is the correct primitive.

**Complex — right**
```tsx
// src/shared/components/SortableHeader.tsx — row that must re-flow with dir
<th className="group relative">
  <button
    type="button"
    className="flex w-full items-center justify-between gap-2 text-start"
    onClick={() => toggleSort(K)}
  >
    <span className="inline max-w-full truncate">{label}</span>
    <span className="ms-auto inline-flex items-center opacity-0 transition-opacity group-hover:opacity-100">
      <ArrowUpDown className="inline-size-4" />
      {/* inline-size-4: the icon box tracks the reading axis, not the screen */}
    </span>
  </button>
</th>
```
Reference shape: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/SortableHeader.tsx` (a real sortable column header in the project). The `flex w-full` row auto-flips; the actionable part is the `inline-size-4` icon box instead of `w-4`/`h-4` when the icon's box should follow the reading direction.

**Complex — wrong**
```tsx
// SortableHeader.tsx — physical width/height on a direction-sensitive box
<th className="relative">
  <button
    type="button"
    className="flex items-center justify-between gap-2"
  >
    <span className="truncate">{label}</span>
    <ArrowUpDown className="h-4 w-4" />
    {/* h-4 w-4: physical box that ignores the reading axis */}
  </button>
</th>
```
Reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/SortableHeader.tsx`.

Why it fails: `h-4 w-4` sizes the icon with physical width/height. In an LTR header the caret box sits on the block axis fine, but once the row flips for RTL the physical dimensions stay glued to the screen axes while the sort marker should relate to the reading direction; the marker then appears optically misplaced against the mirrored text. Using `inline-size-4` (with a square logical box) lets the marker measure along the writing axis so the RTL row reads consistently. Physical `flex-direction: row` itself is fine — the section's point is the *sizing* on the direction-dependent box.

---

### §6 — Keep spacing on the leading/reading edge via `*-inline-start` and the trailing edge via `*-inline-end`; centering (`margin-inline: auto`) and the `inset` shorthand remain direction-safe.

**Simple — right**
```html
<div class="row">
  <span style="margin-inline-start: 8px;">First child (leading edge)</span>
  <span style="margin-inline-start: auto; margin-inline-end: 8px;"
        class="push-right">Last child (trailing edge)</span>
  <span style="margin-inline: auto;">Centered regardless of dir</span>
</div>
```

**Simple — wrong** — violates: "Keep spacing on the leading/reading edge via `*-inline-start` and the trailing edge via `*-inline-end`"
```html
<div class="row">
  <span style="margin-left: 8px;">First child</span>
  <span style="margin-left: auto; margin-right: 8px;">Last child</span>
</div>
```
Why it fails: The leading/trailing gaps are written in terms of *physical* `margin-left`/`margin-right`. In RTL the "leading edge" is the right side, so `margin-left: 8px` lands the first child's gutter on the wrong (trailing) edge and the `margin-left: auto` push lands on the wrong side too, breaking the reading-edge rhythm the designer intended. `*-inline-start`/`*-inline-end` re-resolve their edge against `dir`; `margin-inline: auto` stays a correct centering primitive unchanged.

**Complex — right**
```tsx
// src/shared/ui/callout.tsx — leading icon, trailing close affordance, centered content
const calloutVariants = cva("relative flex items-start gap-3 rounded-lg border p-4 text-sm", {
  variants: { variant: { default: "", destructive: "" } },
})

export function Callout({ variant, children, onDismiss }: CalloutProps) {
  return (
    <div className={cn(calloutVariants({ variant }))}>
      <span className="shrink-0 inline-start-0">
        <InfoIcon className="inline-size-4" />
      </span>
      <div className="flex-1">{children}</div>
      {onDismiss && (
        <button
          type="button"
          aria-label="Dismiss"
          onClick={onDismiss}
          className="shrink-0 ms-auto p-1"
        >
          <XIcon className="inline-size-4" />
        </button>
      )}
    </div>
  )
}
```
Reference shape: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/ui/callout.tsx` and `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/callout.tsx:7` (the real variant base is `flex items-start gap-3 rounded-lg border p-4 text-sm`). Every edge gap uses `-inline-*`; `ms-auto` carries the trailing button to the reading-trailing edge.

**Complex — wrong**
```tsx
// callout.tsx — leading gap and trailing button pinned with physical margins
const calloutVariants = cva("relative flex items-start gap-3 rounded-lg border p-4 text-sm", {
  variants: { variant: { default: "", destructive: "" } },
})

export function Callout({ variant, children, onDismiss }: CalloutProps) {
  return (
    <div className={cn(calloutVariants({ variant }))}>
      <span className="ml-1 shrink-0">
        <InfoIcon className="w-4 h-4" />
      </span>
      <div className="flex-1">{children}</div>
      {onDismiss && (
        <button type="button" aria-label="Dismiss" onClick={onDismiss} className="ml-auto mr-1 shrink-0 p-1">
          <XIcon className="w-4 h-4" />
        </button>
      )}
    </div>
  )
}
```
Reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/components/callout.tsx:7` (base class without logical edges).

Why it fails: `ml-1`/`ml-auto`/`mr-1` describe edges in physical screen terms. In LTR the leading icon gets a left gutter and the dismiss button is pushed to the right — correct. In RTL the icon's reading-start gutter should be on the right but `ml-1` pins it left; the `ml-auto mr-1` push shoves the dismiss to the physical left, the wrong trailing side, so the callout's leading/trailing rhythm inverts. The rule is violated because the leading and trailing spacing were authored as physical `left`/`right` instead of `*-inline-start`/`*-inline-end`, and the physical `w-4 h-4` icon boxes repeat the §5 sizing mistake.
