# jbe-30yr examples — styling-ux.md § non-tailwind-token-governance

### §1 — Declare global design tokens once on the `:root` pseudo-class and reference them via `var()` everywhere, giving one canonical source for project-wide changes

**Simple — right**
```css
:root {
  --color-brand: #f59e0b;
  --color-text-primary: #0f172a;
}
.button { background: var(--color-brand); }
```
**Simple — wrong** — violates: "Declare global design tokens once on the :root pseudo-class and reference them via var() everywhere"
```css
.button { background: #f59e0b; }
.badge { background: #f59e0b; }
```
Why it fails: the brand hex is hard-coded in two rules; when the brand colour changes there is no single canonical source and the search-and-replace must catch every use. The rule requires one `:root` declaration plus `var()` references so a project-wide change edits one line.

**Complex — right**
```css
/* ui/src/index.css — single canonical global token source */
:root {
  --color-background: #ffffff;
  --color-primary: #0f172a;
  --color-accent: #f59e0b;
  --radius: 0.625rem;
}
```
```tsx
// ui/src/features/portal/pages/portal.tsx:1074 — consumed via var()
style={{ borderRadius: "var(--radius-xs, 4px)" }}
```
**Complex — wrong**
```tsx
const accent = "#f59e0b"
// ...sprinkling accent.hex and hand-typed hexes across components
```
Why it fails: this re-introduces a per-component hex constant that bypasses the `:root` token; any rebrand touches every component instead of the one token in `ui/src/index.css`. The project's canonical source is the `:root` / `@theme` block (ui/src/index.css:16-65, landing_page/src/index.css:5-51), so component code must reference it through `var()`.

### §2 — Scope tokens to a component/host by declaring them in that ruleset when a token should not leak document-wide

**Simple — right**
```css
.card { --chip-bg: teal; }
.card .chip { background: var(--chip-bg); }
```
**Simple — wrong** — violates: "Scope tokens to a component/host by declaring them in that ruleset"
```css
:root { --chip-bg: teal; }   /* leaks document-wide */
```
Why it fails: the token is promoted to the root scope so it inherits into every descendant, including unrelated components that happen to read `--chip-bg`. The rule says declare it inside the owning ruleset so the value is confined to the component/host.

**Complex — right**
```tsx
// ui/src/shared/ui/tabs.tsx:107-108 — accent is scoped to each trigger, not global
<TabsPrimitive.Trigger
  style={{
    "--tab-accent": accent.hex,       // #EF4444 | #F59E0B | #34D399 | #94A3B8
    "--tab-accent-rgb": accent.rgb,   // "239, 68, 68" ...
  } as React.CSSProperties}
  className={cn("tab-ion-halo", color && "data-[state=active]:text-[var(--tab-accent)]", ...)}
/>
```
```css
/* ui/src/index.css:151-186 — pseudo-elements read the host-scoped token */
.tab-ion-halo::after {
  background: var(--tab-accent, #F59E0B);          /* consumed locally */
  box-shadow: 0 0 10px var(--tab-accent, rgba(245, 158, 11, 0.6)), ...;
}
```
**Complex — wrong**
```tsx
// Hoisting the accent to :root instead of scoping to the trigger
useEffect(() => {
  const root = document.documentElement
  root.style.setProperty("--tab-accent", accent.hex) // overwrites on every tab switch
  root.style.setProperty("--tab-accent-rgb", accent.rgb)
}, [color])
```
Why it fails: writing the token to `document.documentElement` makes it document-wide, so every `tab-ion-halo` inherits whichever accent was set last — two tabs with different colours fight each other and the active one is never correct. The repo's real scoping (ui/src/shared/ui/tabs.tsx:107-108) sets the tokens on the trigger element itself, keeping each tab's accent isolated.

### §3 — Register strongly-typed tokens with the `@property` at-rule (`syntax`, `inherits`, `initial-value`) so only valid values substitute and invalid ones fall back to a guaranteed value

**Simple — right**
```css
@property --progress-ratio {
  syntax: "<percentage>";
  inherits: true;
  initial-value: 0%;
}
.bar { width: var(--progress-ratio); }
```
**Simple — wrong** — violates: "Register strongly-typed tokens with the @property at-rule (syntax, inherits, initial-value)"
```css
:root { --progress-ratio: 0; }   /* untyped; anything substitutes */
```
Why it fails: an unregistered custom property is untyped and unvalidated — assigning a string, a length, or garbage substitutes as-is and the computed value is unusable. Registering with `syntax` guarantees only valid values apply and anything else falls back to `initial-value`.

