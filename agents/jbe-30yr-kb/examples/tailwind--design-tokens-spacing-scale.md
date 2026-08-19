# jbe-30yr examples — tailwind.md § design-tokens-spacing-scale

Real project reference for the Complex examples: `ui/src/index.css` (`@theme` block at :6, token reference in custom CSS at :202-203, :260, :279) in the quotery.io repo (React 19 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5 / zod 4 / react-hook-form / i18next / Radix UI).

### §1 — Drive spacing and sizing utilities (p-*, m-*, w-*, gap-*, max-h-*) from the --spacing variable, which defaults to 0.25rem and multiplies by integers.
**Simple — right**
```tsx
{/* gap-2 = 0.5rem = 2 × 0.25rem; p-4 = 1rem = 4 × 0.25rem */}
<div className="grid gap-2 p-4">…</div>
```
**Simple — wrong** — violates: "Drive spacing and sizing utilities from the --spacing variable, which defaults to 0.25rem and multiplies by integers"
```tsx
<div className="gap-[13px] p-[21px]">…</div>
```
Why it fails: `13px` and `21px` are not integer multiples of 0.25rem (the --spacing base), so they fall off the scale and cannot be changed globally by overriding `--spacing`. Any value that is on-scale (gap-2=8px, p-4=16px) must use the utility; arbitrary literals are only for genuinely off-scale one-offs.
**Complex — right**
```tsx
// ui/src/components/quote/QuoteLineGrid.tsx (representative)
import type { InvoiceLine } from "@/features/invoices/schema";

export function QuoteLineGrid({ lines }: { lines: InvoiceLine[] }) {
  return (
    <div className="grid gap-3 md:grid-cols-2">
      {lines.map((l) => (
        <div key={l.id} className="rounded-lg border p-4">
          <div className="flex items-center justify-between gap-2">
            <span className="font-medium text-sm text-foreground">{l.description}</span>
          </div>
        </div>
      ))}
    </div>
  );
}
```
Why it fails (if wrong): nothing — this is the on-scale baseline: `gap-3` (0.75rem) and `p-4` (1rem) both derive from the `--spacing` scale, so a global `--spacing` override retunes the whole grid.
**Complex — wrong**
```tsx
export function QuoteLineGrid({ lines }: { lines: InvoiceLine[] }) {
  return (
    <div className="grid gap-[15px] md:grid-cols-2">
      {lines.map((l) => (
        <div key={l.id} className="rounded-lg border p-[23px]">
          …
        </div>
      ))}
    </div>
  );
}
```
Why it fails: `gap-[15px]` and `p-[23px]` are arbitrary literals that ignore the scale. They are consistent-looking but break one global `--spacing` override: retuning spacing for a density setting would move every on-scale neighbor and leave these frozen, producing uneven layouts.

### §2 — Customize the whole spacing scale once by overriding --spacing in @theme, not by adding arbitrary spacing values everywhere.
**Simple — right**
```css
@theme {
  --spacing: 0.25rem; /* whole scale keyed off one token */
}
```
**Simple — wrong** — violates: "Customize the whole spacing scale once by overriding --spacing in @theme, not by adding arbitrary spacing values everywhere"
```css
@theme {
  --spacing-13: 3.25rem;  /* ad-hoc step */
  --spacing-17: 4.25rem;  /* another ad-hoc step */
}
```
Why it fails: adding bespoke `--spacing-13`/`--spacing-17` steps grows the scale with one-off values instead of retuning the single `--spacing` base. The intent of a custom scale is achieved by overriding `--spacing` once; per-step tokens fragment the design system and are easy to lose track of.
**Complex — right**
```css
/* ui/src/index.css */

@theme {
  --spacing: 0.25rem;
  /* tighter workspace density across the app */
  --color-background: #ffffff;
  --color-foreground: #0f172a;
  /* …all other tokens live here too… */
}
```
**Complex — wrong**
```css
@theme {
  --spacing: 0.25rem;
  --spacing-18: 4.5rem;  /* for the report footer, only here */
}

.report-footer {
  padding-left: 4.5rem;   /* hard-coded, ignores the token entirely */
}
```
Why it fails: the footer both introduces a bespoke `--spacing-18` step *and* re-hard-codes `4.5rem` in custom CSS, so the token is dead weight. The right move is a single `--spacing` override (or an on-scale utility like `pl-18` if the step belongs on the scale); mixing an ad-hoc token with a raw literal leaves two sources of truth for the same value.

