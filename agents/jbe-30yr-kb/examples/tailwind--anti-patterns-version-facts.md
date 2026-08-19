# jbe-30yr examples — tailwind.md § anti-patterns-version-facts

### §1 — Prefer theme/utility classes over arbitrary hex values; reserve bg-[#...] for one-off values genuinely outside the theme

**Simple — right**
```tsx
<button className="bg-accent text-accent-foreground px-4 py-2 rounded-md">
  Continue
</button>
```
**Simple — wrong** — violates: "Prefer theme/utility classes over arbitrary hex values; reserve bg-[#...] for one-off values genuinely outside the theme"
```tsx
<button className="bg-[#0f766e] text-white px-4 py-2 rounded-md">
  Continue
</button>
```
Why it fails: `#0f766e` is teal-700, which already exists in the default Tailwind theme, so `bg-[#0f766e]` duplicates a theme utility line-for-line. Hardcoding it bypasses the theme so the color no longer follows overrides, dark-mode/variant swaps, or a future rebrand; the value belongs on the scale (`bg-teal-700`), and arbitrary hex should stay reserved for a genuinely-theme-less one-off.

**Complex — right**
The quotery.io Stripe pay button uses an arbitrary `bg-[#059669]` emerald — a one-off brand green used nowhere else in the theme, so the arbitrary hex is the correct retreat from the rule — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/portal/components/pay-with-stripe.tsx:38`:
```tsx
<button
  className="group relative w-full flex items-center gap-3 rounded-xl px-6 h-14 text-base font-semibold text-white bg-[#059669] transition-all duration-200 hover:brightness-110 hover:scale-[1.01] active:scale-[0.98] disabled:opacity-50 disabled:cursor-not-allowed disabled:hover:scale-100 disabled:hover:brightness-100 disabled:active:scale-100 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#059669] focus-visible:ring-offset-2"
>
  {label}
