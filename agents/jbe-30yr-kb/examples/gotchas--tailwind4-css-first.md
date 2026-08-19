# jbe-30yr examples — gotchas.md § tailwind4-css-first

Section: **Tailwind 4: CSS-first config, oklch colors, bg-linear renames** — 5 rules.

Real project stack: React 19, Vite 8, TS 6, Tailwind 4 (`@import "tailwindcss"` in `ui/src/index.css:1`, loaded through the `@tailwindcss/vite` plugin in `ui/vite.config.ts:12`), TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI. Project grounding: `ui/src/index.css` holds one top-level `@theme` (`index.css:6-66`), dark mode via `:root.dark` overrides in `@layer base` (`index.css:85`), and the codebase still ships dozens of legacy v3 `bg-gradient-to-*` classes (evidence in `ui/src/features/quotes/components/FinanceTab.tsx:57-61`, `ui/src/features/quotes/components/conversation-thread.tsx:229`, `ui/src/features/quotes/pages/quote-detail.tsx:507`, `ui/src/features/gamification/pages/performance.tsx:65`) that hydrate only because Tailwind 4 keeps them as deprecated-but-present renames.

---

### §1 — Configure Tailwind 4 in CSS using @theme instead of a tailwind.config.js; the JavaScript config file is optional and legacy in v4.
**Simple — right**
<code>
// src/index.css — Tailwind 4. No tailwind.config.js anywhere.
@import "tailwindcss";

@theme {
  --font-sans: "Plus Jakarta Sans Variable", system-ui, sans-serif;
  --color-primary: #0f172a;
  --color-accent: #f59e0b;
}
</code>
**Simple — wrong** — violates: "Configure Tailwind 4 in CSS using @theme instead of a tailwind.config.js; the JavaScript config file is optional and legacy in v4"
<code>
// tailwind.config.js — the v3 config file
module.exports = {
  theme: {
    extend: {
      colors: { primary: "#0f172a", accent: "#f59e0b" },
    },
  },
  plugins: [require("@tailwindcss/typography")],
};
</code>
Why it fails: Tailwind 4 no longer reads `tailwind.config.js` — the config is the `@theme` block in CSS. Under `@tailwindcss/vite`, a JavaScript config file is inert: `bg-primary`/`text-accent` generate no utilities and no `--color-*` variables, so the page silently falls back to the built-in palette. Tokens have two possible homes and neither is authoritative.

**Complex — right**
<code>
// ui/src/index.css — exactly how Quotery does it (index.css:6-66): a single
// top-level @theme declaring every brand token. Each --color-x key yields the
// utility (bg-primary, text-muted-foreground, ...) AND the matching CSS var,
// both derived from the same CSS source of truth.
@import "tailwindcss";
@import "tw-animate-css";
@plugin "@tailwindcss/typography";

@theme {
  --font-sans: "Plus Jakarta Sans Variable", system-ui, sans-serif;
  --font-mono: "IBM Plex Mono", ui-monospace, monospace;

  --color-background: #ffffff;
  --color-foreground: #0f172a;
  --color-muted: #f8fafc;
  --color-muted-foreground: #64748b;
  --color-primary: #0f172a;
  --color-primary-foreground: #ffffff;
  --color-accent: #f59e0b;
  --color-ai: #7c3aed;
  --color-destructive: #dc2626;
  --color-success: #059669;
  --color-link: #0284c7;
  --radius: 0.625rem;
}
</code>
**Complex — wrong**
<code>
// ui/src/index.css — the @theme is correct, but keep a config.js around too,
// with the same color keys duplicated in JS "so devs can tweak both"
@import "tailwindcss";

@theme {
  --color-primary: #0f172a;
  --color-accent: #f59e0b;
}

