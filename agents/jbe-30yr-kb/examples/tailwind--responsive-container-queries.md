# jbe-30yr examples — tailwind.md § responsive-container-queries

Section: **Responsive & container queries** (7 rules). Stack used in the Complex examples: React 19, Vite 8, TS 6, Tailwind 4 (CSS-first, `@import "tailwindcss"`), TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI — matching `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui`.

---

### §1 — Write unprefixed utilities for mobile and add sm:/md:/lg:/xl:/2xl: prefixes for larger viewports (mobile-first).
**Simple — right**
```tsx
<div className="grid grid-cols-1 gap-3 sm:grid-cols-2 md:grid-cols-3">
</div>
```
**Simple — wrong** — violates: "Write unprefixed utilities for mobile and add sm:/md:/lg:/xl:/2xl: prefixes for larger viewports (mobile-first)."
```tsx
{/* Desktop-first: every number is overridden. On phones grid-cols-4 still applies. */}
<div className="grid grid-cols-4 md:grid-cols-3 sm:grid-cols-2">
</div>
```
Why it fails: The base (unprefixed) value is the largest (4 columns), so a mobile viewport with no `sm:`/`md:` match renders 4 cramped columns. Rule §1 is explicitly mobile-first: the unprefixed class is the phone default and prefixes only widen the layout as the viewport grows. Writing the wide value unprefixed forces the default to the desktop state and leaks degraded mobile layout.

**Complex — right**
```tsx
// ui/src/shared/components/entity-card.tsx:78 uses the same mobile-first discipline:
//   <dl className="mt-3 grid grid-cols-1 min-[420px]:grid-cols-2 gap-x-3 gap-y-2">
export function QuoteFieldGrid({ fields }: { fields: QuoteField[] }) {
  const { t } = useTranslation("quote")
  return (
    <dl className="mt-3 grid grid-cols-1 gap-x-3 gap-y-2 sm:grid-cols-2 lg:grid-cols-3">
      {fields.map((f) => (
        <div key={f.labelKey} className="min-w-0">
          <dt className="text-[11px] font-medium uppercase tracking-wide text-muted-foreground">
            {t(f.labelKey)}
          </dt>
          <dd className="mt-0.5 min-w-0 break-words text-sm text-foreground">{f.value}</dd>
        </div>
      ))}
    </dl>
  )
}
```
**Complex — wrong**
```tsx
export function QuoteFieldGrid({ fields }: { fields: QuoteField[] }) {
  const { t } = useTranslation("quote")
  return (
    /* Desktop-first: 3 columns on every phone because the unprefixed base is lg, and
       sm:/lg: are overridden by the base on larger screens. Phone renders 3 cramped columns. */
    <dl className="grid grid-cols-3 sm:grid-cols-2 lg:grid-cols-3 gap-3">
      {fields.map((f) => (
        <div key={f.labelKey}>
          <dt className="text-[11px] font-medium uppercase tracking-wide text-muted-foreground">
            {t(f.labelKey)}
          </dt>
          <dd className="break-words text-sm text-foreground">{f.value}</dd>
        </div>
      ))}
    </dl>
  )
}
```
Why it fails: `grid-cols-3` is unprefixed so it is the mobile default and also the `lg` value; the `sm:grid-cols-2` is then overridden by the base at every viewport where no `sm:` wins upward. The component breaks rule §1's mobile-first contract, and because the base value equals the largest column count, anything below `sm` gets a too-wide 3-column grid instead of the 1-column narrow default.

---

### §2 — Use max-* variants (max-md, max-lg) to target below a breakpoint, or stack md:max-xl: to hit an exact range.
**Simple — right**
```tsx
<div className="max-md:bg-muted md:bg-transparent">
</div>
```
**Simple — wrong** — violates: "Use max-* variants (max-md, max-lg) to target below a breakpoint, or stack md:max-xl: to hit an exact range."
```tsx
{/* max-md is written with a colon after max — Tailwind has no max-md: form. */}
<div className="max-md:bg-muted">
</div>
```
Why it fails: `max-md:` (colon form) is not a real variant — Tailwind 4 supports `max-md` as a standalone class-level variant (no trailing colon), and applies as `max-md:bg-muted`. Writing it as `max-md:` yields an unknown class that the scanner never turns into a rule, so the markup silently does nothing. Rule §2 is grounded in using the correct `max-*` form.

