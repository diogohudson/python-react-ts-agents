# jbe-30yr examples — tailwind.md § cn-twmerge-cva-variants

Real-stack anchor: Quotery UI (`/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui`) runs React 19.2, Vite 8, TS 6.0, Tailwind 4, TanStack Query 5.99, zod 4.3, react-hook-form 7, i18next 23, Radix UI, tailwind-merge 3.5, clsx 2.1, class-variance-authority 0.7.1.

### §1 — Export a cn() helper in lib/utils that wraps twMerge(clsx(...)) and use it for every conditional className, including forwarded props.
**Simple — right**
```ts
// lib/utils.ts
import { clsx, type ClassValue } from "clsx";
import { twMerge } from "tailwind-merge";

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs));
}
```
**Simple — wrong** — violates: "Export a cn() helper in lib/utils that wraps twMerge(clsx(...)) and use it for every conditional className, including forwarded props"
```ts
// Card.tsx
export function Card({ active, className }: { active: boolean; className?: string }) {
  // No cn() — string concat with a trailing space. twMerge never runs.
  return <div className={"rounded-lg border p-4 " + (active ? "border-accent" : "") + " " + className}>{/* ... */}</div>;
}
```
Why it fails: The raw string-concat line has no `twMerge` pass, so a caller passing `"p-0 border-transparent"` produces `border-accent ... border-transparent` — conflicting utilities both present, and whichever cascades last wins unpredictably. The section's rule exists precisely to funnel every conditional `className` (including the `className` forwarded from the caller) through `cn(...)`, so `twMerge` resolves the conflict deterministically (later wins).
**Complex — right**
```tsx
// ui/src/shared/ui/button.tsx (real Quotery code, forwardRef + forwarded className)
import * as React from "react"
import { Slot } from "@radix-ui/react-slot"
import { cva, type VariantProps } from "class-variance-authority"
import { cn } from "@/shared/lib/utils"

const buttonVariants = cva("inline-flex items-center gap-2 rounded-md text-sm font-medium", {
  variants: { /* variant + size recipes */ },
  defaultVariants: { variant: "default", size: "default" },
})

export interface ButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement>,
  VariantProps<typeof buttonVariants> {
  asChild?: boolean
}

const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(
  ({ className, variant, size, asChild = false, ...props }, ref) => {
    const Comp = asChild ? Slot : "button"
    return (
      <Comp
        className={cn(buttonVariants({ variant, size }), className)}  // §1: caller className merged via cn()
        ref={ref}
        {...props}
      />
    )
  }
)
Button.displayName = "Button"
export { Button, buttonVariants }
```
**Complex — wrong**
```tsx
// ui/src/shared/ui/button.tsx
const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(
  ({ className, variant, size, asChild = false, ...props }, ref) => {
    const Comp = asChild ? Slot : "button"
    return <Comp className={`${buttonVariants({ variant, size })} ${className ?? ""}`} {...props} ref={ref} />
  }
)
```
Why it fails: `buttonVariants({ variant, size })` already returns a joined class string, and the forwarded `className` is appended with a literal template literal — there is no `twMerge` layer. A consumer rendering `<Button size="sm" className="h-12 px-8">` gets both `h-9 px-3` (from size sm) and `h-12 px-8`, both emitted, with no deterministic winner (`ui/src/shared/ui/button.tsx` real code instead threads both through `cn(...)` at `button.tsx:78-81`).