### §3 — Add a new design token (color, font, radius, shadow, etc.) via the matching --*- namespace in @theme so utilities generate automatically.
**Simple — right**
```css
@theme {
  --color-brand: #0284c7;
}
/* now bg-brand, text-brand, border-brand exist automatically */
```
**Simple — wrong** — violates: "Add a new design token via the matching --*- namespace in @theme so utilities generate automatically"
```css
:root {
  --brand: #0284c7;
}
```
Why it fails: `--brand` is not in a known namespace (`--color-*`, `--font-*`, `--radius-*`, …), so Tailwind generates no `bg-brand`/`text-brand` utilities — you'd have to hand-write `background: var(--brand)` everywhere. Namespacing the token in `@theme` is what makes its utilities generate automatically.
**Complex — right**
```css
/* ui/src/index.css @theme (line 6) — project already does this for --color-success, --color-ai */
@theme {
  --color-success: #059669;
  --color-success-foreground: #ffffff;
}
```
```tsx
// Generated utilities used directly:
export function PaymentStatus({ paid }: { paid: boolean }) {
  return (
    <span className={paid ? "bg-success text-success-foreground" : "bg-muted text-muted-foreground"}>
      {paid ? "Paid" : "Pending"}
    </span>
  );
}
```
**Complex — wrong**
```css
:root.dark {
  --brand-color: #059669;  /* namespace miss — no --color- prefix, declared outside @theme */
}

.success-badge {
  background: var(--brand-color); /* hand-wired, no utility generated */
}
```
Why it fails: because the token is neither inside `@theme` nor in a recognized `--color-*` namespace, no `bg-*` utility is generated and the component must fall back to manual CSS with `var(--brand-color)`. Declaring it as `--color-success` in `@theme` (matching the real project's `--color-success`/`--color-ai` pattern at ui/src/index.css:45-48) yields `bg-success` utilities that any component can use consistently.

### §4 — Reference tokens in custom CSS via theme variables (var(--color-...), --spacing(4), var(--radius-lg)) rather than re-declaring values.
**Simple — right**
```css
.card {
  border: 1px solid var(--color-border);
  border-radius: var(--radius-lg);
  padding: var(--spacing(4));
}
```
**Simple — wrong** — violates: "Reference tokens in custom CSS via theme variables rather than re-declaring values"
```css
.card {
  border: 1px solid #e2e8f0;
  border-radius: 0.75rem;
  padding: 1rem;
}
```
Why it fails: re-declaring the literal hex/rem values duplicates the theme for a second time. When the theme changes (e.g. the project re-tints `--color-border` for a dark override), custom CSS pointing at literals silently keeps the old value, so the card drifts from the design system.
**Complex — right**
```css
/* ui/src/index.css — matches the real custom-CSS token references (lines 202-203, 260, 279) */
* { border-color: var(--color-border); }
body { background: var(--color-background); color: var(--color-foreground); font-family: var(--font-sans); }

/* snippet panel */
.snippet-panel {
  background: color-mix(in oklch, var(--color-ring) 18%, transparent); /* ui/src/index.css:260 */
  border: 2px dashed color-mix(in oklch, var(--color-ring) 55%, transparent); /* :261 */
}
```
**Complex — wrong**
```css
* { border-color: #e2e8f0; }
body { background: #ffffff; color: #0f172a; font-family: "Plus Jakarta Sans Variable", system-ui, sans-serif; }

.snippet-panel {
  background: rgb(15 23 42 / 0.18);
  border: 2px dashed rgb(15 23 42 / 0.55);
}
```
Why it fails: every value is a raw literal duplicated from the `@theme` block (ui/src/index.css:6). The real file instead references `var(--color-ring)`, `var(--color-border)`, `var(--font-sans)` so the dark-mode `:root.dark` overrides (line 85) apply automatically; these literals freeze the light values and break in dark mode, and the hex for `#0f172a` is copied into three places.

### §5 — Use the derived pair-var pattern (e.g. --text-2xl--line-height) when you need the paired line-height of a text token.
**Simple — right**
```css
@theme {
  --text-2xl: 1.5rem;
  --text-2xl--line-height: 2rem; /* derived: --text-2xl--line-height */
}

.hero-title {
  line-height: var(--text-2xl--line-height);
}
```
**Simple — wrong** — violates: "Use the derived pair-var pattern (e.g. --text-2xl--line-height) when you need the paired line-height of a text token"
```css
.hero-title {
  line-height: 2rem;  /* guessed, not the paired value */
}
```
Why it fails: `2rem` is hard-coded and can drift from the actual paired line-height Tailwind assigns to `--text-2xl`. The derived `--text-2xl--line-height` token always tracks the font-size token's own pair, so you never guess.
**Complex — right**
```css
/* ui/src/index.css @theme (line 6) — pair-var pattern */
@theme {
  --text-2xl: 1.5rem;
  --text-2xl--line-height: 2rem;
  --font-sans: "Plus Jakarta Sans Variable", system-ui, sans-serif;
}
```
```tsx
// Headline component uses the derived paired line-height:
export function SectionTitle({ children }: { children: React.ReactNode }) {
  return (
    <h2 className="text-2xl font-semibold tracking-tight">
      <span style={{ lineHeight: "var(--text-2xl--line-height)" }}>{children}</span>
    </h2>
  );
}
```
**Complex — wrong**
```tsx
export function SectionTitle({ children }: { children: React.ReactNode }) {
  return (
    <h2 className="text-2xl font-semibold tracking-tight" style={{ lineHeight: "2.1rem" }}>
      {children}
    </h2>
  );
}
```
Why it fails: `2.1rem` is an arbitrary guess at the line-height instead of the derived `--text-2xl--line-height`. If typography tokens are retuned, this inline literal stays put and the headline stops sitting correctly in the vertical rhythm; the real fix references the paired var so it always matches `text-2xl`.

### §6 — Read design tokens in JavaScript via getComputedStyle(document.documentElement).getPropertyValue(...) instead of re-declaring them in JS.
**Simple — right**
```ts
const spacing = getComputedStyle(document.documentElement)
  .getPropertyValue("--spacing").trim(); // "0.25rem"
```
**Simple — wrong** — violates: "Read design tokens in JavaScript via getComputedStyle(...).getPropertyValue(...) instead of re-declaring them in JS"
```ts
const SPACING = "0.25rem";           // re-declared in JS
const ACCENT_HEX = "#f59e0b";        // duplicated from @theme
```
Why it fails: re-declaring token values in JS creates a second source of truth. When the theme is retuned (or swapped per-tenant via a `:root.dark` override), the JS literals keep stale values; reading `--spacing`/`--color-accent` through `getComputedStyle` always reflects the live theme.
**Complex — right**
```ts
// Reads the live accent color (the project re-themes --color-primary per tenant portal):
export function getThemeToken(name: string): string {
  return getComputedStyle(document.documentElement)
    .getPropertyValue(name).trim();
}

// Canvas export colors the stamp with whatever accent is live:
export function colorFromTheme(): string {
  const accent = getComputedStyle(document.documentElement)
    .getPropertyValue("--color-accent").trim(); // "#f59e0b"
  return accent || "#f59e0b"; // fallback only when unset
}
```
**Complex — wrong**
```ts
export const THEME_COLORS = {
  accent: "#f59e0b",
  primary: "#0f172a",
  border: "#e2e8f0",
} as const;

// Used in a canvas PDF stamp; declared once and never updated when theme changes.
```
Why it fails: `THEME_COLORS` duplicates the `@theme` block (ui/src/index.css:23-48). Because the app re-themes `--color-primary` per tenant portal (index.css:73-82) and toggles `:root.dark`, these JS literals freeze the default light palette — the stamp would always export the wrong accent. Reading `--color-accent`/`--color-primary` via `getComputedStyle` yields the actual live values.

### §7 — Wipe an entire namespace (e.g. --color-*: initial) when you want to fully replace defaults, or --*: initial to disable all defaults.
**Simple — right**
```css
@theme {
  --color-*: initial;      /* drop every default color, add only yours */
  --color-brand: #0284c7;
}
```
**Simple — wrong** — violates: "Wipe an entire namespace when you want to fully replace defaults, or --*: initial to disable all defaults"
```css
@theme {
  --color-brand: #0284c7; /* added on top of defaults */
}
```
Why it fails: without `--color-*: initial` the default palette stays active, so stray `bg-blue-500`/`text-red-500` classes still work and the design system is not actually replaced — you get your token plus an unpruned set of defaults competing for attention.
**Complex — right**
```css
/* ui/src/index.css @theme (line 6) — but for a slim, fully-owned theme: */
@theme {
  --color-*: initial;            /* wipe the default palette */
  --font-*: initial;             /* wipe default fonts */

  --color-background: #ffffff;
  --color-foreground: #0f172a;
  --color-primary: #0f172a;
  --color-primary-foreground: #ffffff;
  --color-accent: #f59e0b;
  --font-sans: "Plus Jakarta Sans Variable", system-ui, sans-serif;
}
```
**Complex — wrong**
```tsx
// A component relying on a default palette color that should not exist:
export function AlrightBadge() {
  // bg-sky-400 comes from the DEFAULT palette, not from the theme-owned tokens
  return <span className="bg-sky-400 text-white text-xs">OK</span>;
}
```
Why it fails: `bg-sky-400` is a default-palette utility. Because the theme did not wipe defaults with `--color-*: initial`, the default set is still present and the component slips through the design system's owned-token palette — producing an out-of-brand color that no `@theme` token governs. Wiping the namespace would surface this as a missing class at build time instead of silently shipping a rogue shade.
