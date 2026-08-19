# jbe-30yr examples — tailwind.md § css-first-theme-config

Section: **CSS-first @theme configuration (tokens, inline, static, @source, @custom-variant, @utility)** — 8 rules.

Real project stack: React 19, Vite 8, TS 6, Tailwind 4 (`@tailwindcss/vite`), TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI. Project grounding: `ui/src/index.css` (Tailwind 4 `@import "tailwindcss"` at line 1, tokens in a single top-level `@theme` at `index.css:6-66`, dark mode via `:root.dark` overrides in `@layer base` at `index.css:85`).

---

### §1 — Define all design tokens in CSS via @theme, which both generates utilities and emits CSS variables, replacing tailwind.config.js.
**Simple — right**
<table border="1"><tr><td></td></tr></table>
<code>
// src/index.css — Tailwind 4, no tailwind.config.js at all
@import "tailwindcss";

@theme {
  --font-sans: "Plus Jakarta Sans Variable", system-ui, sans-serif;
  --color-primary: #0f172a;
  --color-accent: #f59e0b;
  --color-destructive: #dc2626;
}
</code>
**Simple — wrong** — violates: "Define all design tokens in CSS via @theme ... replacing tailwind.config.js"
<code>
// tailwind.config.js — the v3 file Tailwind 4 no longer reads
module.exports = {
  theme: {
    extend: {
      colors: { primary: "#0f172a", accent: "#f59e0b" },
      fontFamily: { sans: ["Plus Jakarta Sans Variable", "sans-serif"] },
    },
  },
};
</code>
Why it fails: Tailwind 4 drops `tailwind.config.js`; a v3 config file is inert under `@tailwindcss/vite`. Tokens declared only there generate no utilities (`bg-primary`, `text-accent`) and no `--color-*` CSS variables at runtime — there is no single source of truth, so utilities silently resolve only to the built-in palette.

**Complex — right**
<code>
// ui/src/index.css — this is exactly how the project does it (index.css:6-66):
// one top-level @theme holding every brand token; each key auto-generates a
// utility (--color-primary -> bg-primary/text-primary/...) and a CSS var.
@import "tailwindcss";

@theme {
  --font-sans: "Plus Jakarta Sans Variable", system-ui, sans-serif;
  --font-mono: "IBM Plex Mono", ui-monospace, monospace;

  --color-background: #ffffff;
  --color-foreground: #0f172a;
  --color-primary: #0f172a;
  --color-primary-foreground: #ffffff;
  --color-accent: #f59e0b;
  --color-destructive: #dc2626;
  --color-success: #059669;
  --color-ai: #7c3aed;
  --color-sidebar: #0f172a;
  --radius: 0.625rem;
  --radius-xs: 4px;
}
</code>
**Complex — wrong**
<code>
// ui/src/styles/tokens.ts — JS-side token "source of truth" that duplicates CSS
export const tokens = {
  primary: "#0f172a",
  accent: "#f59e0b",
  sidebar: "#0f172a",
} as const;
</code>
<code>
// Used like: style={{ backgroundColor: tokens.primary }} — bypasses theme entirely
<span style={{ backgroundColor: tokens.accent }} className="px-2 py-1 rounded-sm">
  Draft
</span>
</code>
Why it fails: It splits the design source of truth into a second (JS) surface. `@theme` is the single repo where brand tokens live and where `bg-primary` / `text-accent` / `bg-sidebar` utilities come from. Introducing `tokens.ts` means any renaming or dark-mode retheme must be edited twice and can drift — the JS map and the emitted `--color-*` variables disagree, and the element no longer inherits theme token behavior (e.g. no `dark:` swap). The project's `@theme` (`index.css:6-66`) is the only declaration site.

---

### §2 — Place @theme directives top-level in your stylesheet (never nested under a selector or media query).
**Simple — right**
<code>
@theme {
  --color-primary: #0f172a;
  --color-accent: #f59e0b;
}
</code>
**Simple — wrong** — violates: "Place @theme directives top-level in your stylesheet (never nested under a selector or media query)"
<code>
:root {
  @theme {
    --color-primary: #0f172a;
  }
}
</code>
Why it fails: `@theme` is a registration directive processed by Tailwind at build time, not a normal at-rule that holds in a selector block. Nested under `:root { ... }` it is not a valid top-level directive, so the tokens fail to generate utilities (`bg-primary`) and the compiler errors — the theme registration must sit at the top level of the stylesheet.

**Complex — right**
<code>
// ui/src/index.css — project structure: @imports, then @plugin, then a
// single TOP-LEVEL @theme (index.css:1-66). No nesting under a selector.
@import "tailwindcss";
@import "@fontsource-variable/plus-jakarta-sans";
@plugin "@tailwindcss/typography";