/* tailwind.config.js still present in the same PR */
export default {
  theme: { extend: { colors: { primary: "#0f172a", accent: "#f59e0b" } } },
};
</code>
Why it fails: Two competing definitions for the same token — one in CSS, one in a config file Tailwind 4 ignores. The JS copy lures a dev into editing a file that produces nothing; only the `@theme` block is read, so any token added to `tailwind.config.js` alone silently regenerates no utility. The section rule is violated because config is only "optional and legacy" when it is the sole config mechanism — keeping a dead duplicate is not optional, it is a trap. Every token must live in `@theme` or plain CSS, never in a second file.

---

### §2 — Define colors and spacing via CSS variables inside @theme so utilities are generated from them, not from a JS config object.
**Simple — right**
<code>
// src/index.css
@import "tailwindcss";

@theme {
  --color-brand: #7c3aed;
  --spacing-page-gutter: 1.5rem;
}
</code>
**Simple — wrong** — violates: "Define colors and spacing via CSS variables inside @theme so utilities are generated from them, not from a JS config object"
<code>
// src/index.css — hardcoded hex on the element, not a token
<div className="bg-[#7c3aed] p-6">Centered hero</div>
</code>
Why it fails: Arbitrary-value syntax (`bg-[#7c3aed]`, `p-6`) on the element defeats the token system at the call site: the color is a literal hex string that any other page can misspell or duplicate differently, and there is no `--color-brand` CSS variable emitted for theming or for a future `:root.dark` override. Utilities must derive from an `@theme` variable so every uses shares one definition.

**Complex — right**
<code>
// ui/src/index.css — Quotery's pattern (index.css:23-66): tokens in @theme
@theme {
  --color-background: #ffffff;
  --color-muted: #f8fafc;
  --color-muted-foreground: #64748b;
  --color-border: #e2e8f0;
  --color-primary: #0f172a;
  --color-accent: #f59e0b;
  --color-success: #059669;
  --color-ai: #7c3aed;
}
</code>
<code>
// ui/src/features/<page>/badge.tsx — the element just names the token;
// the utility bg-success exists only because --color-success is in @theme.
import { cn } from "@/shared/ui/utils";

export function PaidBadge({ className }: { className?: string }) {
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1 rounded-full bg-success/10 text-success",
        className
      )}
    >
      Paid
    </span>
  );
}
</code>
**Complex — wrong**
<code>
// ui/src/features/<page>/badge.tsx — same badge, hardcoded color literal
export function PaidBadge() {
  return (
    <span className="inline-flex items-center gap-1 rounded-full bg-[#059669]/10 text-[#059669]">
      Paid
    </span>
  );
}
</code>
Why it fails: The contrast with the right example: `bg-success/10 text-success` resolve from the `--color-success` token in `@theme`, so a single edit to `index.css` re-themes every badge in the app and a `:root.dark` override can swap it. The arbitrary `bg-[#059669]` value is frozen at the call site — change the brand emerald and this badge silently keeps the old green, and no `--color-success` variable exists for it. The rule mandates the utilities come "from them, not from a JS config object"; a literal hex on the element bypasses both and is even worse, because it is not tokenized at all.

---

### §3 — Express color tokens as oklch(…)/oklab free-form values in v4 and read them back as raw hwb/oklch, not expecting the old R/GB/HSL hex-resolved values.
**Simple — right**
<code>
// src/index.css — oklch token, read back as oklch
@theme {
  --color-accent: oklch(0.75 0.2 65);
}

/* elsewhere */
.quotery-button {
  box-shadow: 0 10px 20px -8px rgb(var(--color-accent-rgb) / 0.45);
}
</code>
**Simple — wrong** — violates: "Express color tokens as oklch(…)/oklab free-form values in v4 and read them back as raw hwb/oklch, not expecting the old R/GB/HSL hex-resolved values"
<code>
@theme {
  --color-accent: oklch(0.75 0.2 65);
}

/* expecting the hex/HSL you "used to get back" */
.quotery-button {
  transition: background-color 150ms ease;
  background-color: var(--color-accent); /* fine */
  color: hsl(40, 95%, 55%);              /* hand-written HSL — author guessed the hue */
}
</code>
Why it fails: Tailwind 4 stores color tokens as the raw value, so `--color-accent` resolves to `oklch(0.75 0.2 65)` — there is no hex/HSL number to copy. Hand-writing `hsl(...)` next to it assumes the value is hex-resolvable and will drift from the token the moment the token changes. Read the token back as oklch/oklab (or as a registered `--color-*-rgb` companion) rather than re-deriving a different color space by hand.