### §2 — Let later classes win in conflicts when merging — twMerge keeps the last conflicting utility and drops the earlier one.
**Simple — right**
```ts
import { cn } from "@/lib/utils";

// bg-primary appears earlier, bg-amber-500 later → amber wins, primary dropped.
cn("bg-primary p-3", "bg-amber-500");
// → "p-3 bg-amber-500"
```
**Simple — wrong** — violates: "twMerge keeps the last conflicting utility and drops the earlier one"
```ts
import { clsx } from "clsx"; // no twMerge

// Both strings kept verbatim — no conflict resolution at all.
const cls = clsx("flex bg-primary", "flex-col bg-amber-500");
// → "flex bg-primary flex-col bg-amber-500"
```
Why it fails: `clsx` keeps every truthy input unchanged; it concatenates but never resolves Tailwind conflicts. The two `bg-*` utilities and two `flex*` utilities all survive in the emitted class attribute, so the actual style depends on CSS source order in the compiled stylesheet — not on intent. twMerge is the layer that inspects groups (`bg-*`, `flex/direction`) and drops every earlier member of a group once a later one appears.
**Complex — right**
```tsx
// A status table row that must let a feature file override a tone's background.
import { cn } from "@/shared/lib/utils";

interface RowProps {
  status: "success" | "danger";
  className?: string;
}

const ROW_STATUS = { success: "bg-success/10", danger: "bg-destructive/10" } as const;

function StatusRow({ status, className }: RowProps) {
  // Later className wins: a caller passing className="bg-background hover:bg-muted/40"
  // fully replaces the tone background (group bg-*) via twMerge.
  return <tr className={cn(ROW_STATUS[status], "text-sm", className)}>{/* ... */}</tr>;
}
```
**Complex — wrong**
```tsx
function StatusRow({ status, className }: RowProps) {
  // Template concat — both bg-* classes present; CSS order, not caller intent, decides the tone.
  return <tr className={`${ROW_STATUS[status]} text-sm ${className ?? ""}`}>{/* ... */}</tr>;
}
```
Why it fails: `ROW_STATUS[status]` and `className` both land in the attribute with no `twMerge`, so `bg-success/10` and a caller's `bg-background` coexist. `twMerge` orders by group membership and keeps the last of each group — the §2 contract that makes the caller's override authoritative is silently forfeited.

### §3 — Use clsx for conditional class construction (truthy-object keys, arrays, strings) and let twMerge resolve Tailwind conflicts via cn().
**Simple — right**
```ts
import { cn } from "@/lib/utils";

cn(
  "base-class",
  variant && "bg-primary",        // falsy → dropped
  { "text-foreground": isActive }, // truthy-object key
  [condA && "p-2", "rounded-md"],  // array with fusion of falsy
  className,                        // forwarded string
);
```
**Simple — wrong** — violates: "Use clsx for conditional class construction ... and let twMerge resolve Tailwind conflicts via cn()"
```ts
// Manual truthiness plumbing instead of clsx's truthy-object/array semantics.
const cls = [
  "base-class",
  variant ? "bg-primary" : "",
  isActive ? "text-foreground" : "",
  condA ? "p-2" : "",
  "rounded-md",
].filter(Boolean).join(" ");
```
Why it fails: The hand-rolled `filter(Boolean).join(" ")` re-implements clsx's core job (dropping falsy values, flattening conditionals) without the readability or the `{ key: boolean }` object form — and it still never runs `twMerge`, so the §1/§2 conflict resolution is missing too. clsx handles the conditional construction (truthy keys, arrays, strings) in one call; `cn()` then hands the result to twMerge.
**Complex — right**
```tsx
// Form card that composes a conditional error state + forwarded layout class.
import { cn } from "@/shared/lib/utils";

interface FieldCardProps {
  invalid?: boolean;
  className?: string;
}

function FieldCard({ invalid = false, className }: FieldCardProps) {
  return (
    <div
      className={cn(
        "rounded-lg border p-4",
        { "border-destructive bg-destructive/5": invalid }, // truthy-object key
        className, // forwarded layout override resolved by twMerge
      )}
    >
      {/* ... */}
    </div>
  );
}
```
**Complex — wrong**
```tsx
function FieldCard({ invalid = false, className }: FieldCardProps) {
  return (
    <div
      className={
        "rounded-lg border p-4" +
        (invalid ? " border-destructive bg-destructive/5" : "") +
        (className ? ` ${className}` : "")
      }
    >
      {/* ... */}
    </div>
  );
}
```
Why it fails: The string-concat chain hard-codes the conditional with ternary `"...": ""` fragments, which is exactly the pattern clsx exists to replace — and it still never reaches twMerge, so `className` conflicting with the border utilities is unresolved. The §3 separation (clsx builds, twMerge resolves, cn fuses both) is the maintainable shape.

