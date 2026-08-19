# jbe-30yr examples — a11y.md § touch-targets

Section: **Touch targets & pointer input** — `## Touch targets & pointer input`
Rules: §1, §2, §3 (in order).

Grounded evidence in the Quotery UI codebase:
- `ui/src/shared/ui/button.tsx:46-53` — size variants `default: "h-10"`, `sm: "h-9"`, `icon: "h-10 w-10"`, `xs: "h-7"`, `iconXs: "h-5 w-5"`. `iconXs` (20×20) is an undersized pointer target.
- `ui/src/shared/components/copy-icon-button.tsx:51-59` — `CopyIconButton` renders a `Button size="iconXs"` (20×20).
- `ui/src/features/quotes/pages/quote-detail.tsx:546-556` — drag/reorder buttons `size="iconXs"` even further shrunk with `className="h-3 w-4"` (12×16), `opacity-0 group-hover/header:opacity-100` (discoverable only on hover).

---

### §1 — Make pointer targets at least 24 by 24 CSS pixels (WCAG 2.5.8 Target Size Minimum, AA) or, when a target is undersized, separate it from adjacent targets by a 24px-diameter circle of clear space so the spacing circles do not overlap.

**Simple — right**
```html
<button type="button" style="width:24px;height:24px;padding:0" aria-label="Close">
  ✕
</button>
```
The bare 24×24 close button meets the WCAG 2.5.8 minimum, so no spacing exception is needed.

**Simple — wrong** — violates: "Make pointer targets at least 24 by 24 CSS pixels"
```html
<button type="button" style="width:16px;height:16px;padding:0" aria-label="Close">
  ✕
</button>
```
A 16×16 close button is only 66% of the minimum area. It fails the size test, and because it sits immediately against neighbouring content, every adjacent 24px-diameter clear-space circle overlaps it — so the spacing exception also fails.

Why it fails: WCAG 2.5.8 measures the authored hit area by its own bounding box (this one is 16×16, far under 24×24), so the target fails out of the gate. The fallback safety net — a 24px-diameter circle of clear space around an undersized target — requires the spacing circles of adjacent targets not to overlap; a 16px button butted against other content leaves no such clear circle, so neither branch of the rule is satisfied and the tap area is impractically small for a finger. Both the direct size requirement and its escape hatch fail.

**Complex — right**
```tsx
// ui/src/features/quotes/pages/quote-detail.tsx — reorder controls (fixed)
import { Button } from "@/shared/ui/button"

<Button
  variant="ghost"
  size="icon"                 // button.tsx:49 → h-10 w-10 (40×40 ≥ 24×24)
  onClick={() => onMoveSectionUp(sectionIndex)}
  disabled={sectionIndex === 0}
  tabIndex={-1}
  className="opacity-100 hover:opacity-100"  // never hidden; stable discoverable target
  aria-label={t("quotes:detail.group.move_up_aria")}
>
  <ChevronUp className="h-5 w-5" />
</Button>
```
The reorder control uses the project's `size="icon"` variant (`h-10 w-10`, 40×40), comfortably above the 24px floor — and keeps the target always visible (`opacity-100`) so the hit area is the full 40×40 at all times.

**Complex — wrong** — violates: "Make pointer targets at least 24 by 24 CSS pixels"
```tsx
// ui/src/features/quotes/pages/quote-detail.tsx:546-556 (as shipped)
<Button
  variant="ghost"
  size="iconXs"               // button.tsx:52 → h-5 w-5 (20×20, under 24×24)
  onClick={() => onMoveSectionUp(sectionIndex)}
  disabled={sectionIndex === 0}
  tabIndex={-1}
  className="h-3 w-4 opacity-0 group-hover/header:opacity-100 disabled:opacity-20"
  aria-label={t("quotes:detail.group.move_up_aria")}
>
  <ChevronUp className="h-3 w-3" />
</Button>
```
The shipped reorder control is `size="iconXs"` (20×20) with an explicit `h-3 w-4` (12×16) override — dramatically undersized.

