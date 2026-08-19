# jbe-30yr examples — styling-ux.md § css-modules-escape-hatch

### §1 — When a utility cannot express a value like `top: 117px`, use Tailwind arbitrary value brackets — e.g. `top-[117px]` — instead of abandoning the layer.

**Simple — right**
```tsx
<div className="absolute left-0 top-[117px] w-full" />
```
**Simple — wrong** — violates: "use Tailwind arbitrary value brackets — e.g. `top-[117px]` — instead of abandoning the layer"
```tsx
<div className="absolute left-0 w-full" style={{ top: 117 }} />
```
Why it fails: An inline `style` or an ad-hoc class escapes the utility layer for a value that arbitrary-value brackets already express in-line (`top-[117px]`). It splits the exact positioning pixel into a separate React prop, making the coordinate invisible to Tailwind's tooling (linters, intellisense, motion/scopes) and scattering one-off offsets across the component.

**Complex — right**
```tsx
// ui/src/features/quotes/components/reconciliation-table.tsx:176
// Existing real call site: a popover positioned exactly 4px below its trigger cell.
<div
  className="absolute left-0 top-[calc(100%+4px)] z-50 w-80
             max-w-[min(380px,calc(100vw-2rem))]
             rounded-md border border-border bg-popover text-popover-foreground shadow-md"
/>
```
**Complex — wrong**
```tsx
<div
  className="absolute left-0 z-50 w-80 max-w-96 rounded-md border border-border
             bg-popover text-popover-foreground shadow-md"
  style={{ top: "calc(100% + 4px)" }}
/>
```
Why it fails: The popover's exact `top` is a positioning value the utility layer can already hold — `top-[calc(100%+4px)]`, exactly as the real `reconciliation-table.tsx:176` does. Moving it into `style` abandons the layer for a value with a direct arbitrary-form equivalent, so the offset is no longer colocated with the other `max-w-[…]`, `border`, `shadow-md` positional utilities and loses Tailwind's lint/scan coverage for that coordinate.

### §2 — For CSS properties Tailwind has no utility for, use arbitrary property brackets such as `[mask-type: luminance]` rather than escaping to a stylesheet.

**Simple — right**
```tsx
<img src={mask} alt="" className="[mask-type:luminance] [mask-image:url(/logo.svg)]" />
```
**Simple — wrong** — violates: "use arbitrary property brackets such as `[mask-type: luminance]` rather than escaping to a stylesheet"
```tsx
<img src={mask} alt="" className="masked" />
```
```css
/* mask.css */
.masked {
  mask-type: luminance;
  mask-image: url(/logo.svg);
}
```
Why it fails: `mask-type` is not a Tailwind utility, but it does not justify creating a stylesheet + class to carry it. Arbitrary property syntax `[mask-type:luminance]` expresses any CSS property inline in the className, so the stylesheet detour just splits the mask rule away from the element that uses it.

**Complex — right**
```tsx
// A masked brand chip that needs luminance-masking; no utility exists for mask-type.
<img
  src={logoMask}
  alt=""
  aria-hidden
  className="h-5 w-8 object-contain [mask-image:linear-gradient(black,black)] [mask-type:luminance] dark:[mask-image:none]"
/>
```
**Complex — wrong**
```tsx
<img src={logoMask} alt="" aria-hidden className="h-5 w-8 object-contain" />
```
```css
/* global.css */
.mask-chip {
  mask-image: linear-gradient(black, black);
  mask-type: luminance;
}
.dark .mask-chip {
  mask-image: none;
}
```
Why it fails: `mask-image` and the `dark:` variant are both first-class in Tailwind, and `mask-type` fits `[mask-type:luminance]`. The `global.css` `.mask-chip` class replaces three lines of utilities (plus the `dark:` inversion already handled inline) with a global rule that leaks the mask behaviour to any selector hit, whereas the arbitrary-property brackets keep the whole mask intent on the element.

### §3 — Write genuinely custom CSS in `@layer base` or `@layer components`, so utilities can still override component classes in later layers.

**Simple — right**
```tsx
<div className="brand-band-ribbon ...ring-2" />
```
```css
@layer base {
  .brand-band-ribbon {
    background: linear-gradient(145deg, #1e293b, #1a2332);
  }
}
```
**Simple — wrong** — violates: "Write genuinely custom CSS in `@layer base` or `@layer components`, so utilities can still override component classes in later layers"
```tsx
<div className="brand-band-ribbon ...ring-2" />
```
```css
/* unlayered author CSS */
.brand-band-ribbon {
  background: linear-gradient(145deg, #1e293b, #1a2332);
}
```
Why it fails: Unlayered author CSS sits ABOVE Tailwind's layered utilities in the cascade, so `ring-2` (or any utility) can no longer override `.brand-band-ribbon`. Declaring the class inside `@layer base` (or `components`) keeps utilities in later layers able to win.