**Complex — right**
```tsx
export function QuoteActionBar({ onExport, onSend }: { onExport(): void; onSend(): void }) {
  return (
    <div className="flex flex-col gap-2 sm:flex-row sm:items-center">
      {/* Tablet-only in-between range: full-width send on <md, compact outline from md..xl. */}
      <Button onClick={onExport} className="w-full md:w-auto md:max-xl:px-3 md:max-xl:text-sm">
        {t("actions.export")}
      </Button>
      <Button onClick={onSend} className="w-full md:w-auto">
        {t("actions.send")}
      </Button>
    </div>
  )
}
```
**Complex — wrong**
```tsx
export function QuoteActionBar({ onExport, onSend }: { onExport(): void; onSend(): void }) {
  return (
    <div className="flex flex-col gap-2 sm:flex-row sm:items-center">
      {/* Wrong mix: max-* mixed with sm: gives an unreachable "below sm AND above sm" range. */}
      <Button onClick={onExport} className="w-full sm:max-xl:px-3 sm:max-xl:text-sm">
        {t("actions.export")}
      </Button>
    </div>
  )
}
```
Why it fails: stacking `sm:max-xl:` creates the range "≥sm AND <xl", but writing `w-full` unprefixed means it holds for every range inclusively, and the paired `px-3`/`text-sm` only apply mid-range and never when the button is full-width on phones — incoherent. Rule §2 requires an exact, deliberate range (`md:max-xl:`), not a min/max collision that leaves the narrow-viewport state undefined.

---

### §3 — Define responsive behavior with @container on a parent and @sm:/@md:/@lg: on children to size to the container, not the viewport.
**Simple — right**
```tsx
<div className="@container">
  <div className="@sm:grid-cols-2 grid grid-cols-1">...</div>
</div>
```
**Simple — wrong** — violates: "Define responsive behavior with @container on a parent and @sm:/@md:/@lg: on children to size to the container, not the viewport."
```tsx
{/* @container declared but children still use viewport breakpoints sm:md: */}
<div className="@container">
  <div className="sm:grid-cols-2 grid grid-cols-1">...</div>
</div>
```
Why it fails: The parent declares `@container`, but the children use plain `sm:`/`md:` viewport-breakpoint variants instead of `@sm:`/`@md:`. Those variants match the browser viewport, not the container, so the declared container has no effect and the component sizes to the window regardless of how much room the parent actually has. Rule §3's entire point — sizing to the container — is lost.

**Complex — right**
```tsx
export function QuoteCardBody({ lines, total }: { lines: LineItem[]; total: number }) {
  return (
    /* Parent is the measurement context; children size to IT, not to the viewport. */
    <div className="@container block">
      <div className="grid grid-cols-1 gap-3 @sm:grid-cols-2 @lg:grid-cols-3">
        {lines.map((l) => (
          <LineItemRow key={l.id} line={l} />
        ))}
      </div>
      <div className="@container-sm:hidden mt-3 flex justify-end">
        {/* total column collapses below a small container, independent of screen size */}
        <span className="text-sm font-semibold text-foreground">{formatMoney(total)}</span>
      </div>
    </div>
  )
}
```
**Complex — wrong**
```tsx
export function QuoteCardBody({ lines, total }: { lines: LineItem[]; total: number }) {
  return (
    <div className="@container block">
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {lines.map((l) => (
          <LineItemRow key={l.id} line={l} />
        ))}
      </div>
      <div className="hidden md:flex mt-3 justify-end">
        <span className="text-sm font-semibold text-foreground">{formatMoney(total)}</span>
      </div>
    </div>
  )
}
```
Why it fails: `@container` is set on the parent but every child still uses viewport variants (`sm:`, `lg:`, `md:`). When the card is rendered inside a narrow sidebar of a wide screen, the grid still shows 3 columns and the total is hidden on phones even though the container is tiny. Rule §3 is violated because the children never reference the container; they should use `@sm:@lg:` and `@container-sm:hidden`.

---

### §4 — Name nested containers with @container/{name} and target them with @sm/{name}: to style against a distant container.
**Simple — right**
```tsx
<div className="@container/summary">
  <div className="@container/details">
    <p className="@lg/summary:text-lg">Styled vs the outer sumary, not the inner one.</p>
  </div>
</div>
```
**Simple — wrong** — violates: "Name nested containers with @container/{name} and target them with @sm/{name}: to style against a distant container."
```tsx
<div className="@container/summary">
  <div className="@container/details">
    {/* @lg: resolves against the NEAREST container (details), not the named one. */}
    <p className="@lg:text-lg">Styled vs the inner details container.</p>
  </div>
</div>
```
Why it fails: With nested containers, an un-named `@lg:` variant resolves against the nearest ancestor container (`details`), not the intended `summary` container. The only way to target the distant `summary` container is a named query `@lg/summary:`. Rule §4 requires naming containers precisely because of this nearest-ancestor resolution.