Why it fails: the authored hit target is ~12×16 CSS px, about 55–67% of the 24px minimum; the `iconXs` base (20×20, button.tsx:52) already fails the size test before the `h-3 w-4` override shrinks it further. The three reorder buttons are stacked in a `flex flex-col w-5 gap-0.5` column (`quote-detail.tsx:534`) with a 2px gap, so the 24px-diameter spacing circles around each undersized button overlap their neighbours — the spacing exception is unavailable. The `opacity-0 group-hover/header:opacity-100` additionally makes the target pointer-only-visible on hover, compounding the interaction-blocking defect.

---

### §2 — Prefer actually meeting the 24px minimum target size over relying on the spacing exception, and aim for WCAG 2.5.5 Target Size Enhanced (44x44 CSS pixels) for important, frequently-used controls — pervasive 20px targets that depend on generous spacing break the moment layout changes.

**Simple — right**
```html
<button type="button" style="min-width:44px;min-height:44px;padding:0 12px" aria-label="Save">
  Save
</button>
```
A 44×44 primary "Save" action meets Target Size Enhanced; even when the surrounding grid compresses, the control keeps its roomy hit area.

**Simple — wrong** — violates: "pervasive 20px targets that depend on generous spacing break the moment layout changes"
```html
<div style="display:flex;gap:28px">
  <button type="button" style="width:20px;height:20px" aria-label="Edit">✎</button>
  <button type="button" style="width:20px;height:20px" aria-label="Delete">🗑</button>
</div>
```
Two 20×20 buttons pass the spacing exception today only because the 28px `gap` keeps their clear-space circles apart — the moment the layout tightens, both become non-compliant.

Why it fails: the rule explicitly warns to *prefer size over spacing* because the spacing exception is brittle. These 20×20 targets succeed on the 24px-diameter-circle test purely by the 28px `gap`; any responsive breakpoint or content squeeze that reduces that gap lets the spacing circles intersect, silently dropping below 2.5.8. The buttons are also common actions (edit/delete) that WCAG 2.5.5 wants at 44×44 — they are undersized and their compliance is a footgun dependent on unchanging layout.

**Complex — right**
```tsx
// ui/src/shared/components/copy-icon-button.tsx — copy action (fixed)
import { useState, useCallback, useRef } from "react"
import { Copy, Check } from "lucide-react"
import { useTranslation } from "react-i18next"
import { Button } from "@/shared/ui/button"

interface CopyIconButtonProps {
  value: string
  ariaLabel: string
}
export function CopyIconButton({ value, ariaLabel }: CopyIconButtonProps) {
  const { t } = useTranslation("common")
  const [copied, setCopied] = useState(false)
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const handleClick = useCallback(() => {
    if (timerRef.current) clearTimeout(timerRef.current)
    navigator.clipboard.writeText(value).then(() => {
      setCopied(true)
      timerRef.current = setTimeout(() => setCopied(false), 800)
    })
  }, [value])
  return (
    <Button
      variant="ghost"
      size="icon"                     // button.tsx:49 → h-10 w-10 (40×40, near 2.5.5)
      className="ml-1 text-muted-foreground hover:text-foreground"
      aria-label={ariaLabel}
      onClick={handleClick}
    >
      {copied ? <Check className="h-4 w-4" /> : <Copy className="h-4 w-4" />}
    </Button>
  )
}
```
Copy is a frequently-used inline control, so it uses `size="icon"` (40×40) rather than `iconXs` — meeting the 24px floor with a wide margin and approaching Target Size Enhanced, independent of any spacing luck.

**Complex — wrong** — violates: "Pervasive 20px targets that depend on generous spacing break the moment layout changes"
```tsx
// ui/src/shared/components/copy-icon-button.tsx:51-59 (as shipped)
<Button
  variant="ghost"
  size="iconXs"                       // button.tsx:52 → h-5 w-5 (20×20)
  className="ml-1 text-muted-foreground hover:text-foreground"
  aria-label={ariaLabel}
  onClick={handleClick}
>
  <Copy className="h-3.5 w-3.5" />
</Button>
```
`CopyIconButton` — reused in dense table rows and quote lines — renders a 20×20 `iconXs` target.

