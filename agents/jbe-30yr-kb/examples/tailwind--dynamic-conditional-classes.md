# jbe-30yr examples — tailwind.md § dynamic-conditional-classes

### §1 — Always write complete class names in source so the build-time scanner can detect them; never interpolate fragments like bg-${color}.

**Simple — right**
```tsx
<div className="bg-blue-500 text-white">Signal</div>
```

**Simple — wrong** — violates: "never interpolate fragments like bg-${color}"
```tsx
const color = "blue-500"
return <div className={`bg-${color} text-white`}>Signal</div>
```
Why it fails: Tailwind reads the source as plain text at build time; it does not execute the template literal. The literal text in your file is `bg-${color}`, not `bg-blue-500`, so no `background-color` utility is emitted and the element silently renders transparent (see §3 — "Tailwind reads your files as plain text").

**Complex — right**
```tsx
// ui/src/shared/ui/button.tsx — the button variant map is a cva() of COMPLETE class strings.
const buttonVariants = cva("inline-flex items-center justify-center rounded-md text-sm font-medium", {
  variants: {
    variant: {
      default: "bg-primary text-primary-foreground hover:bg-primary/90",
      destructive: "bg-destructive text-destructive-foreground",
    },
  },
})
```
**Complex — wrong**
```tsx
const buttonVariants = cva(`inline-flex items-center justify-center rounded-md text-sm font-medium`, {
  variants: {
    variant: {
      // "palette" exists only at runtime — the scanner never sees these yields.
      destructive: `bg-${palette.destructive.bg} text-${palette.destructive.fg}`,
    },
  },
})
```
Why it fails: The `bg-${...}` and `text-${...}` fragments are not literal class names in source, so the build-time scanner emits nothing for them regardless of what `palette` resolves to. The real project never does this — every entry in `buttonVariants` is a literal string (cite `ui/src/shared/ui/button.tsx`).

### §2 — Map runtime values to complete class-name strings (a colorVariants object) and select the whole string conditionally.

**Simple — right**
```tsx
const badgeStyles = { active: "bg-emerald-100 text-emerald-700", idle: "bg-zinc-100 text-zinc-700" }
return <span className={badgeStyles[status]}>{status}</span>
```

**Simple — wrong** — violates: "select the whole string conditionally"
```tsx
return <span className={`bg-zinc-100 text-zinc-700 ${status === "active" ? "bg-emerald-100" : "bg-zinc-100"}`}>
```
Why it fails: It conditionally appends a second background class instead of selecting the whole integer string from a map. Two backgrounds competing (`bg-zinc-100` + `bg-emerald-100`) is both unreadable and fragile — the winner is whichever the generator emitted/cascade favors — and it bypasses the map that keeps the palette in one place.

**Complex — right**
```tsx
// ui/src/shared/components/payment-status-badge.tsx — PAYMENT_STATUS_CLASS maps each status to a full class string.
export const PAYMENT_STATUS_CLASS: Record<PaymentStatus, string> = {
  pending: "bg-zinc-100 text-zinc-700 dark:bg-zinc-800 dark:text-zinc-300",
  paid: "bg-emerald-100 text-emerald-700 dark:bg-emerald-900/40 dark:text-emerald-300",
  failed: "bg-rose-100 text-rose-900 dark:bg-rose-950/40 dark:text-rose-200",
  disputed: "bg-red-100 text-red-700 dark:bg-red-900/40 dark:text-red-300",
}
// caller — the whole string is selected, never reassembled:
className={cn("inline-flex items-center rounded-full", PAYMENT_STATUS_CLASS[status], className)}
```
**Complex — wrong**
```tsx
export function PaymentStatusBadge({ status, size = "sm", className }: Props) {
  return (
    <span className={cn(
      "inline-flex items-center rounded-full",
      size === "sm" && "px-2 py-0.5 text-xs",
      // Rebuilt per status instead of looked up — the map is bypassed.
      status === "paid" ? "bg-emerald-100 text-emerald-700" : status === "failed" ? "bg-rose-100" : "bg-zinc-100",
      className,
    )}>
```
Why it fails: This inlines a ternary chain rather than selecting a complete string from the `PAYMENT_STATUS_CLASS` map, duplicating the palette in the component and guaranteeing drift the moment a dark-mode or new-status entry is added (all ten statuses already live in the map — cite `ui/src/shared/components/payment-status-badge.tsx:21`).

### §3 — Assume Tailwind reads your files as plain text at build time (it does not parse/execute your code).

**Simple — right**
```tsx
const color = "red-500"
return <div className={`bg-red-500`}>OK</div>
```

**Simple — wrong** — violates: "Tailwind reads your files as plain text"
```tsx
const color = "red-500"
return <div className={`bg-${color}`}>Invisible</div>
```
Why it fails: The build-time scanner sees the literal characters `bg-${color}` in the source file and finds no matching utility. It does not run `color = "red-500"` to discover `bg-red-500`; your code is not executed, only read as text.