### §4 — Model variants in CVA via cva(base, { variants, compoundVariants, defaultVariants }) so UI state maps to predetermined class sets.
**Simple — right**
```ts
import { cva } from "class-variance-authority";

const badgeVariants = cva("inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-medium", {
  variants: {
    variant: {
      default: "bg-primary text-primary-foreground",
      outline: "border border-input text-foreground",
      success: "bg-success text-success-foreground",
    },
  },
  defaultVariants: { variant: "default" },
});
```
**Simple — wrong** — violates: "Model variants in CVA via cva(...)"
```ts
function badgeClass(variant: "default" | "outline" | "success") {
  const map: Record<string, string> = {
    default: "bg-primary text-primary-foreground",
    outline: "border border-input text-foreground",
    success: "bg-success text-success-foreground",
  };
  return `inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-medium ${map[variant]}`;
}
```
Why it fails: A hand-rolled `map[variant]` string function is CVA without the structure — there is no typed `VariantProps`, no `defaultVariants` fallback, no `compoundVariants`, and no way for the component to expose `variant: VariantProps<typeof ...>` for TS inference. CVA centralizes state→class-set mapping in a reusable, intellisense-backed recipe; ad-hoc maps drift and can't be shared.
**Complex — right**
```tsx
// Real Quotery button: variant state → predetermined class sets (ui/src/shared/ui/button.tsx:7-60).
import { cva, type VariantProps } from "class-variance-authority";
import { cn } from "@/shared/lib/utils";

const buttonVariants = cva("inline-flex items-center justify-center gap-2 rounded-md text-sm font-medium", {
  variants: {
    variant: {
      default: "bg-primary text-primary-foreground hover:bg-primary/90",
      destructive: "bg-destructive text-destructive-foreground hover:bg-destructive/90",
      outline: "border border-input bg-background hover:bg-accent hover:text-accent-foreground",
    },
    size: { default: "h-10 px-4 py-2", sm: "h-9 px-3", lg: "h-11 px-8" },
  },
  defaultVariants: { variant: "default", size: "default" },
});

export function Button({ variant, size, className, children }: ButtonProps) {
  return <button className={cn(buttonVariants({ variant, size }), className)}>{children}</button>;
}
```
**Complex — wrong**
```tsx
function Button({ tone, size, className, children }: {
  tone: string; size?: string; className?: string; children: React.ReactNode;
}) {
  // Raw branching inside JSX; no CVA recipe, untyped tone/size, no defaults.
  let cls = "inline-flex items-center rounded-md text-sm font-medium"
  if (tone === "destructive") cls += " bg-destructive text-destructive-foreground"
  if (tone === "outline") cls += " border border-input"
  if (size === "sm") cls += " h-9 px-3"
  return <button className={cls + " " + className}>{children}</button>
}
```
Why it fails: This `let`-accumulated string is CVA-free and permissive (`tone: string` accepts any typo silently, no `defaultVariants`). It matches no `predetermined class set` — every combination is hand-assembled at render time, and `tone` typos compile fine because it's not `VariantProps`-typed. The Quotery `button.tsx` instead enumerates every tone/size once in the CVA recipe and exposes typed `ButtonProps` via `VariantProps<typeof buttonVariants>` (`button.tsx:62-69`).

