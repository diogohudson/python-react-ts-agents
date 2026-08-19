# jbe-30yr examples — tailwind.md § component-extraction-reuse

Real-project context for the Complex blocks: `ui/src/` in quotery.io uses the shadcn pattern — copy-pasted source components under `shared/ui/` (`ui/src/shared/ui/button.tsx`), `cn()` from `clsx`+`tailwind-merge` (`ui/src/shared/lib/utils.ts:1-6`), semantic tokens authored in `@theme` with `:root.dark` overrides (`ui/src/index.css`), and plain utilities referenced as `bg-primary text-primary-foreground`. No `@layer components` / `@apply` (rule 7 is followed).

### §1 — Encapsulate repeated markup by extracting a React/Vue/Svelte component or template partial — the documented best strategy for reusing styles across files.
**Simple — right**
```tsx
// Shared component — reuse it from any row variant, no styles duplicated.
export function RowStatusDot({ state }: { state: "paid" | "pending" }) {
  return <span className={state === "paid" ? "bg-emerald-500" : "bg-amber-500"} className={"size-2 rounded-full"} />;
}
```
**Simple — wrong** — violates: "Encapsulate repeated markup by extracting a React component"
```tsx
export function RowPaid() {
  return <span className="size-2 rounded-full bg-emerald-500" />;
}
export function RowPending() {
  return <span className="size-2 rounded-full bg-amber-500" />;
}
```
Why it fails: The wrapper-and-dot markup and the shared `size-2 rounded-full` classes are pasted twice across two near-identical components. Editing the dot size/border-radius forces the change in two files, and any third status would add a third copy. §1 is about extracting the *shared markup+styles* into one component and varying only the part that differs (the color), which the right side does.

**Complex — right**
```tsx
// ui/src/shared/ui/quote-status-chip.tsx — extracted once, reused by tables,
// cards, and the portal timeline. Markup + shared classes live in ONE place.
import { cn } from "@/shared/lib/utils";
import type { QuoteStatus } from "@/shared/api/quote";

const STATUS_GLYPH: Record<QuoteStatus, { dot: string; label: string }> = {
  draft: { dot: "bg-muted-foreground", label: "Draft" },
  sent: { dot: "bg-sky-500", label: "Sent" },
  accepted: { dot: "bg-emerald-500", label: "Accepted" },
  expired: { dot: "bg-amber-500", label: "Expired" },
};

export function QuoteStatusChip({ status }: { status: QuoteStatus }) {
  const { dot, label } = STATUS_GLYPH[status];
  return (
    <span className="inline-flex items-center gap-1.5 text-xs font-medium text-muted-foreground">
      <span className={cn("size-2 rounded-full", dot)} aria-hidden />
      {label}
    </span>
  );
}
```
**Complex — wrong**
```tsx
// Same visual (dot + label) re-built from scratch in three different features.
export function QuotesTableStatus({ status }: { status: QuoteStatus }) {
  return <span className="inline-flex items-center gap-1.5 text-xs font-medium text-muted-foreground">
    <span className="size-2 rounded-full bg-emerald-500" />
    Accepted
  </span>;
}
export function QuotesCardStatus() {
  return <span className="inline-flex items-center gap-1.5 text-xs font-medium text-muted-foreground">
    <span className="size-2 rounded-full bg-amber-500" /> Expired
  </span>;
}
```
Why it fails: The identical `inline-flex items-center gap-1.5 text-xs font-medium text-muted-foreground` wrapper and the `size-2 rounded-full` dot are duplicated across the table and card features. When the status bar styling changes (e.g. the muted-foreground label migrates to a chip background), every call site must be found and edited — the exact reuse bomb §1 exists to prevent. The right side hoists the one shared pattern into `QuoteStatusChip` and maps status→color once.