Why it fails: the copy button is 20×20, under the 24px 2.5.8 minimum, so it must lean on the spacing exception and hope the surrounding `ml-1` margin and dense table cell padding keep the 24px-diameter clear circles from overlapping its row-mates. Because `iconXs` is a pervasive shared variant and copy appears in many inline contexts, that spacing luck is not guaranteed — any cell padding tightening or margin change breaks compliance. Under 2.5.5 it should also be 44px for a frequently-used action like "copy", so the 20px target is doubly non-compliant and layout-fragile.

---

### §3 — Enforce the 24px rule on any author-modified UI — custom scrollbars, custom controls, and re-theme'd button states — because the user-agent default is overridden and the spacing test then applies to the authored sizing.

**Simple — right**
```css
/* custom scrollbar thumb sized to satisfy the authored 24px check */
::-webkit-scrollbar { width: 12px; height: 12px; }
::-webkit-scrollbar-thumb { min-height: 24px; background: #94a3b8; }
scrollbar-width: thin;
```
A custom scrollbar keeps its thumb at least 24px tall, so the authored sizing meets 2.5.8 even though the UA default scrollbar is gone.

**Simple — wrong** — violates: "the user-agent default is overridden and the spacing test then applies to the authored sizing"
```css
::-webkit-scrollbar { width: 8px; height: 8px; }
::-webkit-scrollbar-thumb { background: #94a3b8; }
```
Styling the scrollbar to 8px wide and leaving the thumb sized by the 8px track yields a thumb well under 24px — and because the author overrode the default, there is no native scrollbar to fall back on.

Why it fails: as soon as an author customizes a user-agent-controlled component (here the scrollbar), the user-agent default dimensions no longer apply and the WCAG 2.5.8 size test is measured against the *authored* sizing instead. An 8px-wide track with a thumb bound to it produces a target far below 24×24, and the 8px gap between adjacent list rows does not allow a non-overlapping 24px clear circle — so both the size and spacing branches fail, with no OS default remaining to rescue hit-accuracy.

**Complex — right**
```tsx
// ui/src/shared/ui/button.tsx — re-themed icon button size (fixed)
size: {
  default: "h-10 w-10", // 40×40 — meets 24px floor for primary/toolbar actions
  sm: "h-9 w-9",        // 36×36 — still ≥ 24×24
  icon: "h-10 w-10",    // 40×40 — icon-only targets keep a full 24px hit area
  xs: "h-7 w-7",        // 28×28 — smallest authored size still ≥ 24×24
},
```
Every authored `size` variant meets or exceeds 24×24, so no Quotery button depends on the spacing exception.

**Complex — wrong** — violates: "Enforce the 24px rule on any author-modified UI"
```tsx
// ui/src/shared/ui/button.tsx:46-53 (as shipped)
size: {
  default: "h-10 px-4 py-2",
  sm: "h-9 rounded-md px-3",
  lg: "h-11 rounded-md px-8",
  icon: "h-10 w-10",
  xs: "h-7 px-2 text-xs",
  full: "w-full",
  iconXs: "h-5 w-5",     // 20×20 — authored, undersized, no UA default to save it
},
```
The shared `Button` CVA (button.tsx:46-53) ships `iconXs: "h-5 w-5"` and `xs: "h-7"`, both under 24px.

Why it fails: `Button` is an *author-replaced* component — it overrides the browser's default button rendering entirely (custom rounded/base styles plus the `quotery-button` identity), so the UA default no longer supplies a compliant target and the authored `h-5 w-5` / `h-7` sizing is what gets tested. Because these undersized variants live in the shared CVA used everywhere (`iconXs` at quote-detail.tsx:537, copy-icon-button.tsx:53, portal.tsx:158), the defect is pervasive rather than isolated: the authored hit area is 20px or 28px tall, under the 24px minimum, with no spacing guarantee across its many call sites — and re-themed hover/press states (button.tsx:15-43) plus `outline` / `focusRing` overrides mean the effective pointer and focus target is the truncated authored box. Since the whole component is custom, the spacing test applies to the authored sizing, and nothing in the stack rescues a 20px target.