### §5 — Apply compoundVariants to add classes only when every listed variant condition matches; list multiple accepted values as arrays inside one entry.
**Simple — right**
```ts
import { cva } from "class-variance-authority";

const buttonVariants = cva("inline-flex items-center gap-2 rounded-md text-sm", {
  variants: {
    variant: { outline: "border border-input", ghost: "" },
    size: { sm: "h-9 px-3", lg: "h-11 px-8" },
  },
  compoundVariants: [
    // Full-width for outline+lg only; both variants must match.
    { variant: "outline", size: "lg", className: "w-full justify-between" },
    // Multiple accepted values in ONE entry (edge highlights).
    { variant: ["outline", "ghost"], size: "lg", className: "border-border" },
  ],
});
```
**Simple — wrong** — violates: "add classes only when every listed variant condition matches; list multiple accepted values as arrays inside one entry"
```ts
const buttonVariants = cva("inline-flex items-center gap-2 rounded-md text-sm", {
  variants: { variant: { outline: "border border-input", ghost: "" }, size: { sm: "", lg: "" } },
  compoundVariants: [
    // Wrong: { variant, size: "lg" } matches ONLY variant-specific size combos
    // you'd have to duplicate per variant — and listing values as separate
    // entries (not arrays) multiplies the noise.
    { variant: "outline", size: "lg", className: "w-full justify-between" },
    { variant: "outline", size: "sm", className: "w-full justify-between" },
    { variant: "ghost", size: "lg", className: "w-full justify-between" },
    { variant: "ghost", size: "sm", className: "w-full justify-between" },
  ],
});
```
Why it fails: The wrong version either misuses compoundVariants (listing each (variant, size) pair as a separate entry instead of one entry with `size: ["lg", "sm"]` or a broader condition) or wrongly merges two unrelated conditions when it wants an OR. compoundVariants are an AND: every key must match the component's actual variant values. When multiple conforming values should trigger the same extra classes, put them in an array inside the single entry (`{ variant: ["outline", "ghost"], ... }`) rather than duplicating entries.
**Complex — right**
```tsx
// Destructive-large action button gets extra full-width + uppercase styling ONLY for that combo.
import { cva, type VariantProps } from "class-variance-authority";
import { cn } from "@/shared/lib/utils";

const actionButton = cva("inline-flex items-center rounded-md font-medium", {
  variants: {
    tone: { primary: "bg-primary text-primary-foreground", danger: "bg-destructive text-destructive-foreground" },
    block: { true: "w-full", false: "" },
    size: { sm: "h-9 px-3 text-sm", lg: "h-12 px-6 text-base" },
  },
  compoundVariants: [
    // AND condition: danger + block + lg → three extra classes at once.
    { tone: "danger", block: true, size: "lg", className: "uppercase tracking-wide shadow-lg" },
    // OR via arrays within one entry: any highlight tone with block → justify-between.
    { tone: ["primary", "danger"], block: true, className: "justify-between" },
  ],
});

export function ActionButton({ tone, block, size, className, children }: ActionButtonProps) {
  return <button className={cn(actionButton({ tone, block, size }), className)}>{children}</button>;
}
```
**Complex — wrong**
```tsx
const actionButton = cva("inline-flex items-center rounded-md font-medium", {
  variants: {
    tone: { primary: "bg-primary text-primary-foreground", danger: "bg-destructive text-destructive-foreground" },
    block: { true: "w-full", false: "" },
    size: { sm: "", lg: "h-12 px-6" },
  },
  compoundVariants: [
    // Wrong: block value here is the string "true", not the boolean key, and
    // the "uppercase" is gated on tone alone — it fires even when not block/lg.
    { tone: ["primary", "danger"], className: "uppercase" },
    { tone: "danger", block: true, className: "shadow-lg" },
  ],
});
```
Why it fails: This spreads the uppercase rule onto every primary/danger button, not just the full-width large one — the OR-fanout (`["primary","danger"]`) plus the missing `block`/`size` keys means the AND contract is broken. compoundVariants apply only when *every* listed key equals the resolved combination; dropping the `size`/`block` keys widens the match far beyond intent, which is the exact §5 failure mode.