**Complex — right**
```tsx
export function QuoteWorkspace({ quote }: { quote: Quote }) {
  return (
    <div className="@container/workspace grid gap-6 xl:grid-cols-[1fr_320px]">
      {/* Left column sized by the workspace container using a named target. */}
      <QuoteEditPane key={quote.id} />
      <aside className="@container/rail">
        <ActivityRail />
        {/* This pill reacts to the distant workspace container, not the narrow rail. */}
        <div className="hidden @2xl/workspace:flex mt-4 items-center gap-2">
          <Badge>{t("status.synced")}</Badge>
        </div>
      </aside>
    </div>
  )
}
```
**Complex — wrong**
```tsx
export function QuoteWorkspace({ quote }: { quote: Quote }) {
  return (
    <div className="@container/workspace grid gap-6 xl:grid-cols-[1fr_320px]">
      <QuoteEditPane key={quote.id} />
      <aside className="@container/rail">
        <ActivityRail />
        {/* Missing the /workspace name — @2xl: binds to the nearest container (the 320px rail),
            so an enormous rail width is required before this shows. */}
        <div className="hidden @2xl:flex mt-4 items-center gap-2">
          <Badge>{t("status.synced")}</Badge>
        </div>
      </aside>
    </div>
  )
}
```
Why it fails: `@2xl:` inside the `rail` aside resolves against the nearest container — the `@container/rail` — whose width is only 320px, so the pill effectively never appears even on ultra-wide screens. Rule §4 says target the distant container by name (`@2xl/workspace:`); without the name, the wrong (narrow) container is measured.

---

### §5 — Use @container-size for block-size-dependent units like cqb, falling back to @container (inline-size) for cqw/cqi.
**Simple — right**
```tsx
<div className="@container-size">
  {/* cqb tracks the block (height) size of the container. */}
  <div className="h-full">block-ish</div>
  <span className="cqb-1/2">half the block size</span>
</div>
```
**Simple — wrong** — violates: "Use @container-size for block-size-dependent units like cqb, falling back to @container (inline-size) for cqw/cqi."
```tsx
{/* cqb used under a container that only establishes inline-size (cqi/cqw). */}
<div className="@container">
  <span className="cqb-1/2">unset — the block axis was never established</span>
</div>
```
Why it fails: `@container` (default `type: inline-size`) only establishes the inline (width) axis, so a `cqb` (block-size) unit has nothing to reference, is unsupported, and goes unresolved. Rule §5: block-dependent units need `@container-size`, which additionally establishes `block-size`; use `@container` only for the width units `cqw`/`cqi`.

**Complex — right**
```tsx
export function QuoteCopiesPanel({ copies }: { copies: QuoteCopy[] }) {
  return (
    /* Height is significant here (fill the rail), so establish block-size too. */
    <div className="@container-size flex max-h-[480px] min-h-[200px] flex-col">
      <header className="shrink-0">{t("copies.title")}</header>
      <ul className="min-h-0 flex-1 divide-y divide-border overflow-auto">
        {copies.map((c) => (
          <li key={c.id} className="py-3">
            <p className="line-clamp-3 text-sm text-foreground">{c.text}</p>
          </li>
        ))}
      </ul>
      {/* cqb anchors a footer to the container's height, not the viewport. */}
      <footer className="shrink-0 border-t border-border px-3 py-2" style={{ minHeight: "cqb(48px)" }}>
        <span className="text-xs text-muted-foreground">{t("copies.count", { n: copies.length })}</span>
      </footer>
    </div>
  )
}
```
**Complex — wrong**
```tsx
export function QuoteCopiesPanel({ copies }: { copies: QuoteCopy[] }) {
  return (
    /* cqb used under a plain inline-size container — the height unit is undefined. */
    <div className="@container flex max-h-[480px] min-h-[200px] flex-col">
      <ul className="min-h-0 flex-1 divide-y divide-border overflow-auto">
        {copies.map((c) => (
          <li key={c.id} className="py-3">
            <p className="line-clamp-3 text-sm text-foreground">{c.text}</p>
          </li>
        ))}
      </ul>
      <footer
        className="shrink-0 border-t border-border px-3 py-2"
        style={{ minHeight: "cqb(48px)" /* invalid here */ }}
      >
        <span className="text-xs text-muted-foreground">{t("copies.count", { n: copies.length })}</span>
      </footer>
    </div>
  )
}
```
Why it fails: The parent declares only `@container` (inline-size), so the `cqb(48px)` in the footer has no block-size context and is unsupported — the footer collapses to its padding. The Tall/Tab `@container-size` is required to make block-axis units (`cqb`/`cqh`/`cqb()`) resolve.

---

