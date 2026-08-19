# jbe-30yr examples — styling-ux.md § visual-hierarchy-polish

### §1 — Reference a dedicated design-token hierarchy so emphasis is expressed through semantic tokens (unless the effort is not warranted) and keep one obvious primary action per view, rather than scattering one-off hex colors and inline font-size values across the codebase.

**Simple — right**
```css
.btn-primary {
  background-color: var(--color-primary);
  color: var(--color-primary-foreground);
  font-size: var(--text-sm);
  font-weight: var(--font-semibold);
}
```
**Simple — wrong** — violates: "keep one obvious primary action per view, rather than scattering one-off hex colors and inline font-size values"
```css
.btn-primary {
  background-color: #0f172a;
  color: #ffffff;
  font-size: 16px;
  font-weight: 600;
}
```
Why it fails: A "primary" button re-hardcodes the exact olive-from-navy ink (`#0f172a`) and a pixel font-size. The semantic intent — *this is the primary, emphasized control* — lives in arbitrary values, not in a token name. When the theme's primary is retargeted (e.g. Quotery's tenant-accent re-theming via BrandProvider) this button silently keeps the old hex while every token-driven sibling changes, breaking the single-source-of-truth hierarchy.

**Complex — right**
```tsx
// React 19 / Tailwind 4. Quotery derives ALL accents from the semantic `--color-primary`
// token (src/index.css @theme: `--color-primary: #0f172a`), so emphasis rides tokens.
import { Button } from "~/components/shared/ui/button";
import { useTranslation } from "react-i18next";

