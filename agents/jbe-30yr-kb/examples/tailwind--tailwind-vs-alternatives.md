# jbe-30yr examples — tailwind.md § tailwind-vs-alternatives

Covers `tailwind.md` → *Tailwind 4 vs. alternatives & positioning* (§1–§7).
Stack: React 19, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI.
Real project anchor: `quotery.io/ui` — Tailwind 4 is wired via `@tailwindcss/vite` (ui/vite.config.ts), tokens live in `@theme` (ui/src/index.css), and `cn()` = `twMerge(clsx(...))` is exported from ui/src/shared/lib/utils.ts:4.

---

### §1 — Prefer Tailwind 4 over hand-written CSS for teams needing fast iteration, a single source of truth for tokens, and consistent design-system scaling.
**Simple — right**
```tsx
<button className="rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground">
  Add line item
</button>
```
**Simple — wrong** — violates: "Prefer Tailwind 4 over hand-written CSS"
```tsx
<div className="btn-add">
  Add line item
</div>
```
```css
/* app.css — hand-written class */
.btn-add {
  background: #0f172a;
  color: #fff;
  border-radius: 6px;
  padding: 8px 16px;
  font-size: 14px;
}
```
Why it fails: The hand-written `.btn-add` hard-codes `#0f172a`, a value that already exists as the `--color-primary` token in `@theme` (ui/src/index.css:31). Now there are two places that "know" the brand navy — the token and a raw hex — and every call site re-declares its own spacing/font. On the next theme change (e.g. the dark `:root.dark` override at ui/src/index.css:97-144) the `.btn-add` class stays light forever while `bg-primary` follows the token automatically. That is the exact scaling failure Tailwind 4 removes: a single `@theme` source of truth feeding every `bg-*/text-*/p-*` utility.

**Complex — right**
```tsx
// ui/src/features/suppliers/SupplierCard.tsx (mobile-first, theme-driven)
import { useQuery } from "@tanstack/react-query";
import { cn } from "@/shared/lib/utils";

export function SupplierRow({ supplier, selected }: {
  supplier: { id: string; name: string; rating: number };
  selected: boolean;
}) {
  const { data, isLoading } = useQuery({
    queryKey: ["supplier", "stats", supplier.id],
    // …TanStack Query 5 fetch
  });

  return (
    <button
      type="button"
      onClick={() => onSelect(supplier)}
      className={cn(
        "flex w-full items-center justify-between gap-4 rounded-lg border px-4 py-3",
        "bg-card text-card-foreground",
        "hover:bg-muted focus-visible:outline-2 focus-visible:outline-ring",
        selected && "border-accent bg-muted",
      )}
    >
      <span className="truncate text-sm font-medium">{supplier.name}</span>
      <span className="font-mono text-xs text-muted-foreground">
        {isLoading ? "…" : data?.rating ?? "—"}
      </span>
    </button>
  );
}
```
**Complex — wrong**
```tsx
import "./supplier-row.css";
export function SupplierRow({ supplier, selected }) {
  return (
    <button onClick={onSelect}
      className={selected ? "sup-row sup-row--selected" : "sup-row"}>
      {/* … */}
    </button>
  );
}
```
```css
/* supplier-row.css */
.sup-row { display:flex; width:100%; align-items:center; justify-content:space-between;
  gap:16px; border-radius:8px; border:1px solid #e2e8f0; padding:12px 16px;
  background:#fff; }
.sup-row--selected { border-color:#f59e0b; background:#f8fafc; }
.sup-row:hover { background:#f8fafc; }
```
Why it fails: the hand-rolled `supplier-row.css` fragments the design system. `border-radius:8px` duplicates `--radius` (0.625rem), the borders duplicate `--color-border` (`#e2e8f0`), hover re-invents `--color-muted`. "Selected" restyles via a separate modifier class scattered across two files, so it cannot compose with mobile-first `sm:` prefixes or `cn()` merging. Every card comes out of sync the moment `@theme` tokens change; Tailwind 4 leaves one token source (`@theme`) and one conditional `cn(...base, selected && accent)`.

---

