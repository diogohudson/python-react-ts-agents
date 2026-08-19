# jbe-30yr examples — design-system.md § token-governance

Every block below pairs a Simple and a Complex variant. The Simple variant is distilled to the rule; the Complex variant is grounded in the real Quotery app (React 19 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5). The canonical in-repo illustration of compliant token layering lives in `ui/src/index.css`.

### §1 — Lay tokens in three layers (primitives, semantic, component) so a rebrand or theme change touches one definition, not every component.
**Simple — right**
```css
/* primitives — raw values, only here */
--navy-900: #0f172a;
--amber-500: #f59e0b;

/* semantic — intent referencing primitives */
--color-primary: var(--navy-900);
--color-accent: var(--amber-500);

/* component — UI slots referencing semantic */
.btn-primary { background: var(--color-primary); }
```
**Simple — wrong** — violates: "a rebrand or theme change touches one definition, not every component"
```css
.btn-primary { background: #0f172a; }
.btn-cta    { background: #0f172a; }
.sidebar-ink { background: #0f172a; }
```
Why it fails: the same raw hex `#0f172a` is pasted into three components. A rebrand to a different navy means editing N call sites; grep-and-replace risks missing one and silently producing an off-brand UI. Because there is no named token, intent ("this is the primary") is not captured anywhere.

**Complex — right**
The three layers are explicit in the theme block — primitives are raw values, semantic names reference them, and components consume only the semantic name (Quotery keeps them in one `@theme` so the mapping lives in one place; see `ui/src/index.css:6-66`).
```css
@theme {
  /* primitives (raw palette values) */
  --color-ink-900: #0f172a;

  /* semantic (intent, no raw values here) */
  --color-primary: #0f172a;        /* navy ink — the brand CTA ink */
  --color-primary-foreground: #ffffff;
  --color-accent: #f59e0b;         /* amber — as --color-primary-foreground */
  --color-accent-rgb: 245 158 11;  /* rgb triple for alpha mixes, e.g. rgb(var(--color-accent-rgb) / 0.18) */

  /* component surface pairs consume semantic only */
  --color-card: #ffffff;
  --color-card-foreground: #0f172a;
}
```
```tsx
// components consume semantic tokens only — never raw hex
<Button className="bg-primary text-primary-foreground hover:bg-primary/90">
  Pay now
</Button>
```
**Complex — wrong**
```tsx
// A feature page re-pins the brand navy by pasting the raw hex.
<button className="bg-[#0f172a] text-[#ffffff] hover:bg-[#1e293b]">
  Pay now
</button>
```
Why it fails: this bypasses semantic and component layers entirely. The dark mode override flips `--color-primary` to `#f1f5f9` (a light surface — see `ui/src/index.css:127`), but this button still holds the navy, so in dark mode the primary CTA would be dark-on-navy instead of the intended light-on-navy. The detection grep `grep -rnE 'blue-[0-9]{2,3}|gray-[0-9]{2,3}|#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})' src` is precisely hunting this.

### §2 — Name semantic tokens by role to communicate intent, not by renaming a primitive.
**Simple — right**
```css
--color-action-primary: #0f172a;   /* role: this is THE primary action */
--color-action-success: #059669;   /* role: success state */
```
**Simple — wrong** — violates: "communicate intent, not by renaming a primitive"
```css
--color-navy-900: #0f172a;   /* a primitive, not a role */
--color-emerald-600: #059669;
```
Why it fails: `--color-navy-900` tells you the hue/weight but nothing about *what it is for*. When a design decision changes (e.g. success shifts from emerald to teal), a role-based `--color-action-success` keeps every consumer correct while the primitive name `--color-navy-900` now lies about hue; role names survive the palette shift, primitive renames do not.