### §6 — Set sane defaultVariants and allow null to make a variant output no classes when the default must be removed.
**Simple — right**
```ts
import { cva } from "class-variance-authority";

const badgeVariants = cva("inline-flex items-center rounded-full px-2.5 py-0.5", {
  variants: {
    variant: {
      default: "bg-primary text-primary-foreground",
      outline: "border border-input text-foreground",
      // Passing variant={undefined} or relying on the default yields "default".
    },
  },
  defaultVariants: { variant: "default" },
});

// To strip the default entirely, a caller explicitly opts out by passing a null-yielding variant:
const noStyle = badgeVariants({ variant: null as unknown as any }); // → "inline-flex items-center rounded-full px-2.5 py-0.5"
```
**Simple — wrong** — violates: "Set sane defaultVariants and allow null to make a variant output no classes when the default must be removed"
```ts
const badgeVariants = cva("inline-flex items-center rounded-full px-2.5 py-0.5", {
  variants: { variant: { a: "bg-primary text-primary-foreground", b: "border border-input text-foreground" } },
  // NO defaultVariants — the variant is effectively required.
});
```
Why it fails: Without `defaultVariants`, every call must pass a `variant` or the recipe throws/behaves erratically; there is no "sane default" the way cva intends. And nothing "allows null to output no classes" — the fix is to define a real default AND give the caller a `null`-yielding path so the default can be explicitly removed rather than hand-crafted by string surgery.
**Complex — right**
```tsx
// Ghost button with default "default" tone; callers who need a pure-icon link
// pass variant="ghost" (which maps to "" in the recipe) to emit zero tone classes.
import { cva } from "class-variance-authority";
import { cn } from "@/shared/lib/utils";

const iconButton = cva("inline-flex items-center justify-center rounded-md hover:text-foreground", {
  variants: {
    variant: {
      default: "bg-primary text-primary-foreground",
      ghost: "", // ≈ null: no background, no text color → inert look on hover only.
    },
  },
  defaultVariants: { variant: "default" },
});

export function IconButton({ variant = "default", className, ...props }: IconButtonProps) {
  // variant="ghost" strips the tone entirely; caller className resolves against an empty string.
  return <button className={cn(iconButton({ variant }), className)} {...props} />;
}
```
**Complex — wrong**
```tsx
function IconButton({ ghost = false, className, ...props }: IconButtonProps) {
  // Boolean flag instead of a variant-shaped null: tone classes glued to the string,
  // so there is no typed way to "remove the default"; the helper must be surgically called.
  const tone = ghost ? "" : "bg-primary text-primary-foreground";
  return <button className={`inline-flex items-center rounded-md ${tone} ${className ?? ""}`} {...props} />;
}
```
Why it fails: A `ghost` boolean freezes the "remove default" behavior into one bespoke branch; it's not the cva `variant={null}` contract, so other v4 consumers can't say "give me the base with no variant applied." The §6 pattern is a first-class cva variant whose recipe value is `""` (or `null`), backed by a `defaultVariants` so omission is safe and explicit null-removal is type-checked.

### §7 — For multi-part components (card header/body/footer), split styling across named slots (defineVariant / slot recipes) so each sub-element stays composable.
**Simple — right**
```tsx
// Named slots via recipe.slot so header/body/footer each own their classes.
import { defineRecipe } from "@chakra-ui/react"; // or cva's slot API

const card = defineRecipe({
  base: { container: "rounded-lg border bg-card p-4", header: "mb-2 font-semibold", body: "", footer: "mt-4 pt-2 border-t" },
});
// Each sub-element composes independently and stays overridable per slot.
```
**Simple — wrong** — violates: "split styling across named slots ... so each sub-element stays composable"
```tsx
function Card({ header, body, footer, className }) {
  // One flat className for the whole card; sub-elements are forced inline.
  return (
    <div className={className}>
      <h3 className="mb-2 font-semibold">{header}</h3>
      <div>{body}</div>
      <div className="mt-4 pt-2 border-t">{footer}</div>
    </div>
  );
}
```
Why it fails: Flat inline strings for every sub-element mean layout/typography decisions are scattered across `Card`'s callers and can't be overridden per-slot. A named-slot recipe (header/body/footer) keeps each sub-element's classes centralized in the component yet independently mutable — the §7 composability contract.
**Complex — right**
```tsx
// Slot-style composed info row: container + icon + text each carry their own recipe.
import { cva } from "class-variance-authority";
import { cn } from "@/shared/lib/utils";

const infoCard = {
  container: cva("flex items-start gap-3 rounded-lg border p-4 text-sm"),
  icon: cva("mt-0.5 h-5 w-5 shrink-0", { variants: { tone: { info: "text-sky-600", danger: "text-red-600" } }, defaultVariants: { tone: "info" } }),
  body: cva("space-y-1"),
};

export function InfoCard({ tone, title, children, className }: InfoCardProps) {
  return (
    <div className={cn(infoCard.container(), className)}>  {/* layout-only override */}
      <InfoIcon className={infoCard.icon({ tone })} />        {/* slot owns tone */}
      <div className={infoCard.body()}>
        <div className="font-semibold">{title}</div>
        <div>{children}</div>
      </div>
    </div>
  );
}
```
**Complex — wrong**
```tsx
function InfoCard({ tone, title, children, className }) {
  // One string for everything; slot-level overrides impossible.
  const toneCls = tone === "danger" ? "text-red-600" : "text-sky-600";
  return (
    <div className={`flex items-start gap-3 rounded-lg border p-4 text-sm ${className ?? ""}`}>
      <svg className={`mt-0.5 h-5 w-5 shrink-0 ${toneCls}`} />
      <div className="space-y-1">
        <div className="font-semibold">{title}</div>
        <div>{children}</div>
      </div>
    </div>
  );
}
```
Why it fails: The tone color is baked into the icon via string template, and the outer `className` is fused with layout classes — a caller cannot restyle just the icon slot or just the body. Slot recipes give each named part its own `cva(...)`/recipe key, so tone lives on the icon slot and layout overrides land only on the container, exactly the §7 split.