### §2 — Treat Tailwind's styling-with-utility-classes page as the canonical rationale for utility-first over semantic component CSS.
**Simple — right**
```tsx
<span className="inline-flex items-center gap-1 rounded-full bg-success/10 px-2.5 py-0.5 text-xs font-medium text-success">
  Paid
</span>
```
**Simple — wrong** — violates: utility-first over semantic component CSS
```tsx
<span className="status-badge status-badge--paid">Paid</span>
```
```css
.status-badge { display:inline-flex; align-items:center; gap:4px; border-radius:9999px;
  padding:2px 10px; font-size:12px; }
.status-badge--paid { background:#ecfdf5; color:#065f46; }
```
Why it fails: this semantic-CSS approach invents two layers — a `.status-badge` base plus a `--paid` state — that deliver no reuse beyond what three utilities already give. The badge is a one-off layout ("inline-flex, gap, rounded-full, px-2.5") nailed down verbatim by the utility stack, and every status variant become its own bespoke class pair. Tailwind's canonical rationale (tailwindcss/docs/styling-with-utility-classes) is that the utility set *is* the design system: `gap-1`, `rounded-full`, `px-2.5` are already the conventional badge vocabulary, so a semantic name buys maintainability only when the composition repeats and drifts from the theme — which it does not here, since `text-success`/`bg-success` name tokens, not pixels.

**Complex — right**
```tsx
// ui/src/features/delivery/DeliveryStatusBadge.tsx — state maps to token utilities, no semantic class layer
const STATUS: Record<DeliveryStatus, { dot: string; text: string; labelKey: string }> = {
  planned:   { dot: "bg-muted-foreground",        text: "text-muted-foreground", labelKey: "status.planned" },
  in_transit:{ dot: "bg-accent",                 text: "text-accent",           labelKey: "status.in_transit" },
  delivered: { dot: "bg-success",                text: "text-success",          labelKey: "status.delivered" },
};

export function DeliveryStatusBadge({ status, t }: {
  status: DeliveryStatus;
  t: TFunction; // i18next
}) {
  return (
    <span className="inline-flex items-center gap-1.5 rounded-full bg-muted px-2.5 py-0.5 text-xs font-medium">
      <span aria-hidden className={cn("size-1.5 rounded-full", STATUS[status].dot)} />
      <span className={STATUS[status].text}>{t(STATUS[status].labelKey)}</span>
    </span>
  );
}
```
**Complex — wrong**
```tsx
<div className="delivery-status">
  <span className="delivery-status__dot" data-status={status} />
  <span className="delivery-status__label">{statusLabel[status]}</span>
</div>
```
```css
.delivery-status { display:inline-flex; align-items:center; gap:6px; border-radius:9999px;
  background:#f1f5f9; padding:2px 10px; font-size:12px; font-weight:500; }
.delivery-status__dot { width:6px; height:6px; border-radius:9999px; }
.delivery-status__dot[data-status="delivered"] { background:#059669; }
.delivery-status__dot[data-status="in_transit"] { background:#f59e0b; }
.delivery-status__label[data-status="delivered"] { color:#059669; }
```
Why it fails: the semantic `.delivery-status` layer re-encodes the theme a second time — `#059669` and `#f59e0b` are literally `--color-success` and `--color-accent` from `@theme` (ui/src/index.css:45,34) — and routes state through attribute selectors (`[data-status="delivered"]`) instead of the map-of-complete-classes approach. The badge now has two sources of truth for "what delivered looks like," and dark mode breaks: `:root.dark` re-fills `--color-success: #34d399` (ui/src/index.css:114) but the hand-written `#059669` dot stays light-mode green. Utility-first names the token, not the pixel, so the dark theme re-themes the badge for free.

---

### §3 — Use theme value utilities (bg-blue-500, text-xl, shadow-md) for everything that maps to a theme variable, reserving arbitrary values for true one-offs.
**Simple — right**
```tsx
<div className="rounded-md bg-card p-4 shadow-sm">
  <p className="text-sm text-muted-foreground">Total payable</p>
  <p className="text-xl font-semibold text-foreground">R$ 1.240,50</p>
</div>
```
**Simple — wrong** — violates: "use theme value utilities … reserving arbitrary values for true one-offs"
```tsx
<div className="rounded-[6px] bg-[#ffffff] p-[16px] shadow-[0_1px_2px_rgba(0,0,0,0.05)]">
  <p className="text-[14px] text-[#64748b]">Total payable</p>
  <p className="text-[20px] font-semibold text-[#0f172a]">R$ 1.240,50</p>
</div>
```
Why it fails: every one of these arbitrary values *is a theme value*. `#ffffff` = `--color-background`, `#0f172a` = `--color-primary`, `#64748b` = `--color-muted-foreground`, `6px` ≈ `rounded-md`, `16px` ≈ `p-4`. Writing them as `bg-[#ffffff]`/`text-[#0f172a]` substitutes a literal for a token, so a theme refresh (`:root.dark`, ui/src/index.css:97) cannot touch these elements — they stay pinned to the light palette by hand. The rule says arbitrary syntax is only for values genuinely off the scale (a brand hue not in the theme), not for re-typing what `--color-*` already names.