**Complex — right**
Quotery's semantic set is named by role (`primary`, `muted`, `destructive`, `success`, `ai`, `link`) and each role carries a `-foreground` for legibility — `ui/src/index.css:23-53`.
```css
@theme {
  --color-primary: #0f172a;
  --color-primary-foreground: #ffffff;
  --color-destructive: #dc2626;
  --color-destructive-foreground: #ffffff;
  --color-success: #059669;
  --color-success-foreground: #ffffff;
  --color-ai: #7c3aed;          /* role: AI-generated content surface */
  --color-ai-foreground: #ffffff;
  --color-menu: #6d28d9;        /* role: command-menu accent across dialogs */
}
```
**Complex — wrong**
```css
@theme {
  /* Semantic block polluted with primitive renames — no role meaning. */
  --color-black: #0f172a;        /* not black, and "black" is a primitive */
  --color-navy: #0f172a;         /* same value as --color-black; which is primary? */
  --color-red: #dc2626;          /* destructive? error? danger? */
  --color-emerald: #059669;      /* success? paid? valid? */
}
```
Why it fails: a consumer reads `text-emerald` and still must ask "is this success or just green?" Two names (`--color-black` and `--color-navy`) hold the same value, so the reader cannot tell which is canonical, and neither encodes the role. The moment the palette changes to a desaturated tonal approach (which dark mode does — `ui/src/index.css:85-146` uses "desaturated tonal variants, never invert"), the names paint a false picture of the design intent.

### §3 — Have component tokens reference semantic tokens, not primitives, as the final indirection that makes layered theming possible.
**Simple — right**
```css
--color-ink-900: #0f172a;           /* primitive */
--color-primary: var(--color-ink-900);   /* semantic → primitive */
--color-sidebar: var(--color-primary);   /* component → semantic */
```
**Simple — wrong** — violates: "component tokens reference semantic tokens, not primitives"
```css
--color-ink-900: #0f172a;           /* primitive */
--color-primary: var(--color-ink-900);
--color-sidebar: var(--color-ink-900);  /* component → primitive, skipped the semantic hop */
```
Why it fails: if a theme change re-defines `--color-primary` (a semantic decision, say "sidebar should be muted navy, not the strong ink"), `--color-sidebar` still references the old primitive and ignores it. The component token only inherits theming if it points at the semantic layer; pointing at the primitive freezes it out of the rebrand.

**Complex — right**
Every Quotery surface slots reference semantic tokens (`--color-primary`, `--color-muted`, `--color-border`), never raw palette entries — the sidebar uses `-sidebar` component tokens layered on semantics (`ui/src/index.css:50-54`).
```css
@theme {
  --color-primary: #0f172a;
  --color-primary-foreground: #ffffff;

  --color-sidebar: #0f172a;                 /* component → semantic primary */
  --color-sidebar-foreground: #f1f5f9;
  --color-sidebar-border: #1e293b;
  --color-sidebar-accent: #f59e0b;
}
```
```tsx
// Sidebar chrome reads component tokens only.
<div className="bg-sidebar text-sidebar-foreground border-sidebar-border">
  <nav>{/* ... */}</nav>
</div>
```
**Complex — wrong**
```tsx
// A widget couples to the raw navy manually instead of via the semantic/accent hop.
<div style={{ background: "var(--color-ink-900)" }}>
```
Why it fails: `--color-ink-900` is not a defined token in the `@theme` at all, so the widget silently renders as the root background in some themes and a hard-coded wrong navy in others. It also bypasses `--color-accent`/`--color-primary`, the indirection that lets the tenant `BrandProvider` re-theme brand surfaces (`ui/src/index.css:68-82` shows exactly such a re-pin). A component token is the contract that indirection relies on.

### §4 — Expose tokens through CSS custom properties in a @theme inline block so component utilities resolve against var() and update automatically on theme flip.
**Simple — right**
```css
@theme {
  --color-primary: #0f172a;
}
```
```tsx
<button className="bg-primary text-primary-foreground">…</button>
```
**Simple — wrong** — violates: "resolve against var() and update automatically on theme flip"
```tsx
<button style={{ backgroundColor: "#0f172a" }}>…</button>
```
Why it fails: a literal inline style never reads the CSS variable, so flipping the theme (even within the same page, e.g. the `BrandProvider` re-pinning `--color-primary` in `ui/src/index.css:73-82`) leaves the button frozen at the light-theme navy while everything around it switches to dark.

**Complex — right**
Tokens are declared in `@theme` (`ui/src/index.css:6`) so Tailwind emits them as `var(--color-*)` and `native-color`/`bg-primary` utilities resolve live against the custom property — flipping `.dark` re-resolves every utility with no new CSS.
```css
@theme {
  --color-background: #ffffff;
  --color-foreground: #0f172a;
  --color-primary: #0f172a;
  --color-primary-foreground: #ffffff;
  --color-accent: #f59e0b;
}
```
```tsx
<Card className="bg-card text-card-foreground">
  <Button className="bg-primary text-primary-foreground">Confirm</Button>
  <Badge className="bg-accent text-accent-foreground">Pending</Badge>
</Card>
```
**Complex — wrong**
```tsx
// Hard-coded surface instead of a theme token — escapes both the var() indirection and dark mode.
<div
  className="p-4 rounded-lg"
  style={{ backgroundColor: "#f1f5f9", color: "#0f172a" }}
>
  Summary
</div>
```
Why it fails: the inline `#f1f5f9` background and `#0f172a` text are light-theme values baked into markup. On the `:root.dark` override these constants sit on a `#0e1628` page (`ui/src/index.css:97`) — the surface no longer lifts off the page and the token budget documented there (contrast ratios for foreground/muted-foreground/border) is bypassed. Because no utility resolved against a `var(--color-*)`, the theme flip leaves this box stale.