</button>
```
**Complex — wrong** — violates: "Prefer theme/utility classes over arbitrary hex values; reserve bg-[#...] for one-off values genuinely outside the theme"
```tsx
// A status chip that repeats a theme color as raw hex in every call site
export function StatusChip({ tone }: { tone: "ok" | "warn" }) {
  // #16a34a = green-600, #d97706 = amber-600 — both on the default scale
  return tone === "ok"
    ? <span className="bg-[#16a34a] text-white">OK</span>
    : <span className="bg-[#d97706] text-white">Warn</span>
}
```
Why it fails: both hex values map cleanly onto the built-in scale (`green-600`, `amber-600`), so the arbitrary-hex escape hatch is used where a theme utility would do. The chip's colors are now duplicated raw hexes that must be re-tracked and won't react to theme override or variant — exactly the proliferation the rule forbids. Contrast the pay button: its emerald is genuinely absent from the theme, which is what makes its `bg-[#059669]` legitimately per the rule.

### §2 — Avoid @apply in bundled/scoped stylesheets without @reference; use @reference to expose theme and utilities without duplicating CSS

**Simple — right**
```css
/* components.css — inside the bundle, pre-imported and theme-aware */
@reference "../index.css";        /* exposes theme vars + utilities without emitting them */

.card { @apply bg-card border border-border rounded-lg shadow-sm p-4; }
```
**Simple — wrong** — violates: "Avoid @apply in bundled/scoped stylesheets without @reference; use @reference to expose theme and utilities without duplicating CSS"
```css
/* components.css — bundled via @import, but no @reference declared */
.card { @apply bg-card border border-border rounded-lg shadow-sm p-4; }
```
Why it fails: with no `@reference`, Tailwind's @apply cannot see the theme (in v4 there is no implicit global `@theme` the way `tailwind.config.js` globals worked in v3), so `@apply bg-card` resolves to nothing and the build errors out. Adding `@reference "../index.css"` exposes the theme and utilities to the scoped stylesheet without re-emitting the Tailwind layers — the whole point of @reference.

**Complex — right**
The quotery.io UI never uses `@apply` in its stylesheets — it drives `@import "tailwindcss"` as the single entry and composes utilities in markup — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/index.css:1-4`:
```css
@import "tailwindcss";
@import "@fontsource-variable/plus-jakarta-sans";
@import "tw-animate-css";
@plugin "@tailwindcss/typography";
```
**Complex — wrong** — violates: "Avoid @apply in bundled/scoped stylesheets without @reference; use @reference to expose theme and utilities without duplicating CSS"
```css
/* ui/src/components/panel.css — a scoped component stylesheet imported lazily */
.panel {
  @apply bg-card border border-border rounded-lg shadow-md p-6;   /* @reference missing */
}
.panel-header { @apply text-lg font-semibold tracking-tight; }
```
Why it fails: this lazy/scoped stylesheet applies `@apply` utilities (`bg-card`, `border-border`, `shadow-md`) without a leading `@reference`, so the selector's compile has no access to the theme token layer in v4 and fails to resolve `bg-card`/`border-border`. Even if an older config happened to resolve them, shoving composition into CSS duplicates what utilities already do in markup and forces `@reference` bookkeeping the codebase explicitly avoided in `index.css`. The project keeps `@apply` out and composes in JSX.

### §3 — Prefer styling via markup utility classes and reserve @apply for overriding third-party library styles that must keep theme tokens

**Simple — right**
```tsx
<TabsTmp className="bg-muted text-muted-foreground rounded-md data-[state=active]:bg-background" />
```
**Simple — wrong** — violates: "Prefer styling via markup utility classes and reserve @apply for overriding third-party library styles that must keep theme tokens"
```css
/* Re-implementing first-party component styles from scratch with @apply */
.button {
  @apply inline-flex items-center justify-center rounded-md px-4 py-2 font-medium;
}
```
Why it fails: the primary styling path is markup utility classes; `@apply` is the *escape hatch* for a third-party library whose internal styles must be forced to keep theme tokens. Using `@apply` to author your own components duplicates utility logic into CSS that is then colder to reason about, harder to diff, and drift-prone vs. the markup — the utility-first approach the rule prefers.

**Complex — right**
The quotery.io pay button styles entirely in JSX utilities — no `@apply`, no author-authored CSS for it — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/portal/components/pay-with-stripe.tsx:38`:
```tsx
className="... rounded-xl px-6 h-14 text-base font-semibold text-white bg-[#059669] transition-all duration-200 hover:brightness-110 ..."
```
**Complex — wrong** — violates: "Prefer styling via markup utility classes and reserve @apply for overriding third-party library styles that must keep theme tokens"
```css
/* ui/src/components/button.css — authoring a first-party Button with @apply */
.btn {
  @apply inline-flex items-center justify-center rounded-md px-4 py-2 font-semibold focus-visible:outline-hidden focus-visible:ring-3;
}
.btn-primary { @apply bg-primary text-primary-foreground; }
```
```tsx
// ui/src/components/Button.tsx — now leaning on the CSS above
export function Button({ kind }: Props) {
  return <button className={kind === "primary" ? "btn btn-primary" : "btn"}>{label}</button>
}
```
Why it fails: this builds the first-party Button out of `@apply` into a component stylesheet, inverting the rule. The Button is Quotery's own component, not a third-party library, so there is no mandate to force-keep theme tokens — it should be composed with utilities in markup like the pay button does. Moving the styling into `@apply` adds a CSS file, splits the Button's appearance from its JSX, and duplicates what `className` utilities already express.

### §4 — Replace inline style={{}} with Tailwind utilities or a theme token unless a runtime-computed value genuinely requires it

**Simple — right**
```tsx
<h1 className="text-2xl font-bold tracking-tight">Monthly report</h1>
```
**Simple — wrong** — violates: "Replace inline style={{}} with Tailwind utilities or a theme token unless a runtime-computed value genuinely requires it"
```tsx
<h1 style={{ fontSize: "24px", fontWeight: 700, letterSpacing: "-0.025em" }}>
  Monthly report
</h1>
```
Why it fails: all three properties map to static utilities (`text-2xl`, `font-bold`, `tracking-tight`) — nothing here is runtime-computed — so the inline object is pure redundancy that bypasses the theme scale and defeats consistency. Inline style should survive only when the value genuinely cannot be a static utility (a measured pixel, a live-drag coordinate, a dynamic percentage).

**Complex — right**
The quotery.io drill-down tooltip computes absolute coordinates from the mouse/event at runtime, so its inline style is the legitimate case — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/components/drill-down-tooltip.tsx:50-56`:
```tsx
</div>
<div
  className="absolute z-50 -translate-x-1/2 -translate-y-full"
  style={{ left: clampedX, top: clampedY, transform: "translate(-50%, -100%)" }}
>
  {/* tooltip body */}
</div>
```
(The element is positioned by live `clampedX`/`clampedY` pixel values that cannot be static utilities.)
**Complex — wrong** — violates: "Replace inline style={{}} with Tailwind utilities or a theme token unless a runtime-computed value genuinely requires it"
```tsx
// ui/src/app/portal/PortalApp.tsx:28-style static letter-spacing as inline style
<h1 className="text-2xl font-bold" style={{ letterSpacing: "-0.02em" }}>
  Portal
</h1>
```
Why it fails: `letterSpacing: "-0.02em"` is a constant that belongs in the theme scale — `tracking-tight` (<em>-0.025em</em>) is the utility equivalent, so the inline object duplicates a static utility and silently drops the theme tokens' spacing ramp. It differs from the tooltip, which has a genuine runtime dependency (live `left`/`top` in pixels) that no utility represents. Static constants stay as utilities; only measured/derived values earn `style={{}}`.

### §5 — Replace magic-number utilities with the theme-derived scale (e.g. p-4 instead of p-[16px]) whenever the value is on-scale

**Simple — right**
```tsx
<div className="p-4 flex gap-3">…</div>
```
**Simple — wrong** — violates: "Replace magic-number utilities with the theme-derived scale (e.g. p-4 instead of p-[16px]) whenever the value is on-scale"
```tsx
<div className="p-[16px] flex gap-[12px]">…</div>
```
Why it fails: `16px` and `12px` are exactly `--spacing * 4` and `--spacing * 3` (p-4, gap-3), so the magic-number form writes the raw pixel where the theme scale already encodes it. `p-[16px]` won't respond when the theme's spacing unit is overridden, and it escapes the scale's rhythm — the arbitrary-bracket escape is meant for off-scale values only.

**Complex — right**
The quotery.io UI pads with scaled utilities (e.g. `px-6 h-14`, `gap-3`, `rounded-xl` in the pay button and `p-4` cards) rather than pixel magic — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/portal/components/pay-with-stripe.tsx:38`:
```tsx
className="... flex items-center gap-3 rounded-xl px-6 h-14 text-base font-semibold text-white bg-[#059669] ..."
```
**Complex — wrong** — violates: "Replace magic-number utilities with the theme-derived scale (e.g. p-4 instead of p-[16px]) whenever the value is on-scale"
```tsx
// A card authored with pixel magic-numbers instead of the spacing scale
export function MetricCard() {
  return (
    <div className="rounded-[12px] p-[16px] gap-[16px]">
      <h3 className="text-[18px] font-semibold mb-[12px]">Total MRR</h3>
      <span className="text-[28px] font-bold">$42k</span>
    </div>
  )
}
```
Why it fails: `rounded-[12px]`, `p-[16px]`, `gap-[16px]`, `text-[18px]`, `text-[28px]` are all on the theme scale (`rounded-xl`, `p-4`, `gap-4`, `text-lg`, `text-3xl`), so the arbitrary brackets merely restate the scale with raw numbers. They drop the scale's override behavior and the spacing/type rhythm the rest of the UI (`gap-3 px-6 h-14`) already observes. The scale form should win every time the value matches it.

### §6 — Know v4 renamed utilities: shadow→shadow-sm, shadow-sm→shadow-xs, rounded→rounded-sm, rounded-sm→rounded-xs, outline-none→outline-hidden, ring→ring-3

**Simple — right**
```tsx
<div className="rounded-sm bg-card shadow-sm outline-hidden ring-3">…</div>
```
**Simple — wrong** — violates: "Know v4 renamed utilities: shadow→shadow-sm, shadow-sm→shadow-xs, rounded→rounded-sm, rounded-sm→rounded-xs, outline-none→outline-hidden, ring→ring-3"
```tsx
<div className="rounded bg-white shadow outline-none ring">…</div>
```
Why it fails: in v4 `rounded`, `shadow`, `outline-none` and bare `ring` were all renamed — `rounded→rounded-sm`, `shadow→shadow-sm`, `outline-none→outline-hidden`, `ring→ring-3`. The v3 spellings no longer compile to what they did (several are removed), so this v3-era className produces a different/absent style than intended.

**Complex — right**
The quotery.io UI uses v4 spellings — `shadow-sm` (v4's former `shadow`), `rounded-lg/xl`, explicitly named shadows — e.g. `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/insights/pages/board-list.tsx:201`:
```tsx
<div className="group relative flex cursor-pointer flex-col rounded-lg border bg-card p-4 shadow-sm transition-shadow hover:shadow-md">
```
**Complex — wrong** — violates: "Know v4 renamed utilities: shadow→shadow-sm, shadow-sm→shadow-xs, rounded→rounded-sm, rounded-sm→rounded-xs, outline-none→outline-hidden, ring→ring-3"
```tsx
// A v3-flavored card that relies on the old selector names
export function Card() {
  return (
    <div className="rounded bg-card shadow outline-none">
      {/* v3: rounded→rounded-sm, shadow→shadow-sm, outline-none→outline-hidden */}
    </div>
  )
}
```
Why it fails: the card reaches for the pre-v4 names `rounded`, `shadow`, `outline-none` — all renamed by v4. In v4 those selectors are removed, so the card loses its intent (the intended `rounded-sm`/`shadow-sm`/`outline-hidden` no longer exist). The repo's `board-list.tsx:201` shows the correct v4 spelling (`rounded-lg`, `shadow-sm`), which is what a v4 upgrade compiles to cleanly.

### §7 — Know v4 made Tailwind core-plugin directives v3-removed (@tailwind base/components/utilities → @import "tailwindcss";) and the important modifier moves to the end (bg-red-500!)

**Simple — right**
```css
@import "tailwindcss";          /* v4 single entrypoint */
```
```tsx
<div className="bg-red-500!">   /* important modifier: trailing ! in v4 */
```

**Simple — wrong** — violates: "Know v4 made Tailwind core-plugin directives v3-removed (@tailwind base/components/utilities → @import ...) and the important modifier moves to the end (bg-red-500!)"
```css
@tailwind base;      /* v3-removed directive, not an issue in v4 */
@tailwind components;
@tailwind utilities;
```
```tsx
<div className="!bg-red-500">   /* v3 important prefix — v4 wants bg-red-500! */
```

Why it fails: the three `@tailwind …` directives were removed in v4 — the single `@import "tailwindcss";` replaces them (base/components/utilities are one layer now). And the important modifier swapped sides: v3's leading `!` (`!bg-red-500`) moved to a trailing `!` (`bg-red-500!`) in v4, so the old prefix syntax doesn't apply importance.

**Complex — right**
The quotery.io UI migrates to the v4 single entrypoint — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/index.css:1-4`:
```css
@import "tailwindcss";
@import "@fontsource-variable/plus-jakarta-sans";
@import "tw-animate-css";
@plugin "@tailwindcss/typography";
```
**Complex — wrong** — violates: "Know v4 made Tailwind core-plugin directives v3-removed (@tailwind base/components/utilities → @import ...) and the important modifier moves to the end (bg-red-500!)"
```css
/* ui/src/index.css — a v3-era entrypoint that no longer compiles in v4 */
@tailwind base;
@tailwind components;
@tailwind utilities;
```
```tsx
// ui/src/components/Required.tsx — v3 important prefix on a form control
<input className="!border-red-500" placeholder="required" />
```
Why it fails: the `@tailwind base/components/utilities` directives are removed in v4, so this entrypoint fails to build — it must be `@import "tailwindcss";` exactly as the real `index.css:1` does. And the form control's `!border-red-500` uses the v4-dropped leading `!`; v4 requires `border-red-500!`. These are the two mechanical breaks the upgrade guide's compatibility layer exists to catch.

### §8 — Target v4.3 docs as current; the PostCSS/Vite/CLI tools moved to @tailwindcss/postcss, @tailwindcss/vite, @tailwindcss/cli packages

**Simple — right**
```bash
# vite.config.ts — v4 install
import tailwindcss from "@tailwindcss/vite"
plugins: [react(), tailwindcss()]
```
```bash
# package.json
"devDependencies": { "tailwindcss": "^4.2.3", "@tailwindcss/vite": "^4.2.3" }
```
**Simple — wrong** — violates: "Target v4.3 docs as current; the PostCSS/Vite/CLI tools moved to @tailwindcss/postcss, @tailwindcss/vite, @tailwindcss/cli packages"
```js
// postcss.config.js — the tailwindcss 3.x PostCSS plugin
module.exports = { plugins: { tailwindcss: {}, autoprefixer: {} } }
```
Why it fails: the `tailwindcss` PostCSS plugin used by v3 is replaced by `@tailwindcss/postcss` in v4; similarly `@tailwindcss/vite` (Vite) and `@tailwindcss/cli` (CLI). Referencing the v3 plugin path (or relying on `autoprefixer`, which v4 no longer needs) is outdated and won't match the v4.3 docs.

**Complex — right**
Both quotery.io frontends install v4 through `@tailwindcss/vite` — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/package.json:107` and `/Users/diogo/github-archive/repos/dhdtech/quotery.io/landing_page/package.json:44`:
```json
// ui/package.json & landing_page/package.json
"@tailwindcss/vite": "^4.2.2",
"tailwindcss": "^4.2.2"
```
```ts
// ui/vite.config.ts
import tailwindcss from "@tailwindcss/vite"
export default defineConfig({ plugins: [react(), tailwindcss()] })
```
**Complex — wrong** — violates: "Target v4.3 docs as current; the PostCSS/Vite/CLI tools moved to @tailwindcss/postcss, @tailwindcss/vite, @tailwindcss/cli packages"
```json
// ui/package.json — a stale v3 toolchain
"devDependencies": {
  "tailwindcss": "^3.4.0",
  "postcss": "^8.4.0",
  "autoprefixer": "^10.4.0"
}
```
```js
// ui/postcss.config.cjs — v3 plugin wiring
module.exports = { plugins: { tailwindcss: {}, autoprefixer: {} } }
```
Why it fails: this pins the v3 package set (`tailwindcss` + `postcss` + `autoprefixer`) and the v3 PostCSS plugin — but v4 ships `@tailwindcss/vite` (as `ui/package.json:107` actually pins `^4.2.2`) and drops `autoprefixer` entirely. Using the v3 wiring against v4.3 docs contradicts the repo's real install and will not see the current v4.3 tooling API.