**Complex — right**
```tsx
// Money cell in a quote items table — lives on the theme scale, only tables/alerts use font-mono
<td className="px-3 py-2 text-right font-mono text-sm tabular-nums text-foreground">
  {fmtCurrency(line.net)}
</td>
```
```css
/* index.css — only TRUE one-offs escape into arbitrary/var() values */
.col-resize th::before { background: var(--color-border); }   /* 1px pseudo separator: no utility exists */
.portal-payment-primary { --color-primary:#0f172a; }          /* re-pin a token, not a hand color */
```
**Complex — wrong**
```tsx
<td
  className="px-[12px] py-[8px] text-right font-mono text-[14px] tabular-nums text-[#0f172a]"
>
  {fmtCurrency(line.net)}
</td>
```
```css
.quote-mone</x>
```
Why it fails: the cell mixes theme-adjacent literals (`#0f172a`, `14px`, `12px`) into the class string where they shadow `px-3/py-2/text-sm/text-foreground` and resist `cn()`/twMerge conflict resolution. Real Quotery code keeps numerals on tokens — `tabular-nums` plus `text-foreground` (ui/src/index.css:8-11 marks numbers for the mono face) — and only reaches for non-utility constructs (a 1px pseudo-element border, a narrowed `--color-primary` region) where no utility exists. Re-typing theme hexes means the dark theme's `text-foreground → #f8fafc` mute passes the cell by unseen.

---

### §4 — Combine Tailwind 4 with class-variance-authority (CVA) and tailwind-merge, which Tailwind-adjacent tooling is built to interoperate with.
**Simple — right**
```tsx
import { cva } from "class-variance-authority";
const badge = cva("inline-flex items-center gap-1 rounded-full text-xs font-medium", {
  variants: { tone: { success: "bg-success/10 text-success", neutral: "bg-muted text-muted-foreground" } },
});
<span className={badge({ tone })}>…</span>
```
**Simple — wrong** — violates: "Combine Tailwind 4 with CVA and tailwind-merge"
```tsx
const toneClass = { success: "bg-success/10 text-success", neutral: "bg-muted text-muted-foreground" };
<span className={`inline-flex items-center gap-1 rounded-full text-xs font-medium ${toneClass[tone]}`}>
```
Why it fails: a hand-spread template string duplicates the base classes at each call site instead of pinning them in one `cva` base, and nothing resolves conflicts — callers who append `text-sm` (`${base} ${base} text-sm` …) get two competing `text-*` classes and CSS source-order wins instead of the caller-wins convention. CVA owns the variant→class map, and `twMerge` (wrapped in `cn`, ui/src/shared/lib/utils.ts:4) drops the earlier `text-xs` so the later `text-sm` wins. Without them, variant and override state is scattered and unpredictable.

**Complex — right**
```tsx
// ui/src/features/quotes/components/QuoteStatusBadge.tsx — CVA variants + cn() for overrides
import { cva, type VariantProps } from "class-variance-authority";
import { cn } from "@/shared/lib/utils";

const badgeVariants = cva(
  "inline-flex items-center gap-1.5 rounded-full px-2.5 py-0.5 text-xs font-medium",
  {
    variants: {
      status: {
        draft:     "bg-muted text-muted-foreground",
        sent:      "bg-accent/10 text-accent",
        paid:      "bg-success/10 text-success",
        overdue:   "bg-destructive/10 text-destructive",
      },
    },
    defaultVariants: { status: "draft" },
  },
);

export function QuoteStatusBadge({ status, className, ...props }:
  VariantProps<typeof badgeVariants> & { className?: string }) {
  return <span className={cn(badgeVariants({ status }), className)} {...props} />;
}
```
**Complex — wrong**
```tsx
const STATUS_CLS = {
  draft:   "bg-muted text-muted-foreground",
  sent:    "bg-accent/10 text-accent",
  paid:    "bg-success/10 text-success",
  overdue: "bg-destructive/10 text-destructive",
};
function QuoteStatusBadge({ status, className }) {
  return (
    <span
      className={`inline-flex items-center gap-1.5 rounded-full px-2.5 py-0.5 text-xs font-medium ${STATUS_CLS[status]} ${className ?? ""}`}
    >
      {label}
    </span>
  );
}
```
Why it fails: the string-concat version cannot resolve the caller's intent. If a screen passes `className="text-sm"` to shrink nothing or `rounded-lg` to reshape the chip, both `text-xs` and `text-sm` (or `rounded-full` and `rounded-lg`) ship in the DOM; whichever Tailwind emits last wins — the caller may or may not actually win, non-deterministically across files. `cva` centralises the base+variant contract, and `cn() = twMerge(clsx())` (ui/src/shared/lib/utils.ts:4) deterministically keeps the last utility so overrides are predictable — the exact interoperability §4 mandates rather than string soup.