### §8 — Prefer the newer cva package and config API (defineConfig with hooks.onComplete for twMerge) for new projects over the legacy class-variance-authority compose flow.
**Simple — right**
```ts
// Newer "cva" package: config API wires twMerge once, onComplete.
import { defineConfig } from "cva";
import { twMerge } from "tailwind-merge";

export const { cva, cx, compose } = defineConfig({
  hooks: { onComplete: (className) => twMerge(className) },
});

// Result: cva() and cx() auto-tailwind-merge every output.
```
**Simple — wrong** — violates: "Prefer the newer cva package and config API ... over the legacy class-variance-authority compose flow"
```ts
// Legacy class-variance-authority@0.7.1: every caller must hand-wrap cn().
import { cva } from "class-variance-authority";
import { twMerge } from "tailwind-merge";

const btn = cva("px-3", {
  variants: { size: { lg: "h-11 px-8" } },
});
// Callers must remember twMerge themselves or pass unresolved conflicts.
function Button({ className }) {
  return <button className={twMerge(btn(), className)} />;
}
```
Why it fails: On legacy cva the merge responsibility is pushed onto every call site (`twMerge(btn(), className)`), a repetitive, error-prone compose flow. The newer `cva` package centralizes it once via `defineConfig({ hooks: { onComplete: twMerge } })`, so every recipe output is pre-merged — new projects avoid the legacy boilerplate entirely.
**Complex — right**
```tsx
// New-project setup: defineConfig wires twMerge onComplete so cx() and cva() never leak conflicts.
import { defineConfig } from "cva";
import { twMerge } from "tailwind-merge";
import type { ReactNode } from "react";

export const { cva, cx } = defineConfig({ hooks: { onComplete: twMerge } });

const chip = cva("inline-flex items-center rounded-full px-2.5 py-0.5 text-xs", {
  variants: {
    status: { active: "bg-success text-success-foreground", inactive: "bg-muted text-muted-foreground" },
  },
  defaultVariants: { status: "active" },
});

export function StatusChip({ status, className, children }: { status?: "active" | "inactive"; className?: string; children: ReactNode }) {
  // onComplete already merged → no manual twMerge needed here.
  return <span className={cx(chip({ status }), className)}>{children}</span>;
}
```
**Complex — wrong**
```tsx
// Legacy class-variance-authority compose flow in a brand-new project.
import { cva } from "class-variance-authority";
import { twMerge } from "tailwind-merge";

const chip = cva("inline-flex items-center rounded-full px-2.5 py-0.5 text-xs", {
  variants: { status: { active: "bg-success text-success-foreground", inactive: "bg-muted text-muted-foreground" } },
  defaultVariants: { status: "active" },
});

export function StatusChip({ status, className, children }) {
  // Legacy API: caller must remember to merge; skip it and conflicts leak.
  return <span className={twMerge(chip({ status }), className)}>{children}</span>;
}
```
Why it fails: On the legacy `class-variance-authority@0.7.1` API (the version still in Quotery's `ui/package.json`), there is no `onComplete` hook, so each caller re-runs `twMerge` manually — a leaky, repetitive compose flow. A *new* project should standardize on the `cva` package's `defineConfig` so merging is a config concern rather than a per-call chore, which is the §8 verdict for greenfield work.