**Complex — right**
```tsx
// ui/src/index.css:84 — real custom base layer where genuinely-custom page CSS lives.
<div className=".. dark:bg-background portal-hero-card" />
```
```css
@layer base {
  :root.dark {
    --color-background: #0e1628;
    --color-foreground: #f8fafc;
  }
  /* ...token overrides that belong in `base`, overridable by utilities... */
}
```
**Complex — wrong**
```css
/* Unlayered, written directly above @layer base in the same file */
:root.dark {
  --color-background: #0e1628;
  --color-foreground: #f8fafc;
}
```
Why it fails: The real token overrides live inside `@layer base` (index.css:84) precisely so later-layer utilities stay authoritative. If the same `:root.dark` block were unlayered, any utility that touches `bg-background`/`text-foreground` would land in a layer that cannot out-rank raw author CSS, silently breaking theme overrides site-wide. The layer is what keeps the custom rules overridable.

### §4 — Use `@layer components` for classes like `.card` or `.btn` that you still want to override with utilities, since Tailwind is designed to handle the bulk of styling and these classes are needed less often than you think.

**Simple — right**
```css
@layer components {
  .btn {
    @apply inline-flex items-center rounded-md px-4 py-2 font-medium;
  }
}
```
```tsx
<button className="btn bg-primary text-primary-foreground hover:bg-primary/90">
  Pay
</button>
```
**Simple — wrong** — violates: "Use `@layer components` for classes like `.card` or `.btn` that you still want to override with utilities"
```css
/* unlayered component class */
.btn {
  background-color: var(--color-primary);
  color: white;
}
```
```tsx
<button className="btn hover:bg-primary/90">Pay</button>
```
Why it fails: An unlayered `.btn` background beats the `hover:bg-primary/90` utility, so the hover style never applies. Wrapping `.btn` in `@layer components` lets the utility layer override it just by being declared later.

**Complex — right**
```tsx
// Portal payment CTA: a real `.quotery-button`-style class re-pinned inside @theme
// via .portal-payment-primary (index.css:73-82) so tenant theme can't bleed in.
<div className="portal-payment-primary">
  <button
    className="quotery-button rounded-md bg-[var(--color-primary)] text-[var(--color-primary-foreground)]
               hover:bg-[var(--color-ring)] disabled:opacity-50"
  >
    {t('payNow')}
  </button>
</div>
```
**Complex — wrong**
```css
/* A hard-coded .pay-cta button class, unoverridable by color utilities */
.pay-cta {
  background: #0f172a;
  color: #ffffff;
}
```
```tsx
<button className="pay-cta hover:bg-amber-500">Pay</button>
```
Why it fails: The real codebase scopes a reusable button this way through `@theme` tokens + `var(--color-*)` (index.css:73-82), not a hard-coded opaque class. A `.pay-cta { background:#0f172a }` component class is both unoverridable by `hover:bg-amber-500` (unlayered) and hard-codes the exact hex the token hierarchy exists to avoid. Layer it in `@components` AND source the color from `var(--color-primary)` if you want utilities and theming to keep winning.

### §5 — Reference Tailwind theme tokens in custom CSS by CSS variables (`var(--color-white)`, `var(--radius-lg)`) defined in `@theme`, rather than hard-coding raw values.

**Simple — right**
```css
drawer-footer {
  border-radius: 0 0 var(--radius-xs) var(--radius-xs);
}
```
**Simple — wrong** — violates: "Reference Tailwind theme tokens in custom CSS by CSS variables (`var(--color-white)`, `var(--radius-lg)`) defined in `@theme`, rather than hard-coding raw values"
```css
drawer-footer {
  border-radius: 0 0 4px 4px;
}
```
Why it fails: `4px` is a raw value duplicating the `--radius-xs` radius token. When the radius scale changes, this custom CSS silently drifts from the app's design tokens; referencing `var(--radius-xs)` keeps one canonical source.

**Complex — right**
```css
/* ui/src/index.css — real tokens, e.g. --radius-xs:4px at index.css:57 and
   --color-accent at index.css:33, already referenced via var() elsewhere. */
.quotery-button {
  border-radius: var(--radius-xs);
  background-color: var(--color-primary);
  color: var(--color-primary-foreground);
}
.dark .quotery-button {
  box-shadow: 0 10px 20px -8px rgb(var(--color-accent-rgb) / 0.45);
}
```
**Complex — wrong**
```css
.quotery-button {
  border-radius: 4px;
  background-color: #0f172a;
  color: #ffffff;
}
.dark .quotery-button {
  box-shadow: 0 10px 20px -8px rgba(245, 158, 11, 0.45);
}
```
Why it fails: `#0f172a` (≡ `--color-primary`), `#ffffff` (≡ `--color-primary-foreground`), `4px` (≡ `--radius-xs`), and the accent rgb (`--color-accent-rgb`) are all theme tokens the codebase declares in `@theme` (index.css). Hard-coding them bakes the light-theme appearance into `.quotery-button`; when the portal re-themes `--color-primary` (see index.css:73-82) or the dark theme swaps tokens (index.css:97-128), the hard-coded rule ignores the substitution and the button renders off-brand.