### §2 — Only don't extract when the duplication is a loop (class list written once in source) or localized enough for multi-cursor editing.
**Simple — right**
```tsx
// A list rendered from one class array — no extraction needed, the classes
// are written ONCE in source and produced per row by the loop.
const ROWS = ["A", "B", "C"];
export function Grid() {
  return (
    <div className="grid grid-cols-3 gap-4">
      {ROWS.map((r) => <div key={r} className="rounded bg-slate-100 p-4">{r}</div>)}
    </div>
  );
}
```
**Simple — wrong** — violates: "Only don't extract when the duplication is a loop or localized enough for multi-cursor editing"
```tsx
// Six literal near-identical forms pasted in the same file, each with its own
// copy of the input + label classes.
export function Filters() {
  return (
    <section className="space-y-4">
      <label className="text-sm">A <input className="mt-1 block w-full rounded border px-3 py-2" /></label>
      <label className="text-sm">B <input className="mt-1 block w-full rounded border px-3 py-2" /></label>
      <label className="text-sm">C <input className="mt-1 block w-full rounded border px-3 py-2" /></label>
    </section>
  );
}
```
Why it fails: This is *not* loop or data-driven repetition — six blocks are hand-pasted with identical classes across separate `<label>`/`<input>` pairs. Editing the input border-radius or padding means six manual edits even with multi-cursor (multi-cursor is tenuous across separate parent lines). §2 reserves "don't extract" only for a single loop source or a small localized block; this is six true copies, so §2 does not let you skip extraction — you should hoist one `Field` component.

**Complex — right**
```tsx
import { useMemo } from "react";
import { computeQuoteTotals } from "./util";

function LineTotalCell({ amount }: { amount: number }) {
  // Loop-driven cell: the class string is authored once, reused per line by Date.parse/map below.
  return <td className="text-right font-mono tabular-nums">{amount.toFixed(2)}</td>;
}

export function QuoteTotals() {
  const rows = useMemo(() => computeQuoteTotals(), []);
  return (
    <tfoot className="border-t border-border">
      {rows.map((r) => (
        <LineTotalCell key={r.key} amount={r.amount} />
      ))}
    </tfoot>
  );
}
```
**Complex — wrong**
```tsx
// Same footer rendered for total / tax / discount by pasting three <tr> cells
// instead of mapping one shape.
export function QuoteTotals() {
  const data = computeQuoteTotals();
  return (
    <tfoot className="border-t border-border">
      <tr>
        <td className="pr-2 font-medium text-muted-foreground">Total</td>
        <td className="text-right font-mono tabular-nums text-muted-foreground">{data.total.toFixed(2)}</td>
      </tr>
      <tr>
        <td className="pr-2 font-medium text-muted-foreground">Tax</td>
        <td className="text-right font-mono tabular-nums text-muted-foreground">{data.tax.toFixed(2)}</td>
      </tr>
      <tr>
        <td className="pr-2 font-medium text-muted-foreground">Net</td>
        <td className="text-right font-mono tabular-nums text-muted-foreground">{data.net.toFixed(2)}</td>
      </tr>
    </tfoot>
  );
}
```
Why it fails: Three isomorphic `<tr>` rows with the same `pr-2 font-medium text-muted-foreground` / `text-right font-mono tabular-nums` pairs are literally duplicated — there is no loop, just three hand-pasted copies. §2's carve-out (a single loop source in the array case) does not apply here because the repetition is source-level duplication across sibling elements. The right side collapses it into one mapped row over the derived rows.

### §3 — Follow the shadcn pattern of installing components as copy-pasted source in your project (via the shadcn CLI), not as a runtime dependency.
**Simple — right**
```tsx
// The button is vendored source copied into your project (shared/ui/button.tsx),
// importable by path — fully editable, no runtime dep in node_modules.
import { Button } from "../shared/ui/button";
```
**Simple — wrong** — violates: "install components as copy-pasted source in your project, not as a runtime dependency"
```bash
npm install ui-components @company/ui-kit
```
```tsx
import { Button } from "@company/ui-kit"; // package-lock pins a version at build
```
Why it fails: Adding `@company/ui-kit` as a runtime dependency makes the button an opaque versioned black box — you cannot tweak its `cva` variants or tokens without a package release/bump, and a `npm update` can silently change your UI. §3 is explicit that shadcn-style primitives are copy-pasted *source* so you own and edit them locally; a runtime dep for these primitives violates the pattern and the §6 alias/import story.