**Complex — right**
<code>
// ui/src/index.css — Quotery registers an RGB companion for alpha compositing,
// but reads color tokens back raw where the value itself is needed.
@theme {
  --color-accent: #f59e0b;
  --color-accent-rgb: 245 158 11;      /* for rgb(var(--color-accent-rgb) / .45) alpha */
}

/* index.css:558-561 — the Quotery button glow uses the RGB companion */
.quotery-button {
  transition: transform 220ms cubic-bezier(0.34, 1.56, 0.64, 1), box-shadow 200ms ease;
}
.quotery-button:hover {
  box-shadow:
    0 10px 20px -8px rgb(var(--color-accent-rgb) / 0.45),
    0 0 0 3px rgb(var(--color-accent-rgb) / 0.15);
}

/* index.css:209 — scrollbar thumb reads a raw oklch value back as oklch */
* {
  scrollbar-color: oklch(0.55 0 0 / 0.4) transparent;
}
</code>
**Complex — wrong**
<code>
// ui/src/index.css — claiming the token "resolves" to a specific color space
@theme {
  --color-accent: #f59e0b;   /* hex is fine in v4, but... */
}

/* a component tries to read the *hex* back and hand-build CSS vars */
.quotery-button:hover {
  box-shadow: 0 0 0 3px rgb(245, 158, 11 / 0.15); /* comma syntax + / alpha = invalid */
}

/* or worse — assume oklch input round-trips to hex for opacity */
.text-accent\/50 { color: rgba(245, 158, 11, 0.5); }
</code>
Why it fails: In the first fragment, `rgb(245, 158, 11 / 0.15)` mixes comma-separated channels with a slash separator — invalid CSS that the browser drops, so the glow never appears. In the second, manually re-deriving `rgba(...)` from a hex token duplicates the alpha math by hand, so changing the alpha at the class level breaks silently and the `\/`-escaped utility name does not exist as a real Tailwind class. The section rule: read tokens back as their raw space (oklch/oklab/hwb), drive alpha through a registered `--color-*-rgb` companion or `color-mix(in oklch, ...)`, never re-derive the color in JS/hand-written CSS from a value you assumed the engine resolved for you.

---

### §4 — Use the renamed gradient utility bg-linear-to-r (formerly bg-gradient-to-r) for linear gradients in v4.
**Simple — right**
<code>
// v4 renamed utility
<div className="bg-linear-to-r from-primary to-primary/40">Split header</div>
</code>
**Simple — wrong** — violates: "Use the renamed gradient utility bg-linear-to-r (formerly bg-gradient-to-r) for linear gradients in v4"
<code>
// legacy v3 name
<div className="bg-gradient-to-r from-primary to-primary/40">Split header</div>
</code>
Why it fails: `bg-gradient-to-*` is the v3 utility; v4 renamed it to `bg-linear-to-*`. In a fresh Tailwind 4 project (no v3 layer in the build to keep the old name alive) `bg-gradient-to-r` generates no gradient — the element renders flat with no visual break. Use `bg-linear-to-{r,l,t,br,...}`.