@theme {
  --font-sans: "Plus Jakarta Sans Variable", system-ui, sans-serif;
  --color-primary: #0f172a;
  --animate-fade-in: fade-in 0.35s ease-out forwards;
}
</code>
**Complex — wrong**
<code>
@layer base {
  html[data-theme="brand"] {
    @theme {
      --font-sans: "Plus Jakarta Sans Variable", sans-serif;
      --color-primary: #0f172a;
    }
  }
}
</code>
Why it fails: Dropping `@theme` inside a `@layer base` rule (or any selector/media nesting, as here under `html[data-theme="brand"]`) is invalid. Tailwind registers theme tokens at the stylesheet top level; a nested `@theme` is not honored, so `font-sans` and `bg-primary` would not be generated and the build rejects the invalid nesting — the project keeps its single top-level `@theme` (`index.css:6`) for this exact reason.

---

### §3 — Use @theme inline when a theme variable references another theme variable so the value inlines instead of resolving late.
**Simple — right**
<code>
@theme inline {
  --color-primary-foreground: var(--color-background);
}
</code>
**Simple — wrong** — violates: "Use @theme inline when a theme variable references another theme variable so the value inlines instead of resolving late"
<code>
@theme {
  --color-primary-foreground: var(--color-background);
}
</code>
Why it fails: There is no `inline`, so the emitted rule keeps `var(--color-background)` unresolved and `--color-primary-foreground` resolves against whatever `--color-background` is at use time. That defeats the purpose when you want the derived token's value fixed at build time; `@theme inline` substitutes the referenced variable's *value* into the output instead of leaving a late-resolving reference.