### §6 — When scoping is genuinely needed beyond utilities, use a CSS Module, where class and animation names are scoped locally by default to avoid collisions.

**Simple — right**
```tsx
import styles from './Counter.module.css'

export function Counter() {
  return <button className={styles.ticker}>{/*…*/}</button>
}
```
**Simple — wrong** — violates: "use a CSS Module, where class and animation names are scoped locally by default to avoid collisions"
```tsx
import './ticker.css' // plain, global stylesheet — no {ticker} local scope

export function Counter() {
  return <button className="ticker">{/*…*/}</button>
}
```
Why it fails: A plain `import './ticker.css'` makes `.ticker` a global class that any other component can hit. A CSS Module (`Counter.module.css` → `styles.ticker`) scopes the name to this component by default, so a future `.ticker` elsewhere cannot collide.

**Complex — right**
```tsx
// A keyframed ticker that must be reused across a few prices; scoped locally.
import styles from './priceTick.module.css'

export function PriceTick({ cents }: { cents: number }) {
  return (
    <span key={cents} className={styles.tick}>
      {formatMoney(cents)}
    </span>
  )
}
```
```css
/* priceTick.module.css — animation name also scoped, no global @keyframes */
@keyframes tick-up {
  from { transform: translateY(4px); opacity: 0; }
  to   { transform: translateY(0);   opacity: 1; }
}
.tick {
  animation: tick-up 0.3s ease-out;
}
```
**Complex — wrong**
```tsx
import './priceTick.css' // global import
import { useState } from 'react'

export function PriceTick({ cents }: { cents: number }) {
  // locally-managed animation class from a GLOBAL stylesheet
  return <span key={cents} className="price-tick">{/*…*/}</span>
}
```
```css
/* priceTick.css */
@keyframes tickUp { from { transform: translateY(4px); opacity: 0; } }
.price-tick { animation: tickUp 0.3s ease-out; }
```
Why it fails: The real codebase ships **zero** App-level CSS Modules (only `node_modules`) precisely because rule 6 scopes them as a targeted hatch. Here the global `.price-tick` animation name `tickUp` now collides with any other `@keyframes tickUp` anywhere; the module version scopes both class AND keyframe name, so `styles.tick` can't be polluted and the keyframe can't clash.

### §7 — Keep CSS Modules as a targeted escape hatch (e.g. for CSS keyframed reuse or complex selectors) rather than the default; CSS Modules compile to ICSS and export local-to-global name mappings.

**Simple — right**
```tsx
// A component with genuinely complex selectors only under specific markup
import styles from './metrics.module.css'
export function Metrics() {
  return <figure className={styles.row}>{/*…*/}</figure>
}
```
**Simple — wrong** — violates: "Keep CSS Modules as a targeted escape hatch … rather than the default"
```tsx
import styles from './everything.module.css'
export function Button() {
  return <button className={styles.btn}>{/*…*/}</button>
}
```
```css
/* everything.module.css — a whole UI kit routed through CSS Modules by default */
.btn { padding: 8px 16px; border-radius: 6px; }
.btnPrimary { color: white; background: #0f172a; }
```
Why it fails: Routing trivial button primitives — the exact thing Tailwind is designed to carry — through CSS Modules makes the module the default style surface. Modules cost an import, a local-name lookup at every call site, and an ICSS export mapping for every class, while giving no benefit over `className="rounded px-4 bg-primary text-white"`. The hatch should stay reserved for what utilities cannot already express.

**Complex — right**
```tsx
// Complex selector (e.g. adjacent-sibling + descendant) that no utility expresses
import styles from './reportGrid.module.css'

export function ReportGrid({ data, totals }: Props) {
  return (
    <table className={styles.grid}>
      <tbody>{data.map((row) => <Row key={row.id} row={row} />)}</tbody>
    </table>
  )
}
```
```css
/* reportGrid.module.css — local-to-global mapping emitted by ICSS at build */
.grid :global(.totals-row) + tr:hover { background-color: var(--color-muted); }
.grid > tbody > tr > td { padding: 0 var(--radius-xs); }
```
**Complex — wrong**
```tsx
// Module used as the DEFAULT for markup utilities, gating everything behind lookups
import styles from './grid.module.css'

export function ReportGrid({ data, totals }: Props) {
  const hasTotals = totals !== undefined
  return (
    <table className={`${styles.grid} ${hasTotals ? styles.hasTotals : ''}`}>
      <tbody>{data.map((row) => <Row key={row.id} row={row} />)}</tbody>
    </table>
  )
}
```
```css
/* grid.module.css */
.grid { width: 100%; border-collapse: collapse; }
.grid .hasTotals { font-variant-numeric: tabular-nums; }
```
Why it fails: The complex right side uses the module precisely where Tailwind can't (the sibling/descendant selector tree and the `:global` escape). The wrong side uses the module to hold a conditional class (`.hasTotals`) that `tabular-nums` utilities express in one token — so the build emits an ICSS export mapping and a component-side boolean lookup for a class any utility already answers. That is the "targeted hatch, not the default" boundary: the complex selective case earns the module; the simple conditional does not.