---

### §5 — Prefer Tailwind's @utility API over raw custom CSS classes when you need a genuinely new, variant-composable utility.
**Simple — right**
```css
/* index.css — a real new utility, variant-composable */
@utility scrollbar-thin {
  scrollbar-width: thin;
  scrollbar-color: oklch(0.55 0 0 / 0.4) transparent;
}
```
```tsx
<div className="h-64 overflow-y-auto scrollbar-thin">…items…</div>
```
**Simple — wrong** — violates: "Prefer Tailwind's @utility API over raw custom CSS classes"
```css
.scrollbar-thin { scrollbar-width: thin; scrollbar-color: oklch(0.55 0 0 / 0.4) transparent; }
```
```tsx
<div className="h-64 overflow-y-auto scrollbar-thin">…items…</div>
```
Why it fails: as a raw class, `.scrollbar-thin` cannot participate in variants (`hover:scrollbar-thin`, `dark:scrollbar-thin`) and TwMerge does not know it, so it cannot be de-duplicated against later utilities. `@utility` registers it as a first-class Tailwind utility: it returns variant composability, ordering inside the utilities layer, and scanner awareness. The rule's line is un-@utility'd classes leak outside the system — they work at `use` but refuse to compose.

**Complex — right**
```css
/* index.css — @utility is scanner-visible and hover/dark-composable */
@utility line-clamp-3 { display:-webkit-box; -webkit-line-clamp:3; -webkit-box-orient:vertical; overflow:hidden; }
@utility tab-nums { font-variant-numeric: tabular-nums; }
```
```tsx
// ui/src/features/delivery/DeliveryCard.tsx
<p className="line-clamp-3 text-sm text-muted-foreground">{address}</p>
<span className="font-mono tab-nums text-xs text-muted-foreground">{eta}</span>
```
**Complex — wrong**
```css
.line-clamp-3 { display:-webkit-box; -webkit-line-clamp:3; -webkit-box-orient:vertical; overflow:hidden; }
.tab-nums { font-variant-numeric: tabular-nums; }
```
```tsx
<span className="hidden sm:block sm:line-clamp-3">…</span>   {/* undefined at build time */}
```
Why it fails: the raw `.line-clamp-3` is invisible to Tailwind's scanner, so a variant form like `sm:line-clamp-3` never generates — the element silently renders un-clamped on wide screens with no error. `@utility` makes `sm:line-clamp-3` a valid, generated, variant-composable utility exactly like `sm:hidden`. Raw classes reserve nothing; `@utility` grants the full variant grammar the moment the stack needs it. (The real Quotery codebase does exactly this for tabular numerals and thin scrollbars via `@utility`/registered behaviour in ui/src/index.css:207-210.)

---

### §6 — Choose Tailwind and CSS Modules / scoped styles only when you explicitly want encapsulation that v4's @reference pattern supports.
**Simple — right**
```css
/* AnyScope.css — opt-in encapsulation via @reference re-exposing tokens */
@reference "../../styles/index.css";
.scope-title { color: var(--color-foreground); font-size: var(--text-xl--font-size); }
```
**Simple — wrong** — violates: "encapsulation that v4's @reference pattern supports"
```css
@import "../../styles/index.css";   /* pulls the WHOLE stylesheet into the scoped file */
.scope-title { color: var(--color-foreground); }
```
Why it fails: `@import` in a CSS Modules file drags every framework reset, keyframe and theme rule into the generated bundle a second time — duplicated CSS under a new cascade layer. `@reference` (v4) instead imports the tokens and utilities without emitting any CSS, so your scoped file can use `var(--color-foreground)` and `@theme` values while keeping the output free of re-print. The rule only sanctions scoped styles when you explicitly own that encapsulation; else plain markup utilities are leaner.