**Complex — right**
<code>
// ui/src/index.css — an inline token that depends on another theme var so the
// static value bakes in (contrast pairs stay paired even if the source token
// later moves).
@theme inline {
  /* derive the muted foreground from the same base the theme uses */
  --color-muted-foreground-hover: color-mix(in srgb, var(--color-muted-foreground) 80%, var(--color-background));
}
</code>
**Complex — wrong**
<code>
@theme {
  --color-muted-foreground-hover: color-mix(in srgb, var(--color-muted-foreground) 80%, var(--color-background));
}
</code>
Why it fails: Without `inline`, the token is not resolved when `@theme` is emitted; it stays as `color-mix(... var(--color-muted-foreground) ... var(--color-background))` and only re-evaluates where `--color-muted-foreground-hover` is consumed. If `--color-muted-foreground` changes later (e.g. per the project's `:root.dark` override at `index.css:100`), the hover token picks up that change dynamically rather than capturing the intended base value — `@theme inline` locks the derived value in at build time.

---

### §4 — Use @theme static to always emit CSS variables, even unused ones (e.g. for library exports).
**Simple — right**
<code>
@theme static {
  --color-accent-rgb: 245 158 11;
}
</code>
**Simple — wrong** — violates: "Use @theme static to always emit CSS variables, even unused ones (e.g. for library exports)"
<code>
@theme {
  --color-brand-glow: rgba(245, 158, 11, 0.25);
}
</code>
Why it fails: In a normal `@theme`, Tailwind only emits the CSS variables that a scanned utility actually references. An exported variable (or one consumed only by your own raw `var()` CSS) that no utility uses is tree-shaken away — `--color-brand-glow` never appears in the output bundle. `@theme static` forces every declared token to be emitted regardless of use.

**Complex — right**
<code>
// ui/src/index.css — tokens used by plain custom CSS (not Tailwind utilities)
// must be exported unconditionally, so they are declared in @theme static.
@theme static {
  /* consumed by `.portal-payment-primary` cascade at index.css:73 */
  --color-overlay: #000000;
  /* login 3D background consumes --color-bg-deep directly via var() */
  --color-bg-deep: #020617;
  --color-brand-glow: rgba(245, 158, 11, 0.25);
  --color-accent-glow: rgba(56, 189, 248, 0.2);
}
</code>
**Complex — wrong**
<code>
@theme {
  --color-bg-deep: #020617;
  --color-brand-glow: rgba(245, 158, 11, 0.25);
  --color-accent-glow: rgba(56, 189, 248, 0.2);
}
</code>
<code>
/* later consumed ONLY via raw var() in handwritten CSS, no utility ever
   references bg-bg-deep / bg-brand-glow */
.anomalous-hero {
  background: var(--color-bg-deep);
  box-shadow: 0 0 40px var(--color-accent-glow);
}
</code>
Why it fails: None of those tokens is referenced by any scanned utility, so a plain `@theme` drops them from the final CSS — `var(--color-bg-deep)` in the handwritten `.anomalous-hero` block resolves to an undefined variable, and the 3D login background renders with no surface. `@theme static` guarantees the variables are emitted so library/leaf CSS consumers always find them.

---

### §5 — Register additional scanned paths with @source for files Tailwind ignores by default (e.g. node_modules UI libs, separate view dirs).
**Simple — right**
<code>
@source "../node_modules/@acme/ui";
@source "./templates/";
</code>
**Simple — wrong** — violates: "Register additional scanned paths with @source for files Tailwind ignores by default"
<code>
/* classes used inside node_modules / templates are never picked up */
</code>
Why it fails: Tailwind auto-scans your project source (module graph + git-tracked text), but it ignores `node_modules` and other configured-away directories by default. Utilities that appear only inside a vendored UI lib or an out-of-tree templates dir are never generated, so those elements render unstyled. `@source <path>` explicitly adds a scan path Tailwind would otherwise skip.

**Complex — right**
<code>
// ui/src/index.css — top of the stylesheet (before @import). Registers
// directories Tailwind does not auto-scan so their utilities still generate.
@source "../node_modules/@radix-ui";
@source "../templates/emails/";
@source "../../landing_page/src/";

@import "tailwindcss";
@import "@fontsource-variable/plus-jakarta-sans";
</code>
Why it fails (context): not wrong — this is the fix. Without these `@source` lines, Radix wrapper classes, email template classes, and landing-page markup that the app imports would be invisible to the scanner and their utilities omitted; each `@source` line adds exactly the path the default detector ignores.

**Complex — wrong**
<code>
// ui/src/index.css — relies silently on defaults even though the app imports
// several out-of-tree modules that carry utility classes.
@import "tailwindcss";
@import "@fontsource-variable/plus-jakarta-sans";

/* email templates + a shared Radix wrapper live outside ui/src and are
   never picked up — their bg-primary / text-accent classes do not exist */
</code>
Why it fails: `@fontsource` resolves via the node module graph, but the Radix wrapper and the email/landing templates are not part of `ui/src`, so Tailwind's default scanner never sees their `bg-primary`, `text-muted-foreground`, `rounded-sm` classes. Result: those utilities are absent from the CSS and the imported components render unstyled — exactly the gap `@source` (rule §5, `index.css` top) must close.

---

### §6 — Force-specific class generation with @source inline("...") when classes come from data not visible in scanned text.
**Simple — right**
<code>
@source inline("bg-red-500 text-white hover:bg-red-600");
</code>
**Simple — wrong** — violates: "Force-specific class generation with @source inline(\"...\") when classes come from data not visible in scanned text"
<code>
/* status map built at runtime — classes never appear in any source file */
const STATUS_BADGE = { paid: "bg-green-500", pending: "bg-amber-500" };
</code>
Why it fails: Tailwind scans source files as plain text; a `STATUS_BADGE` map whose class strings exist only in shipped/minified JS is not present in any scanned `.tsx` file. Those utilities are omitted and the runtime badge renders with no background. `@source inline("...")` forces Tailwind to generate exactly those classes regardless of whether any file contains them.

**Complex — right**
<code>
// ui/src/index.css — status badge classes are data-driven (DB enum -> class map),
// so they are force-generated via @source inline so `bg-emerald-500` etc. exist.
@source inline(
  "bg-emerald-500 bg-amber-500 bg-slate-500 bg-red-500 " +
  "text-white font-medium rounded-full"
);

@import "tailwindcss";
</code>
<code>
// ui/src/features/quotes/StatusBadge.tsx — runtime map the scanner can't see
const STATUS_CLASS: Record<QuoteStatus, string> = {
  draft: "bg-slate-500",
  sent: "bg-amber-500",
  accepted: "bg-emerald-500",
  declined: "bg-red-500",
};
export function StatusBadge({ status }: { status: QuoteStatus }) {
  return (
    <span className={`${STATUS_CLASS[status]} text-white font-medium rounded-full px-2 py-0.5 text-xs`}>
      {t(`quote.status.${status}`)}
    </span>
  );
}
</code>
**Complex — wrong**
<code>
// ui/src/features/quotes/StatusBadge.tsx — relies on the scanner finding the
// classes, but the strings live only in this TS object; a fresh build must
// already have guessed them.
const STATUS_CLASS: Record<QuoteStatus, string> = {
  draft: "bg-slate-500",
  sent: "bg-amber-500",
  accepted: "bg-emerald-500",
  declined: "bg-red-500",
};
export function StatusBadge({ status }: { status: QuoteStatus }) {
  return (
    <span className={`${STATUS_CLASS[status]} text-white font-medium rounded-full px-2 py-0.5 text-xs`}>
      {t(`quote.status.${status}`)}
    </span>
  );
}
</code>
Why it fails: The data-driven `STATUS_CLASS` values (`bg-emerald-500`, `bg-amber-500`, …) never appear as literal text in a scanned source file — Tailwind reads markup as plain text and cannot see the runtime keys or the shipped bundle. Absent `@source inline("...")` (rule §6), those four background utilities are never generated and every badge renders with no background color, breaking the status list regardless of which enum value is active.

---

### §7 — Declare custom dark-mode or theme selectors with @custom-variant (e.g. @custom-variant dark (&:where(.dark, .dark *))).
**Simple — right**
<code>
@custom-variant dark (&:where(.dark, .dark *));
</code>
**Simple — wrong** — violates: "Declare custom dark-mode or theme selectors with @custom-variant"
<code>
/* default dark: is bound to prefers-color-scheme */
<div className="dark:bg-slate-800">...</div>
</code>
Why it fails: Out of the box, `dark:` in Tailwind 4 responds to the `prefers-color-scheme` media query, not to a `.dark` class. A class-toggled theme therefore has no effect — `dark:bg-slate-800` never applies under `.dark`. `@custom-variant dark (&:where(.dark, .dark *))` rebinds `dark:` to a `.dark` ancestor so class-driven theming works.

**Complex — right**
<code>
// ui/src/index.css — project drives theme via a .dark class on <html> (seen in
// the `:root.dark` overrides at index.css:85), so dark:* utilities must follow
// that class, not the OS media query. Declared once at the top.
@custom-variant dark (&:where(:root.dark, .dark, :root.dark *));

@import "tailwindcss";

.toolbar {
  background: var(--color-muted);
}
</code>
<code>
// ui/src/shared/components/Toolbar.tsx — dark:* now matches the project's
// class-toggled theme
export function Toolbar() {
  return (
    <div className="bg-white dark:bg-slate-900 border border-border rounded-md p-2">
      {/* toolbar actions */}
    </div>
  );
}
</code>
**Complex — wrong**
<code>
// ui/src/index.css — leaves dark: on the default OS-media mode while the app
// toggles a .dark class; @custom-variant dark is never declared.
@import "tailwindcss";

@theme {
  --color-muted: #f8fafc;
}
</code>
<code>
// ui/src/shared/components/Toolbar.tsx — class toggling that never takes effect
export function Toolbar() {
  return (
    <div className="bg-white dark:bg-slate-900 border border-border rounded-md p-2">
      {/* toolbar actions */}
    </div>
  );
}
</code>
Why it fails: The app toggles `.dark` on `<html>` (mirroring the project's `:root.dark` overrides at `index.css:85`), but `dark:` still resolves to `@media (prefers-color-scheme: dark)` because no `@custom-variant dark` is declared. A user on a light-OS machine with the app set to dark gets white toolbar surfaces — the `dark:bg-slate-900` never fires. Rule §7 mandates `@custom-variant dark (&:where(.dark, .dark *))` (here: matching `:root.dark`) so class-driven theming governs `dark:*`.

---

### §8 — Define genuinely new, variant-composable utilities with @utility instead of plain CSS classes.
**Simple — right**
<code>
@utility text-balance {
  text-wrap: balance;
}
</code>
**Simple — wrong** — violates: "Define genuinely new, variant-composable utilities with @utility instead of plain CSS classes"
<code>
.text-balance {
  text-wrap: balance;
}
</code>
Why it fails: A plain CSS class is not a utility — it cannot take variants (`hover:text-balance`, `md:text-balance`), cannot be picked up for responsive/state prefixes, and is subject to cascade order alongside theme utilities. `@utility` registers a first-class, variant-composable utility that behaves like a core Tailwind utility.

**Complex — right**
<code>
// ui/src/index.css — a genuinely new utility that must compose with hover:,
// md:, dark:, and other prefixes like a built-in utility.
@utility glass-surface {
  background: color-mix(in oklch, var(--color-background) 60%, transparent);
  backdrop-filter: blur(12px);
  border: 1px solid var(--color-border);
}
</code>
<code>
// ui/src/features/portal/Header.tsx — composed with variants in markup
export function PortalHeader() {
  return (
    <header className="glass-surface md:glass-surface border-border">
      {/* live search, cart badge, tenant identity */}
    </header>
  );
}
</code>
**Complex — wrong**
<code>
// ui/src/index.css — same visual goal as a plain class (rule §8)
.glass-surface {
  background: color-mix(in oklch, var(--color-background) 60%, transparent);
  backdrop-filter: blur(12px);
  border: 1px solid var(--color-border);
}
</code>
<code>
// ui/src/features/portal/Header.tsx — tries to compose but the class has no
// variant machinery, so the hover/md modifiers are inert or lost
<header className="glass-surface hover:glass-surface">
  {t("portal.header.search")}
</header>
</code>
Why it fails: `hover:glass-surface` requires `glass-surface` to be a real utility Tailwind can branch on; as a hand-written class it is not variant-aware, so the hover variant never generates and the header style cannot be toggled or scoped the way a first-class utility can. Rule §8 says define a *new* composable utility with `@utility glass-surface { ... }` instead — then `hover:`, `md:`, `dark:glass-surface` all compose normally.