**Complex — right**
```tsx
// ui/src/shared/ui/button.tsx uses cva defaultVariants — evaluated, but every CLASS is literal.
const button = cva("...", { variants: { size: { sm: "h-9 rounded-md px-3" } } })
return <Button size={isCompact ? "sm" : "default"}>Send</Button>
```
**Complex — wrong**
```tsx
// sizeName exists at runtime but the utility fragment the scanner reads is "w-${sizeName}".
const sizeName = isCompact ? "9" : "11"
return <button className={`rounded-md h-9 w-${sizeName}`}>Send</button>
```
Why it fails: The scanner's plain-text pass sees `w-${sizeName}` and emits no width utility, regardless of the branch. The real project keeps sizes as literal `h-9`/`h-11` entries inside the `cva` map and selects them by object key, never by string interpolation (cite `ui/src/shared/ui/button.tsx`).

### §4 — Register any real class source Tailwind ignores — .gitignore'd files, node_modules, binary/lockfile exclusions — via @source.

**Simple — right**
```css
/* app.css — a template file that's gitignored but must yield classes */
@import "tailwindcss";
@source "../seeds/templates.txt";
```

**Simple — wrong** — violates: "Register any real class source Tailwind ignores via @source"
```css
@import "tailwindcss";
/* templates.txt holds real classes but is never declared — its utilities are silently dropped */
```
Why it fails: Any file under a `.gitignore`d path, or excluded by the binary/lockfile ignore rules, is never scanned. Real classes living there are simply not generated. `@source` is the only way to add them back into the scan set.

**Complex — right**
```css
/* A generated catalog of tenant-branded class names lives in a gitignored dir.
   Tailwind would skip it; @source drags it back into the scan. */
@import "tailwindcss";
@source "../generated/tenant-palette.txt";
```
**Complex — wrong**
```css
@import "tailwindcss";
/* No @source. The classes in generated/tenant-palette.txt are never emitted. */
```
Why it fails: The generated file is under a `.gitignore`d directory that the default source-detection ignores, so every class it defines is absent from the output even though it is a "real class source." Without an explicit `@source`, the build cannot find them (see the section's Detection concern — .gitignore'd and generated class sources are exactly the ones that get lost).

### §5 — Emit exhaustive class lists (e.g. all theme shades) with @source inline("...") or brace/range syntax when classes are data-driven.

**Simple — right**
```css
@source inline("bg-red-200 bg-red-400 bg-red-600");
```

**Simple — wrong** — violates: "Emit exhaustive class lists when classes are data-driven"
```tsx
// data-driven: any of 20 shades can be selected at runtime, but only these two were written out.
return <div className={selected > 3 ? "bg-red-400" : "bg-red-200"}>
```
Why it fails: The generated/utility classes are chosen at runtime from a wide set, but only the two literal strings exist in source. Every other plausible shade is never emitted and shows up blank when selected. The list must be declared exhaustively.

**Complex — right**
```css
/* Theme shades are data-driven (slider picks any red tone). Emit the full range once. */
@import "tailwindcss";
@source inline("bg-red-100 bg-red-200 bg-red-300 bg-red-400 bg-red-500 bg-red-600 bg-red-700 bg-red-800 bg-red-900");
```
**Complex — wrong**
```css
@import "tailwindcss";
/* Only a handful of shades were written by hand; the rest are picked at runtime but never generated. */
@source inline("bg-red-200 bg-red-400");
```
Why it fails: The component receives an arbitrary red shade index at runtime, but the declaration set covers just two values. Any index outside `200`/`400` resolves to a class Tailwind never built, so the swatch renders unstyled. Exhaustive `@source inline("...")` (or brace/range syntax) is required precisely for this data-driven case.

### §6 — Write conditional prefixes by selecting among predefined complete class strings, not by appending a suffix to a base string.

**Simple — right**
```tsx
const ring = { success: "ring-emerald-400", error: "ring-rose-400" }
return <div className={cn("rounded-md ring-2", ring[fieldState])}>
```

**Simple — wrong** — violates: "not by appending a suffix to a base string"
```tsx
return <div className={cn("rounded-md ring-2", `ring-${variant}-400`)}>
```
Why it fails: The scanner only sees `ring-${variant}-400` as text, so no ring color is ever emitted. The prefix (`ring-`) is fine as its own complete utility, but the color suffix must come from a full string selection (`ring-emerald-400`), not by gluing `ring-` onto a runtime value.

**Complex — right**
```tsx
// ui/src/shared/components/payment-status-badge.tsx — prefix (rounded-full) is a literal utility,
// the color signal is selected wholesale from PAYMENT_STATUS_DOT_CLASS.
export const PAYMENT_STATUS_DOT_CLASS: Record<PaymentStatus, string> = {
  paid: "bg-emerald-500",
  failed: "bg-rose-500",
  disputed: "bg-red-500",
}
return <span className={cn("inline-block h-2.5 w-2.5 rounded-full", PAYMENT_STATUS_DOT_CLASS[status])} />
```
**Complex — wrong**
```tsx
// Reconstructed per call instead of selected from the map — the fragment is invisible to the scanner.
const hue = status.startsWith("dis") ? "red" : "emerald"
return <span className={cn("inline-block h-2.5 w-2.5 rounded-full", `bg-${hue}-500`)} />
```
Why it fails: The literal read is `bg-${hue}-500`, so the dot color is never generated and the dot renders with no fill. The prefix (`rounded-full`, `h-2.5`) is emitted fine, but the data-driven color must be a predefined complete string (`bg-emerald-500` / `bg-red-500`) selected from the `PAYMENT_STATUS_DOT_CLASS` map, not a suffix appended at runtime (cite `ui/src/shared/components/payment-status-badge.tsx:36`).