**Complex — right**
```tsx
// RichText area — genuine isolation, so it reaches for @reference not the global bundle
import styles from "./RichTextEditor.module.css";
<div className={styles.editor} data-placeholder={placeholder} />
```
```css
/* RichTextEditor.module.css */
@reference "../styles/index.css";
.editor { min-height: 8rem; border: 1px solid var(--color-border);
  border-radius: var(--radius); }
.editor:focus-within { outline: 2px solid var(--color-ring); }
```
**Complex — wrong**
```tsx
import "./RichTextEditor.soupy.css";   /* global import, not a module */
```
```css
/* RichTextEditor.soupy.css */
@import "../styles/index.css";         /* re-imports the whole Tailwind output */
.editor { min-height: 8rem; border:1px solid #e2e8f0; border-radius:6px; }
.editor:focus-within { outline:2px solid #0f172a; }
```
Why it fails: it does two forbidden things — `@import` the global stylesheet (duplicating the entire framework CSS) and hard-code `#e2e8f0`/`#0f172a`/`6px` that are exactly `--color-border`, `--color-ring`, and `--radius` tokens. `@reference` solves the first (tokens without the CSS), and referencing `var(--color-*)`/`var(--radius)` solves the second, so the component inherits theme and dark-mode changes instead of being welded to light-mode hexes. Encapsulation is worth it here because an editor owns a focused component surface; it is not a reason to re-fork the theme.

---

### §7 — Run npx @tailwindcss/upgrade (Node 20+) in a dedicated branch when migrating v3→v4 rather than hand-editing config.
**Simple — right**
```bash
# in a dedicated migration branch, not on dev, and not by hand
npx @tailwindcss/upgrade --force
git checkout -- postcss.config.js && tailwind.config.ts   # discard leftovers the tool flags
```
**Simple — wrong** — violates: "Run npx @tailwindcss/upgrade … rather than hand-editing config"
```diff
- /* tailwind.config.js */ theme.extend.colors.primary = "#0f172a";
+ /* hand-edit "primary" into the v4 @theme block, guessing syntax */
```
Why it fails: v4 removed the JS config file in favor of `@theme` in CSS, renamed core utilities (shadow→shadow-sm), folded `@tailwind base/components/utilities` into `@import "tailwindcss"`, and moved `!` to the end. Hand-editing the config guesses at each of those changes and misses rename cascades (`rounded-sm` → `rounded-xs`, etc.). `@tailwindcss/upgrade` (Node 20+) rewrites the whole surface — config → `@theme`, directive → `@import`, renames, variants — deterministically, so a dedicated branch isolates one mechanical, verifiable diff.

**Complex — right**
```bash
git checkout -b chore/tailwind-v4-migration
npx @tailwindcss/upgrade          # migrates tailwind.config → @theme, rewrites directives
git diff --stat                   # review: config deleted, @theme tokens, renames
# inspect results, run test-ui + build, push only when green
```
```css
/* post-migration index.css — the shape the tool produces */
@import "tailwindcss";
@theme { --color-primary:#0f172a; --color-accent:#f59e0b; /* … */ }
```
**Complex — wrong**
```ts
// tailwind.config.ts — still present after a "manual" v3→v4 attempt
export default {
  content: ["./src/**/*.{ts,tsx}"],
  theme: { extend: { colors: { primary:"#0f172a", accent:"#f59e0b" } } },
  plugins: [plugin(({ addUtilities }) => { /* hand-written v3-style utilities */ })],
};
```
```css
@tailwind base; @tailwind components; @tailwind utilities;   /* v3 directives left in */
```
Why it fails: this is a half-migrated tree — the JS config is dead weight in v4 (which reads `@theme` in CSS, not `tailwind.config.ts`), and `@tailwind base/components/utilities` was removed so the stylesheet fails to load. Hand-editing cannot keep config, directives, renames and plugin API shifts in sync; the quotery project's real v4 setup has no `tailwind.config` at all — just `@tailwindcss/vite` (ui/vite.config.ts) and a single `@theme` block (ui/src/index.css). The upgrade tool performs that whole transition in one branch; an ad-hoc edit leaves a split-brain config that builds nothing.

---

## Coverage note
All 7 rules of `tailwind.md` → *Tailwind 4 vs. alternatives & positioning* are covered above (one Simple-right/wrong + Complex-right/wrong + Why-it-fails block per §N). Complex examples are anchored to the quotery.io/ui stack (React 19, Vite 8 via `@tailwindcss/vite`, Tailwind 4 `@theme`, TanStack Query 5, `cn()` from shared/lib/utils.ts, i18next) and cite real `index.css` tokens/lines where the rule maps to actual code.