export function PayCta() {
  const { t } = useTranslation("portal");
  return (
    <Button className="h-14 w-full rounded-xl bg-primary text-primary-foreground text-base font-semibold">
      {t("portal:pay_now", { defaultValue: "Pay now" })}
    </Button>
  );
}
```
(Real-code analog: semantic `bg-primary`/`text-primary-foreground` primitives dominate Quotery's quote list, e.g. `src/features/quotes/components/CadencePanel.tsx:260` `bg-primary/10 text-primary`, versus the legacy hex `bg-[#059669]` in `src/features/portal/components/pay-with-stripe.tsx:38`.)

**Complex — wrong**
```tsx
export function PayCta() {
  return (
    <button className="w-full rounded-xl bg-[#059669] px-6 py-4 text-base font-semibold text-white hover:brightness-110">
      Pay now
    </button>
  );
}
```
Why it fails: There is exactly one primary action on this payment view, yet its color is a one-off raw hex (`#059669`), its size is an inline `text-base`, and it's a naked `<button>` that skips the shared Button acc/motion primitives. Emphasis is encoded as arbitrary literals instead of `--color-success`/`--color-primary` tokens, so the hierarchy is invisible to theme retargeting and the "one obvious primary action" signal is not token-led — a hard-coded standalone rather than a semantic CTA.

---

### §2 — Provide a visible focus indicator for keyboard users via `:focus-visible`, showing it only when the interaction benefits from it rather than on every interaction.

**Simple — right**
```css
a.submit-link:focus-visible {
  outline: 2px solid var(--color-ring);
  outline-offset: 4px;
}
```
**Simple — wrong** — violates: "showing it only when the interaction benefits from it rather than on every interaction"
```css
a.submit-link:focus {
  outline: 2px solid var(--color-ring);
}
```
Why it fails: Applying the ring on plain `:focus` shows it on *every* pointer click too (the click always focuses an `<a>`), so a mouse user gets a ring they did not ask for. The keyboard user — who needs the indicator — gets the same ring as the mouse user, with zero distinction. `:focus-visible` is precisely the affordance that restricts the ring to keyboard navigation.

**Complex — right**
```tsx
// React 19 / Tailwind 4. Quotery's textarea already uses the correct primitive:
// ring on focus-visible only (src/features/portal/pages/portal.tsx:1257).
import { Textarea } from "~/components/shared/ui/textarea";

export function ChangesArea() {
  return (
    <Textarea
      rows={3}
      placeholder="Write your message…"
      className="w-full resize-none rounded-md border border-input bg-background px-3 py-2.5 text-sm
                 placeholder:text-muted-foreground
                 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
    />
  );
}
```
(Real-code anchor for the ring convention: `focus-visible:ring-2 focus-visible:ring-ring` in `src/features/portal/pages/portal.tsx:1257`; card-visible only-on-focus trick at `src/features/insights/pages/board-list.tsx:219` — `opacity-0 group-focus-visible:opacity-100`.)

**Complex — wrong**
```tsx
export function ChangesArea() {
  return (
    <Textarea
      rows={3}
      className="w-full resize-none rounded-md border border-input px-3 py-2.5 text-sm focus:outline-none focus:ring-2"
    />
  );
}
```
Why it fails: Ring styles are bound to `focus:` (all interactions) and the outline is suppressed with `focus:outline-none`, leaving no `:focus-visible` rule at all. Keyboard users navigating by tab still get a ring, true — but so does every mouse click, so the indicator fires "on every interaction" rather than "only when the interaction benefits." The reduced-motion story also collapses: focus-state polish must always survive for keyboard users regardless of pointer intent.

---

### §3 — Never hide the focus outline with `outline: none` on `:focus`; pair `:focus` with a `:focus-visible`-aware rule so keyboard navigation keeps a visible ring.

**Simple — right**
```css
button.icon-btn:focus-visible {
  outline: 2px solid var(--color-ring);
  outline-offset: 2px;
}
/* Never outline:none on :focus alone; let :focus-visible supply the ring. */
```
**Simple — wrong** — violates: "Never hide the focus outline with `outline: none` on `:focus`"
```css
button.icon-btn:focus {
  outline: none;
}
```
Why it fails: Suppressing the outline on `:focus` — the exact rule that fires on keyboard focus — removes the only visible navigation cue for a keyboard user, leaving the control indistinguishable when tabbed to. There is no paired `:focus-visible` rule to restore a ring, so keyboard navigation is left with zero indicator.

**Complex — right**
```tsx
// React 19 / Vite 8 / Tailwind 4. Chart surfaces must keep a keyboard ring even when
// the viz library resets outlines: Quotery re-adds focus-visible rings explicitly.
// (Real analog: src/features/insights/components/renderers/chart-utils.tsx:19
//  `.recharts-no-select svg *:focus-visible { outline: 2px solid var(--color-ring); }`)
import { ChartSurface } from "~/features/insights/renderers/chart-surface";

export function RevenueChart() {
  return (
    <ChartSurface
      className="rounded-xl border border-border bg-card
                 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
    />
  );
}
```
**Complex — wrong**
```tsx
// chart-utils.tsx (real, but the violation): the SVG is blanket-force-cleared.
const chartReset = `
  .recharts-no-select svg * { outline: none !important; }
  .recharts-no-select svg *:focus { outline: none !important; }
`;
```
Why it fails: `outline: none !important` applied to every descendant of the chart on `:focus` (and unconditionally) nukes the focus ring for keyboard users navigating into chart bars, ticks, or the legend. No corresponding `:focus-visible` (or `:focus-visible`-aware) rule restores a visible ring — precisely the §3 failure: the outline is hidden on `:focus` with no paired rule to keep keyboard navigation visible. (This is the live shape at `src/features/insights/components/renderers/chart-utils.tsx:13` and `:21`.)

---

### §4 — Apply a focus indicator to controls expected to reveal a keyboard on mobile (e.g. text inputs) regardless of input device, matching `:focus-visible` heuristics over `:focus`.

**Simple — right**
```css
input[type="email"]:focus-visible,
input[type="email"]:focus {
  outline: 2px solid var(--color-ring);
  outline-offset: 2px;
}
```
**Simple — wrong** — violates: "Apply a focus indicator to controls expected to reveal a keyboard on mobile … regardless of input device, matching `:focus-visible` heuristics over `:focus`"
```css
input[type="email"]:focus {
  outline: 2px solid var(--color-ring);
}
```
Why it fails: A text input's natural `:focus` already fires on every interaction, which the heuristic-based `:focus-visible` would suppress for pure pointer use — but the requirement is the *opposite* risk: on mobile the tap raises a software keyboard, and the focus is genuinely device-agnostic there. Only styling `:focus` without pairing a `:focus-visible`-aware rule can leave keyboard-raising fields un-styled in engines where the heuristic mis-detects; both forms declared together satisfies every input method.

**Complex — right**
```tsx
// React 19 / Tailwind 4 + react-hook-form. Field errors already toggle the ring on
// focus-visible; a mobile input (which raises the on-screen keyboard) keeps a ring
// across devices via the same keyed variant. Quotery: client-form.tsx:244.
import { useForm } from "react-hook-form";
import { Input } from "~/components/shared/ui/input";
import { z } from "zod";
import { zodResolver } from "@hookform/resolvers/zod";

const schema = z.object({ email: z.string().email() });

export function ContactField() {
  const { register, formState: { errors } } = useForm<z.infer<typeof schema>>({ resolver: zodResolver(schema) });
  return (
    <Input
      type="email"
      {...register("email")}
      className={errors.email ? "border-destructive focus-visible:ring-destructive" : "focus-visible:ring-ring"}
      placeholder="brenda@example.com"
    />
  );
}
```
(Real anchors: `focus-visible:ring-*` keyed on field error at `src/features/clients/components/client-form.tsx:386` and `delivery-address-form.tsx:281`.)

**Complex — wrong**
```tsx
export function ContactField() {
  return (
    <Input
      type="email"
      placeholder="brenda@example.com"
      className="border px-3 py-2.5 focus:outline-none focus:ring-2" // ring only on :focus, no :focus-visible
    />
  );
}
```
Why it fails: Styling is bound exclusively to `:focus` while also removing the outline, with no paired `:focus-visible` rule. On mobile the tap that raises the keyboard may not satisfy the browser's `:focus-visible` heuristic for other controls, and for this input the ring is coupled to an ad-hoc `:focus` that can be suppressed by the heuristic mismatch — the exact "regardless of input device" case §4 calls out. The ring is not expressed through the semantic `ring-ring`/`ring-destructive` tokens either, drifting from the token hierarchy.

---

### §5 — Test focus styles across browsers, devices, and input methods, because `:focus` and `:focus-visible` behaviour differs between Safari on macOS and other engines.

**Simple — right**
```css
/* Assert the ring on the real engine(s) you ship: Safari macOS still auto-shows
   a default outline where Chromium suppresses it, so verify against both. */
a.nav-link {
  border-radius: 4px;
}
a.nav-link:focus-visible {
  outline: 2px solid var(--color-ring);
  outline-offset: 3px;
}
```
**Simple — wrong** — violates: "because `:focus` and `:focus-visible` behaviour differs between Safari on macOS and other engines"
```css
a.nav-link:focus {
  outline: none;
}
```
Why it fails: This was written once against Chromium, where a custom ring on `:focus-visible` makes `outline: none` on `:focus` safe. On Safari macOS the engine's differing `:focus`/`:focus-visible` heuristic can sidestep the custom rule, leaving the link with its outline stripped and no replacement indicator — the divergent-engine trap §5 exists to catch.

**Complex — right**
```tsx
// React 19 / Tailwind 4. Test matrix note rather than code: the ring is expressed with
// Tailwind's input-first variants (`focus-visible:ring-ring`, `focus-visible:outline-none`)
// so a single source is used in Chromium, Firefox, and Safari macOS; the test must load
// the same markup in all three plus a mobile keyboard input before merging.
import { Button } from "~/components/shared/ui/button";

export function DangerButton({ disabled }: { disabled: boolean }) {
  return (
    <Button
      variant="destructive"
      disabled={disabled}
      className="focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2"
    >
      Delete
    </Button>
  );
}
```
**Complex — wrong**
```tsx
// Developed only against Chromium devtools; shipped without a Safari macOS pass.
export function DangerButton({ disabled }: { disabled: boolean }) {
  return (
    <Button
      variant="destructive"
      disabled={disabled}
      className="focus:outline-none focus:ring-2 focus:ring-ring"
    />
  );
}
```
Why it fails: The ring is wired to `focus:` and the outline stripped with no `:focus-visible` pairing, and it was validated in a single Chromium tab. Safari macOS's divergent `:focus`/`:focus-visible` handling means that same shipped class can leave a visible default outline where Chromium showed the custom ring — exactly the cross-engine divergence §5 instructs you to test for before it reaches users.

---

### §6 — Express polish as finite motion: replace transform animation on large elements with opacity-only transitions when the target is a big UI surface.

**Simple — right**
```css
.modal-surface {
  transition: opacity 0.2s ease-out;
}
.modal-surface.modal-open {
  opacity: 1;
}
.modal-surface.modal-hidden {
  opacity: 0;
}
```
**Simple — wrong** — violates: "replace transform animation on large elements with opacity-only transitions when the target is a big UI surface"
```css
.modal-surface {
  transition: transform 0.4s ease-out;
}
.modal-surface.modal-in {
  transform: scale(0.95);
}
```
Why it fails: The surface is full-modal large; animating its `transform` forces the browser to keep the entire giant layer composited continuously during the transition (repeated scaling paints a large raster each frame, hurting jank-prone low-end GPU panels). An opacity-only transition on the same surface is "finite," cheaper to composite, and does not re-raster the whole modal.

**Complex — right**
```tsx
// React 19 / Tailwind 4. Quotery's payment CTA scales only its *hover* cue; the
// large fixed CTA surface never transform-animates on state change. The motion is a
// short, bounded opacity/feedback affordance — "finite motion" — not a long transform
// sweep on a big surface. (Analog: name it before `hover:brightness-110` on the actual
// pay CTA, src/features/portal/components/pay-with-stripe.tsx:38.)
import { Button } from "~/components/shared/ui/button";

export function PayCta() {
  return (
    <Button className="h-14 w-full rounded-xl bg-primary text-primary-foreground text-base font-semibold transition-opacity duration-150 hover:opacity-90 active:opacity-80">
      Pay now
    </Button>
  );
}
```
**Complex — wrong**
```tsx
// Scale-on-state on a large action surface: transform sweep on the whole CTA.
export function PayCta() {
  return (
    <button className="h-14 w-full rounded-xl bg-[#059669] font-semibold text-white transition-all duration-200 hover:scale-[1.01] active:scale-[0.98]">
      Pay now
    </button>
  );
}
```
Why it fails: This is the literal live antipattern at `src/features/portal/components/pay-with-stripe.tsx:38` (`hover:scale-[1.01] active:scale-[0.98] transition-all duration-200`): the full-width primary payment CTA is a big UI surface, yet its polish is expressed as a `transform` scale sweep with `transition-all`. Per §6, large-surface polish should be opacity-only — `hover:opacity-90 active:opacity-80` — so the browser never re-rasters the whole CTA on every hover/click. It also hard-codes `#059669` instead of riding `--color-primary`/`--color-success` (§1 gone too), and applies a transform to a large surface regardless of `prefers-reduced-motion`, which the motion section (styling-ux.md) independently forbids.