**Complex — right**
<code>
// ui/src/features/quotes/components/FinanceTab.tsx:57-61 — the card-brand chips
// use the v4 `bg-linear-*` name so gradients render under Tailwind 4
const cardBrands = {
  visa:      { bg: "bg-linear-to-br from-[#1a1f71] to-[#2566ea]", short: "VISA" },
  mastercard:{ bg: "bg-linear-to-br from-[#eb001b] to-[#f79e1b]", short: "MC" },
  "american express": { bg: "bg-linear-to-br from-[#006fcf] to-[#2aa9e0]", short: "AMEX" },
  discover:  { bg: "bg-linear-to-br from-[#ff6000] to-[#ff8100]", short: "DISC" },
};
</code>
**Complex — wrong**
<code>
// ui/src/features/quotes/components/FinanceTab.tsx:57-61 — still the v3 name.
// This is the ACTUAL current state in the repo (Aug 2026): the UI is on
// tailwindcss@4.2.2 but these keep `bg-gradient-to-br`.
const cardBrands = {
  visa: { bg: "bg-gradient-to-br from-[#1a1f71] to-[#2566ea]", short: "VISA" },
  discover: { bg: "bg-gradient-to-br from-[#ff6000] to-[#ff8100]", short: "DISC" },
};
</code>
Why it fails: These still work today, but only because Tailwind 4 carries forward the legacy `bg-gradient-to-*` names as renames for back-compat — precisely the trap the rule warns about. The gradient is silently pinned to a deprecated alias (evidence: `ui/src/features/quotes/components/FinanceTab.tsx:57-61`, plus `conversation-thread.tsx:229`, `quote-detail.tsx:507`, `performance.tsx:65`). The instant that alias layer is dropped in a future minor, `bg-gradient-to-br` stops generating and payment cards render flat. There is no code-level reason to use the old name — `bg-linear-to-br` is the v4 canonical form and renders identically today; write it now so the aliases are, at most, an escape hatch and not a permanent dependency.

---

### §5 — Re-verify postcss/plugin wiring on upgrade — v4 ships an import that may bypass the old PostCSS plugin path in some build setups.
**Simple — right**
<code>
// Vite 8 + Tailwind 4 — the recommended first-party plugin, not postcss.config
// vite.config.ts
import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
});
</code>
**Simple — wrong** — violates: "Re-verify postcss/plugin wiring on upgrade — v4 ships an import that may bypass the old PostCSS plugin path in some build setups"
<code>
// v3-era postcss.config.js still installed alongside v4
module.exports = {
  plugins: {
    tailwindcss: {},       // @tailwindcss/postcss
    autoprefixer: {},
  },
};
</code>
Why it fails: Tailwind 4's recommended entry is `@import "tailwindcss"` handled by `@tailwindcss/vite` (or `@tailwindcss/postcss`). If your project relies on a leftover `postcss.config.js` that references the wrong plugin package (or a stale `postcss.config` with `require('tailwindcss')`), the import may bypass PostCSS entirely in the new build, so the CSS file ships unprocessed — `@theme`, `@layer`, and every utility resolve to nothing and the UI loses all styling with no error.

**Complex — right**
<code>
// ui/vite.config.ts — Quotery wires Tailwind 4 through the first-party Vite
// plugin (vite.config.ts:4,12). No postcss.config.* file exists in the repo.
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: { outDir: "dist" },
});
</code>
<code>
// ui/src/index.css:1-4 — the v4 import + typography plugin as @plugin
@import "tailwindcss";
@import "tw-animate-css";
@plugin "@tailwindcss/typography";

@theme { /* tokens, index.css:6-66 */ }
</code>
**Complex — wrong**
<code>
// The repo keeps BOTH the @tailwindcss/vite plugin AND a stale postcss.config.js,
// and a component adds extra utilities whose source dir Tailwind never scans.
// postcss.config.js
import tailwindcss from "@tailwindcss/postcss";  // second PostCSS pass
export default { plugins: [tailwindcss()] };

// ui/src/features/foo/extra.css  — file outside any @source scan root
.brand-watermark { background: oklch(0.75 0.2 65); }
</code>
Why it fails: Running the Vite plugin *and* a PostCSS plugin double-pipes the CSS through two Tailwind passes, which can re-order or duplicate `@layer` output and mask which pass owns a rule. Worse, the `extra.css` outside the scanned source tree never gets utilities generated for the classes it uses, so `.brand-watermark` and any `bg-linear-*` inside it silently produce nothing. The rule says re-verify wiring on upgrade: pick ONE integration (here, `@tailwindcss/vite`), confirm there is no leftover `postcss.config.js`, and add any out-of-tree `@source` directives explicitly so v4's auto-source-scanning covers them.