### §5 — Model surfaces as background/foreground token pairs so text and icon colors always contrast their surface.
**Simple — right**
```css
--color-card: #ffffff;
--color-card-foreground: #0f172a;
--color-popover: #ffffff;
--color-popover-foreground: #0f172a;
```
**Simple — wrong** — violates: "so text and icon colors always contrast their surface"
```css
--color-card: #ffffff;         /* surface has no pair */
--color-popover: #ffffff;      /* surface has no pair */
```
Why it fails: with `--color-card` unpaired, a developer unknowingly writes `text-neutral-500` muted text on the white card and produces a 4.3:1 body that fails the app's own AA contrast budget; there is no canonical "text on this surface" token to reach for, so every consumer invents one and contrast drifts per page.

**Complex — right**
Quotery pairs every surface with a foreground: `card/card-foreground`, `popover/popover-foreground`, `primary/primary-foreground`, `muted/muted-foreground`, `sidebar/sidebar-foreground` — all in `ui/src/index.css:23-54`.
```css
@theme {
  --color-card: #ffffff;
  --color-card-foreground: #0f172a;
  --color-popover: #ffffff;
  --color-popover-foreground: #0f172a;
  --color-muted: #f8fafc;
  --color-muted-foreground: #64748b;
}
```
```tsx
// Same surface pair, reused consistently: muted sheet + muted-foreground label.
<div className="bg-muted text-muted-foreground">
  <span className="text-xs">{t("quote.status")}</span>
</div>
```
**Complex — wrong**
```tsx
// A summary card invents its own low-contrast text instead of a foreground token.
<div className="bg-card">
  {/* "muted slate" guessed by hand, not from --color-muted-foreground */}
  <p className="text-slate-400">Paid — #INV-1042</p>
</div>
```
Why it fails: `text-slate-400` is guessed per-consumer rather than derived from the card's paired foreground. The detection rule (`grep -viE 'foreground'` over surface tokens) catches the *missing* pairs; here the pair exists but is ignored, so the invoice line renders at ~2.4:1 on `--color-card: #ffffff` — below the AA floor the dark-mode comment explicitly budgeted for (`ui/src/index.css:88-95`). Icon/text on a surface must resolve from that surface's foreground token.

### §6 — Keep the semantic token count small — roughly 20 semantic tokens covering ~90% of the UI beats hundreds nobody uses consistently.
**Simple — right**
```css
--color-background / foreground / muted / muted-foreground /
--color-primary / primary-foreground / accent / secondary /
--color-border / input / ring / destructive / success / card* / popover*
```
**Simple — wrong** — violates: "beats hundreds nobody uses consistently"
```css
--color-navy-25: …;  --color-navy-50: …;  --color-navy-100: …;  /* 11 navy steps */
--color-amber-25: …; --color-amber-100: …; --color-amber-200: …; /* 11 amber steps */
--color-slate-25: …; --color-slate-100: …; --color-slate-200: …; /* 10 slate steps */
```
Why it fails: exposing 50+ palette steps as first-class theme tokens invites "I'll just use `text-navy-100` for this hint" — every step gets used once, inconsistently, and semantic intent (primary/error/muted) is lost in a sea of near-identical values. The detection `grep -oE '\-\-[a-z][a-z0-9-]*\s*:' src/theme.css | sort -u | wc -l` flags the runaway count, but the real cost is behavioral: teams reach for whichever step "looks close" instead of the one role token.