**Complex — right**
```css
/* Typed token so layout receives either a valid angle or a guaranteed safe fallback */
@property --sheen-angle {
  syntax: "<angle>";
  inherits: false;
  initial-value: 45deg;
}
.sheen {
  background: conic-gradient(from var(--sheen-angle), #fff0 0deg, #fff8 45deg, #fff0 90deg);
}
```
```tsx
// ui/src/shared/ui/sparkline.tsx — angle set from a numeric model
style={{ "--sheen-angle": `${data.angle}deg` } as React.CSSProperties}
```
**Complex — wrong**
```css
:root { --sheen-angle: "steep"; }   /* unregistered, no syntax */
.sheen { background: conic-gradient(from var(--sheen-angle), ...); }
```
Why it fails: `--sheen-angle: "steep"` is a `<string>`; with no `@property` syntax the browser substitutes it directly into `conic-gradient(from ...)`, producing an invalid gradient that fails to render. A registered `syntax: "<angle>"` would instead drop the invalid value and use `initial-value: 45deg`, so the sheen always paints. (This project does not yet use `@property` — grep matches none — so the pattern is the governance target, not existing code.)

### §4 — Set `inherits: false` via `@property` when a token must not inherit from a parent scope, so children use `initial-value` instead of the parent's value

**Simple — right**
```css
@property --line-width {
  syntax: "<length>";
  inherits: false;
  initial-value: 2px;
}
.outer { --line-width: 8px; }   /* does NOT cascade into children */
.inner { border-width: var(--line-width); }   /* 2px, not 8px */
```
**Simple — wrong** — violates: "Set `inherits: false` via `@property` when a token must not inherit from a parent scope"
```css
@property --line-width {
  syntax: "<length>";
  inherits: true;      /* parent value cascades */
  initial-value: 2px;
}
.outer { --line-width: 8px; }
.inner { border-width: var(--line-width); }   /* 8px — leaked from parent */
```
Why it fails: with `inherits: true` the child reads the parent's `8px`, silently coupling the inner element to an outer scope it should be independent of. Setting `inherits: false` makes `.inner` resolve to `initial-value` (`2px`) unless the scope is explicitly overridden.

**Complex — right**
```css
@property --data-grid-col-width {
  syntax: "<length> | <percentage>";
  inherits: false;
  initial-value: 1fr;
}
```
```tsx
// ui/src/features/inventory/components/data-grid.tsx — each column is self-contained
const columns = [
  { key: "sku", style: { "--data-grid-col-width": "2rem" } as React.CSSProperties },
]
```
**Complex — wrong**
```css
@property --data-grid-col-width { inherits: true; /* ... */ }
```
```tsx
// first column overrides cascade: because inherits: true, every sibling grid matches
const columns = [
  { key: "sku", style: { "--data-grid-col-width": "2rem" } },
  { key: "qty", style: { "--data-grid-col-width": "1rem" } },  // overridden back?
]
```
Why it fails: with `inherits: true` the DOM nesting of the grid cells makes the leaf resolve to the last inherited value instead of each cell's own `initial-value` when the sibling property is absent; a single override cascades through the tree. `inherits: false` confines each declaration to its own scope, so a cell with no inline token falls back to `1fr` rather than inheriting a sibling's width.

### §5 — Provide fallbacks through `var()`'s second argument and nest fallbacks for robustness when a token may be undefined

**Simple — right**
```css
.text { color: var(--text-color, #222); }
.multi { color: var(--text-color, var(--fallback-color, #222)); }
```
**Simple — wrong** — violates: "Provide fallbacks through var()'s second argument ... and nest fallbacks for robustness"
```css
.text { color: var(--text-color); }   /* no fallback */
```
Why it fails: if `--text-color` is undefined the property becomes "invalid at computed-value time" and the declaration is dropped entirely, so `color` falls back to inherited/initial — often invisible text. The second argument guarantees a value, and nesting adds a second defence when the outer fallback token may itself be missing.