### §6 — Use @min-[475px]: / @max-[960px]: arbitrary container queries for one-off sizes not in the default container scale.
**Simple — right**
```tsx
<div className="@container">
  <p className="@min-[475px]:text-base text-sm">Readable anywhere above 475px of container.</p>
</div>
```
**Simple — wrong** — violates: "Use @min-[475px]: / @max-[960px]: arbitrary container queries for one-off sizes not in the default container scale."
```tsx
<div className="@container">
  <p className="min-[475px]:text-base text-sm">matches viewport, not container.</p>
</div>
```
Why it fails: `min-[475px]:` (without the leading `@`) is a viewport media query, so it reacts to the window width; the intended behavior was container-relative. Rule §6 is specifically about container queries, so the arbitrary value must be prefixed `@min-[...]:`/`@max-[...]:`.

**Complex — right**
```tsx
// Anchored to a real one-off in this repo — ui/src/shared/components/entity-card.tsx:78
//   <dl className="mt-3 grid grid-cols-1 min-[420px]:grid-cols-2 gap-x-3 gap-y-2">
// THAT line is a VIEWPORT-relative arbitrary query. For container-relative behavior you prefix @:
export function QuoteCardMeta({ kpis }: { kpis: Kpi[] }) {
  return (
    <dl className="@container grid grid-cols-1 gap-2 @min-[420px]:grid-cols-2 @max-[720px]:gap-1">
      {kpis.map((k) => (
        <div key={k.labelKey} className="rounded-md border border-border px-2 py-1.5">
          <dt className="text-[11px] font-medium uppercase tracking-wide text-muted-foreground">
            {t(k.labelKey)}
          </dt>
          <dd className="text-sm font-semibold text-foreground">{k.value}</dd>
        </div>
      ))}
    </dl>
  )
}
```
**Complex — wrong**
```tsx
export function QuoteCardMeta({ kpis }: { kpis: Kpi[] }) {
  return (
    /* Drops the @ prefix → treats the arbitrary value as a VIEWPORT query,
       so the grid collapses based on screen size, not card width. */
    <dl className="@container grid grid-cols-1 gap-2 min-[420px]:grid-cols-2 max-[720px]:gap-1">
      {kpis.map((k) => (
        <div key={k.labelKey} className="rounded-md border border-border px-2 py-1.5">
          <dt className="text-[11px] font-medium uppercase tracking-wide text-muted-foreground">
            {t(k.labelKey)}
          </dt>
          <dd className="text-sm font-semibold text-foreground">{k.value}</dd>
        </div>
      ))}
    </dl>
  )
}
```
Why it fails: `min-[420px]:`/`max-[720px]:` without the `@` prefix resolve against the viewport. Inside the `@container` parent the cards change columns based on the browser window, not the card's own width — so the layout is inconsistent (a card in a sidebar reflows with the window). Rule §6 requires the `@min-[...]:`/`@max-[...]:` container form for these one-off sizes.

---

### §7 — Keep breakpoint and container values in rem so generated media/container queries sort consistently.
**Simple — right**
```tsx
/* v4 default scales are rem: sm = 40rem, md = 48rem, lg = 64rem, and @sm:@lg: etc. */
<p className="md:text-lg">In rem — consistent sort order.</p>
```
**Simple — wrong** — violates: "Keep breakpoint and container values in rem so generated media/container queries sort consistently."
```tsx
@theme inline {
  --breakpoint-md: 768px; /* px mixed with rem-based siblings */
}
```
Why it fails: Tailwind resolves media/container queries relative to the root font-size; declaring `--breakpoint-md: 768px` alongside rem-valued breakpoints (`sm: 40rem`, `lg: 64rem`) produces unsorted, off-by-one ordering when combined (768px ≈ 48rem, but px mixes with rem units so source-order sorting is non-deterministic). Rule §7: declare breakpoints in rem (`48rem`), not `px`, so `min-width` ranges sort and stack correctly.

**Complex — right**
```tsx
// ui/styles.css — theme rooted in rem so every generated query is comparable.
@import "tailwindcss";

@theme {
  --breakpoint-sm: 40rem;   /* 640px */
  --breakpoint-md: 48rem;   /* 768px */
  --breakpoint-lg: 64rem;   /* 1024px */
  --breakpoint-xl: 80rem;   /* 1280px */
  --breakpoint-2xl: 96rem;  /* 1536px */
}
```
**Complex — wrong**
```tsx
// ui/styles.css — a px value sneaks in beside rem breakpoints.
@import "tailwindcss";

@theme {
  --breakpoint-sm: 640px;
  --breakpoint-md: 48rem;   // 768px but written in rem
  --breakpoint-lg: 64rem;
}
```
Why it fails: `--breakpoint-sm: 640px` is expressed in `px` while `md` reads `48rem`. In the generated output the ordering of min-width rules across `sm`/`md`/`lg` no longer matches a monotonic rem scale, so compound or layered queries can sort out of order and a later utility can be dropped by the wrong earlier rule. Rule §7 demands an all-rem scale.

---

All 7 numbered rules (§1–§7) of the section covered.