**Complex — right**
Quotery keeps a focused semantic set (~20 role tokens) — background/foreground, muted, border, input, ring, primary, accent, secondary, destructive, success, ai, card, popover, sidebar + their foregrounds — and crucially does **not** expose the raw palette (only the few rgb triples that alpha-blends need, e.g. `--color-accent-rgb`) in `ui/src/index.css:6-66`.
```css
@theme {
  /* Approved semantic surface (~20 tokens) — NOT the raw palette. */
  --color-background, --color-foreground, --color-muted, --color-muted-foreground,
  --color-border, --color-input, --color-ring,
  --color-primary, --color-primary-foreground,
  --color-accent, --color-accent-foreground,
  --color-secondary, --color-secondary-foreground,
  --color-destructive, --color-destructive-foreground,
  --color-success, --color-success-foreground,
  --color-card / -foreground, --color-popover / -foreground;
  --color-accent-rgb: 245 158 11;  /* sole raw triple, needed for alpha mixes */
}
```
**Complex — wrong**
```bash
# A feature ships a one-off token plus a hand-rolled alpha blueprint, doubling the surface.
```
```css
@theme {
  --color-primary: #0f172a;
  --color-primary-hover: #1e293b;      /* one-off approximation of primary/90 */
  --color-primary-pressed: #16233a;    /* vendored per-consumer */
}
```
```tsx
// Uses the vendored step instead of the token's /1x alpha utilities.
<Button className="bg-primary-pressed text-primary-on-pressed">…</Button>
```
Why it fails: `primary-hover`/`primary-pressed` are semantically derivable from `--color-primary` via alpha utilities (`bg-primary/90`), so they duplicate intent that already has one canonical expression. Every such one-off swells the semantic surface past the ~20-token budget, and consumers diverge — one page uses `-hover`, the next uses `bg-primary/90`. The count check (`grep … | wc -l`) is the tripwire, but readability is the true loss: nobody can keep "which 40 tokens do we actually trust."

### §7 — Implement dark mode by overriding the same tokens inside a .dark selector so no new utilities or per-component dark: variants are needed.
**Simple — right**
```css
.dark {
  --color-background: #0e1628;
  --color-foreground: #f8fafc;
  --color-primary: #f1f5f9;          /* same token, dark-flipped value */
}
body { background: var(--color-background); color: var(--color-foreground); }
```
**Simple — wrong** — violates: "no new utilities or per-component dark: variants are needed"
```tsx
<button className="bg-primary dark:bg-white dark:text-navy-900">
  Continue
</button>
```
Why it fails: `dark:` variants paste a theme decision into every markup site. Any component that forgets its `dark:` pair renders the light navy on a dark page, so dark mode is only as correct as the newest edit; the token in `:root.dark` would have corrected it centrally. The detection `grep -rE 'dark:[a-z]|dark:hover|dark:bg'` is the tripwire for exactly this.

**Complex — right**
Dark mode is one block that re-assigns the same semantic tokens — `ui/src/index.css:84-146` does this under `:root.dark`, with explicit contrast budgeting (foreground 16.5:1, muted-foreground 5.7:1, primary 15.3:1). No component ever needs a `dark:` utility.
```css
@layer base {
  :root.dark {
    --color-background: #0e1628;
    --color-foreground: #f8fafc;
    --color-muted: #172036;
    --color-muted-foreground: #94a3b8;
    --color-border: #334155;
    --color-ring: #f59e0b;
    --color-card: #141d31;
    --color-card-foreground: #f8fafc;
    --color-primary: #f1f5f9;              /* light surface on dark page — never invert */
    --color-primary-foreground: #0e1628;
    --color-secondary: #334155;
    --color-secondary-foreground: #f8fafc;
    --color-link: #38bdf8;                 /* sky-400, AA on #0E1628 */
  }
}
```
```tsx
// Same component body; the .dark override does all the work.
<Button className="bg-primary text-primary-foreground">Confirm payment</Button>
```
**Complex — wrong**
```tsx
// Per-component dark overrides leak theme logic into markup.
<button
  className={cn(
    "bg-primary text-primary-foreground",
    "dark:bg-primary dark:text-primary-foreground",   // pointless — same token already flips
  )}
>
  Confirm
</button>
```
```css
/* …and a vendored per-page override nudges one screen's dark look. */
.dark .billing-hero { background: #16233a; }   /* invented value, off the token budget */
```
Why it fails: the `dark:` pair is redundant — `--color-primary` already flips inside `:root.dark`, so the variant is dead code that still runs. The `.dark .billing-hero` override invents `#16233a`, a value no token owns, so the page drifts from the `--color-primary`/`--color-card` the rest of the app uses and breaks the documented contrast budget (`ui/src/index.css:88-95`). Central token override (rule §7) exists precisely so this drift cannot happen.