**Complex — right**
```css
/* ui/src/index.css:155,178,186 — Ionic Halo tabs with fallbacks and nested RGB fallback */
.tab-ion-halo::after {
  background: var(--tab-accent, #F59E0B);
}
.tab-ion-halo::before {
  background: radial-gradient(... rgba(var(--tab-accent-rgb, 245, 158, 11), 0.18) ...);
}
```
```tsx
// ui/src/features/portal/pages/portal.tsx:1076 — inline fallback when the sizing token is undefined
border-radius: var(--radius-xs, 4px);
```
**Complex — wrong**
```css
.tab-ion-halo::before {
  background: radial-gradient(ellipse 70% 90% at 50% 100%, rgba(var(--tab-accent-rgb), 0.18) 0%, ...);
}
```
Why it fails: `var(--tab-accent-rgb)` has no second argument; the moment a trigger is rendered without inline `--tab-accent-rgb` the whole `rgba(...)` becomes invalid and the gradient glow silently disappears. The real implementation (ui/src/index.css:155) supplies the `245, 158, 11` fallback inside the `var()` so the halo still renders even when the inline token is absent.

### §6 — Remember `var()` cannot be used in media queries, container queries, property names, or selectors, so define breakpoint-scale tokens in CSS, not via `var()` substitution

**Simple — right**
```css
@media (max-width: 640px) {
  .grid { grid-template-columns: 1fr; }
}
@media (min-width: 641px) {
  .grid { grid-template-columns: var(--cols, 3fr); }
}
```
**Simple — wrong** — violates: "var() cannot be used in media queries ... define breakpoint-scale tokens in CSS"
```css
:root { --breakpoint-sm: 640px; }
@media (max-width: var(--breakpoint-sm)) {  /* invalid — custom props don't resolve here */
  .grid { grid-template-columns: 1fr; }
}
```
Why it fails: media and container queries are evaluated before custom-property substitution — `var()` in their condition is dropped and the query never matches. Breakpoints belong in the CSS media-query text, not in `:root` tokens.

**Complex — right**
```css
/* ui/src/index.css:419,484,506,592 — reduced-motion media queries never use var() */
@media (prefers-reduced-motion: no-preference) {
  .reveal { animation: fade-up 0.35s ease-out both; }
}
@media (prefers-reduced-motion: reduce) {
  .reveal { animation-duration: 1ms; animation-iteration-count: 1; }
}
```
**Complex — wrong**
```css
@property --motion-pref { syntax: "<custom-ident>"; inherits: true; initial-value: reduce; }
@media (var(--motion-pref)) {   /* invalid — selector/media conditions can't read var() */
  .reveal { animation: fade-up 0.35s; }
}
```
Why it fails: the media condition `(var(--motion-pref))` cannot resolve a custom property, so the query is ignored and desktop users never get the motion. The repo drives this branch with the literal `@media (prefers-reduced-motion: reduce)` block (ui/src/index.css:419) — the media query text, not a token.

### §7 — Treat token names as case-sensitive (`--my-color` and `--My-color` are distinct) and adopt one naming convention so tokens are unambiguous

**Simple — right**
```css
:root { --my-color: #111; }
.one { color: var(--my-color); }
```
**Simple — wrong** — violates: "Treat token names as case-sensitive ... adopt one naming convention"
```css
:root { --my-color: #111; }
.two { color: var(--My-color); }   /* distinct, undefined -> declaration dropped */
```
Why it fails: custom property names are case-sensitive, so the `--My-color` reference is a different, undefined token; `color` becomes invalid at computed-value time. One convention prevents two near-identical spellings from silently poisoning reads.

**Complex — right**
```css
/* ui/src/index.css:151,178,186 — kebab-case convention used consistently */
.tab-ion-halo::before { background: ... var(--tab-accent-rgb, 245, 158, 11) ...; }
.tab-ion-halo::after  { background: var(--tab-accent, #F59E0B); }
```
```tsx
// ui/src/shared/ui/tabs.tsx:107-108 — the same kebab-case names written back consistently
style={{ "--tab-accent": accent.hex, "--tab-accent-rgb": accent.rgb } as React.CSSProperties}
```
**Complex — wrong**
```css
.tab-ion-halo::after { background: var(--tab-Accent, #F59E0B); }
```
```tsx
style={{ "--tab-accent": accent.hex } as React.CSSProperties}
```
Why it fails: the CSS reads `--tab-Accent` but the component writes `--tab-accent`; because names are case-sensitive these are unrelated tokens, so the declared fallback `#F59E0B` is used instead of the component's real semantic accent for every tab. A single kebab-case convention (as in ui/src/index.css:151-186 vs ui/src/shared/ui/tabs.tsx:107-108) keeps the writer and the reader referring to the same token.