**Complex — right**
```tsx
// quoTery already vendors shadcn primitives as source. Copying a new one into
// shared/ui/ keeps the import stable and editable.
import { Button, type ButtonProps } from "@/shared/ui/button";

export function PortalPrimaryAction(props: ButtonProps) {
  return <Button variant="default" size="lg" {...props} />;
}
```
**Complex — wrong**
```bash
# Pulling a primitive from the registry registry at runtime — NOT the shadcn
# "copy the source" flow; it introduces an external runtime dependency.
npm install @radix-ui-themes/button
```
```tsx
import { Button } from "@radix-ui-themes/button";
```
Why it fails: In Tailwind 4 / shadcn, `Button` should be copied as source into `shared/ui/button.tsx` (as the repo's existing primitives are) and imported via the `@/shared/ui/...` alias. Even when a primitive is ultimately built on a Radix base, shadcn vendors it as local source — the file you import is yours, not a node_modules package. Depending on the registry runtime instead makes the styles and variants uneditable in-place, contradicting §3.

### §4 — Author semantic theme tokens (background/foreground/primary/…) in @theme inline and reference them as utilities like bg-primary text-primary-foreground.
**Simple — right**
```tsx
// Semantic utilities, not raw hex, in markup.
export function Panel() {
  return <div className="bg-primary text-primary-foreground">Panel</div>;
}
```
**Simple — wrong** — violates: "reference them as utilities like bg-primary text-primary-foreground"
```css
/* index.css @theme */
--color-primary: #0f172a;
```
```tsx
export function Panel() {
  return <div className="bg-[#0f172a] text-[#ffffff]">Panel</div>;
}
```
Why it fails: `bg-[#0f172a]` bakes the raw brand navy straight into the component. §4 says author the *semantic* token (`--color-primary`) and reference it through the utility `bg-primary`, so dark mode (rule 5) and per-tenant theming can swap the token without touching markup. The arbitrary-value `bg-[#0f172a]` is precisely what the rules detector (`grep -rE 'bg-\[#[0-9a-fA-F]+\]'…`) hunts.

**Complex — right**
```tsx
// ui/src/shared/ui/card.tsx — semantic tokens only, forever dark-mode safe.
// This mirrors how quotery's real Card/CardTitle are written.
export function Card({ className, ...props }: React.HTMLAttributes<HTMLDivElement>) {
  return (
    <div
      className={cn(
        "rounded-lg border bg-card text-card-foreground shadow-sm",
        className
      )}
      {...props}
    />
  );
}
```
**Complex — wrong**
```tsx
// card.tsx hardsets light/dark hex values in the utility position.
export function Card({ className }: { className?: string }) {
  return (
    <div
      className={cn(
        "rounded-lg border border-slate-200 bg-white text-slate-950",
        className
      )}
    />
  );
}
```
Why it fails: `bg-white text-slate-950 border-slate-200` are literal colors — they do not flip under the `:root.dark` token overrides in `index.css`. In quotery, `:root.dark` redefines `--color-card`/`--color-card-foreground` (dark `#141d31` etc.), but this card never reads those tokens, so it renders white-on-white in dark mode. §4's semantic tokens plus the `bg-card text-card-foreground` utilities are what makes one card source work in both themes.

### §5 — Keep the .dark token overrides and @custom-variant dark in your CSS so dark:* uses your token sets, matching the shadcn theming scaffold.
**Simple — right**
```css
@custom-variant dark (&:is(.dark *));
@theme {
  --color-background: #ffffff;
  --color-primary: #0f172a;
}
@theme inline {
  :root.dark {
    --color-background: #0e1628;
    --color-primary: #f1f5f9;
    --color-primary-foreground: #0e1628;
  }
}
```
```tsx
export function Nav() {
  return <nav className="bg-background text-primary">Nav</nav>;
}
```
**Simple — wrong** — violates: "Keep the .dark token overrides and @custom-variant dark in your CSS"
```tsx
// dark handled ad-hoc in every component instead of via tokens.
export function Nav() {
  return <nav className={`${isDark ? "bg-[#0e1628]" : "bg-white"} text-primary`}>Nav</nav>;
}
```
Why it fails: Dark mode is reimplemented with a runtime `isDark` flag pasted into each component, duplicating the palette and bypassing the single `:root.dark` token set. §5 says keep the `.dark` overrides in the CSS and let `dark:*` (powered by `@custom-variant dark`) derive from your token sets — one place to change color, not N components.

**Complex — right**
```css
/* index.css — matches quotery's scaffold: @theme light tokens, :root.dark override set. */
@custom-variant dark (&:is(.dark *));
@theme {
  --color-primary: #0f172a;
  --color-primary-foreground: #ffffff;
  --color-background: #ffffff;
}
@theme inline {
  :root.dark {
    --color-primary: #f1f5f9;
    --color-primary-foreground: #0e1628;
    --color-background: #0e1628;
  }
}
```
```tsx
// Portal CTA — $the default CTA is solid navy in light, light surface in dark,
// purely from the token flip. No dark: tokens re-stated in markup.
export function PayCta() {
  return <button className="bg-primary text-primary-foreground hover:bg-primary/90">Pay now</button>;
}
```
**Complex — wrong**
```css
/* Tokens for dark NOT hoisted — dark:* variants carry the literal colors. */
@theme { --color-primary: #0f172a; }
```
```tsx
export function PayCta() {
  return (
    <button
      className="bg-primary text-primary-foreground hover:bg-primary/90
        dark:bg-[#f1f5f9] dark:text-[#0e1628]"
    >
      Pay now
    </button>
  );
}
```
Why it fails: The dark values `#f1f5f9` / `#0e1628` are repeated as arbitrary values inside `dark:*` instead of living once in the `:root.dark` token set `--color-primary` / `--color-primary-foreground`. Any other component styling primary in dark needs the same `dark:bg-[#f1f5f9]` paste, so a palette drift edits many files. §5 exists precisely so `dark:bg-primary` / `bg-primary` collapse to the token-flip and every caller inherits it — the right side relies on the token set and never spells the hex twice.

### §6 — Centralize paths in components.json (utils, components, ui, lib, hooks aliases) and use them consistently so the shadcn CLI rewrites imports correctly.
**Simple — right**
```json
{
  "aliases": {
    "utils": "@/shared/lib/utils",
    "components": "@/shared/ui",
    "ui": "@/shared/ui",
    "lib": "@/shared/lib",
    "hooks": "@/shared/hooks"
  }
}
```
**Simple — wrong** — violates: "Centralize paths in components.json and use them consistently"
```json
{
  "aliases": {
    "utils": "@/lib/utils",
    "ui": "@/components/ui",
    "hooks": "@/lib/hooks"
  }
}
```
```tsx
import { cn } from "@/lib/utils";          // stale alias
import { Button } from "../atoms/button";  // hand-written relative path
```
Why it fails: `components.json` declares one alias set but the code imports via a different `@/lib/utils` and a bespoke relative `../atoms/button`. The shadcn CLI rewrites import paths against `components.json`; mismatched aliases mean newly added components get imports pointing at locations that don't exist, and the import hygiene breaks. §6: one canonical alias map, used everywhere.

**Complex — right**
```tsx
// Every import in quotery uses the @/shared/* aliases consistently,
// so the shadcn CLI's rewrite keeps them valid after `shadcn add`.
import { Button } from "@/shared/ui/button";
import { cn } from "@/shared/lib/utils";
import { useDebouncedCallback } from "@/shared/hooks/use-debounced-callback";
```
**Complex — wrong**
```tsx
// Three different ways to reference the same library path across one feature.
import { Button } from "@/shared/ui/button";
import { cn } from "../../../shared/lib/utils";  // hand-rolled relative depth
import { useDebouncedCallback } from "../hooks/use-debounced-callback";
```
Why it fails: `../../../shared/lib/utils` and `../hooks/...` bypass the `@/shared/...` aliases, so the path depth is fragile (collapse when the feature dir moves) and `cn`/hooks are reachable via two aliases. When `shadcn add` or `shadcn` scaffolding rewrites components whose `components.json` canonical path is `@/shared/lib/utils`, the non-aliased relatives never get rewritten and can drift. §6 wants the imports to be uniformly resolvable through the aliases so the CLI's rewrite is safe.

### §7 — Build reusable component classes in @layer components only when utilities must still override them; otherwise use plain Tailwind utilities inline.
**Simple — right**
```tsx
// Plain utilities inline — no @layer components, easy to override.
export function Tag() {
  return <span className="rounded bg-accent px-2 py-1 text-xs text-accent-foreground">Tag</span>;
}
```
**Simple — wrong** — violates: "only when utilities must still override them; otherwise use plain Tailwind utilities"
```css
@layer components {
  .tag {
    @apply rounded bg-accent px-2 py-1 text-xs text-accent-foreground;
  }
}
```
```tsx
export function Tag() {
  return <span className="tag">Tag</span>; // can't tweak w/ utilities
}
```
Why it fails: A one-off `.tag` registerred in `@layer components` bakes the slot into a named class that utilities cannot cleanly override in Tailwind 4 (components layer has a lower cascade priority than utilities). §7 says reach for `@layer components` only when you need the override relationship; for a simple reused snippet, plain utilities inline are the documented default and stay fully overridable/composable with `cn`.

**Complex — right**
```tsx
// quotery builds variants via cva (see shared/ui/button.tsx), NOT @layer
// components classes — utilities stay overridable because cva returns
// inline utility strings merged by cn/twMerge.
import { cva, type VariantProps } from "class-variance-authority";
import { cn } from "@/shared/lib/utils";

const badgeVariants = cva("inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-xs font-medium", {
  variants: {
    variant: {
      default: "bg-accent text-accent-foreground",
      success: "bg-success text-success-foreground",
      destructive: "bg-destructive text-destructive-foreground",
    },
  },
});

export function Badge({ variant, className }: VariantProps<typeof badgeVariants> & { className?: string }) {
  return <span className={cn(badgeVariants({ variant }), className)} />;
}
```
**Complex — wrong**
```css
@layer components {
  .quote-badge,
  .quote-badge--success,
  .quote-badge--destructive {
    @apply inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-xs font-medium;
  }
  .quote-badge--success { @apply bg-success text-success-foreground; }
  .quote-badge--destructive { @apply bg-destructive text-destructive-foreground; }
}
```
```tsx
export function Badge({ variant }: { variant: string }) {
  return <span className={`quote-badge${variant ? ` quote-badge--${variant}` : ""}`} />;
}
```
Why it fails: Rebuilding variant behavior as semantic `@layer components` classes (`.quote-badge--*`) recreates what `cva` already does, but as opaque classes that utilities cannot override and that `cn`/`twMerge` cannot dededupe — a `className="bg-success"` passed by a caller would still lose to the earlier layer class. quotery's actual pattern (`shared/ui/button.tsx`) uses `cva` over `@layer` specifically so utilities remain the override layer. §7: don't add `@layer components` classes when plain utilities (via cva) already cover the reuse.
