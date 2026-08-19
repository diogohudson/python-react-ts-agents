# jbe-30yr examples — react-hooks.md § premature-memoization

Stack context for Complex examples: React 19, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI. Sources are the real `ui/src` code of the Quotery Insights app.

### §1 — Treat useMemo as a pure performance optimization and never rely on it for correct behavior
**Simple — right**
```tsx
const total = items.reduce((sum, item) => sum + item.price, 0)
// No useMemo. Correctness does not depend on the value being cached.
return <Total amount={total} />
```
**Simple — wrong** — violates: "never rely on it for correct behavior"
```tsx
const value = useMemo(() => computeCurrent(), []) // empty deps on purpose
// ...
return <p>{value}</p>
```
Why it fails: the developer wants `computeCurrent()` guaranteed to run exactly once, so they pass `[]` to force caching. React may discard the cached value at any time — on memory pressure, on component state changes, or on any re-render where it chooses to recompute — so `value` can silently go stale or recompute. Correctness is now hinging on a cache that React explicitly does not promise to keep. When the value depends on props/state, an empty deps array is also the §4 silent-stale-read bug. Memoization changes no behavior; it only affects when a recompute happens. Relying on it for behavior is building on sand.

**Complex — right**
```tsx
// ui/src/features/insights/components/sql-editor.tsx:160-181
const sortedRows = useMemo(() => {
  if (!result) return []
  if (!sortField) return result.rows
  const colIdx = result.columns.indexOf(sortField)
  if (colIdx === -1) return result.rows
  return [...result.rows].sort((a, b) => {
    const va = a[colIdx]
    const vb = b[colIdx]
    if (va === null && vb === null) return 0
    if (typeof va === "number" && typeof vb === "number") {
      return sortDir === "asc" ? va - vb : vb - va
    }
    return sortDir === "asc" ? String(va).localeCompare(String(vb)) : String(vb).localeCompare(String(va))
  })
}, [result, sortField, sortDir])
```
Why it fails-safe: `sortedRows` is a derived view of `result`. When `result`, `sortField`, or `sortDir` change, the memo recomputes and yields the correct output. The screen never shows a stale sort because the dependency array mirrors exactly what the body reads. The empty-deps misuse in the Simple-wrong variant works only by coincidental timing; this variant is correct under every React reconciliation policy.

**Complex — wrong**
```tsx
const sortedRows = useMemo(() => sortRows(result?.rows ?? []), []) // pinned to mount
```
Why it fails: the dependency array is empty even though the body reads `result`. When the user runs another query and `result` changes, the memo keeps returning the first query's sort — cached behavior that never catches up. This is the SQL-editor file with the `[result, sortField, sortDir]` deps ripped out to "make it faster." Behavior pivots on a memo hit.

### §2 — Skip useMemo unless the calculation is genuinely expensive, such as creating or looping over thousands of objects
**Simple — right**
```tsx
const label = `${firstName} ${lastName}` // trivial string concat — no memo
const tag = `${nextState}: ${count}` // same — recomputing is free
```
**Simple — wrong** — violates: "Wrapping trivial string/array building in useMemo before any measured performance problem exists"
```tsx
const label = useMemo(() => `${firstName} ${lastName}`, [firstName, lastName])
const rows = useMemo(() => items.map(i => i * 2), [items]) // trivial map
```
Why it fails: recomputing a string concat or a small `.map` costs nanoseconds. Wrapping them in useMemo adds a hook bookkeeping call, an extra array compare, and indirection, with zero measurable win. It is premature — there is no measured performance problem (§4). It also lengthens the dependency array a developer must keep correct; a trivial expression is cheaper to recompute each render than it is to reason about whether its memo deps are right.

**Complex — right**
```tsx
// ui/src/features/insights/components/sql-editor.tsx:160-188
// Client-side sort of an arbitrary result set (could be thousands of rows)
const sortedRows = useMemo(() => {
  if (!result || !sortField) return result?.rows ?? []
  // ... spreads result.rows and runs localeCompare per pair ...
}, [result, sortField, sortDir])

// Client-side pagination derives from the sorted slice
const paginatedRows = useMemo(
  () => sortedRows.slice(page * pageSize, (page + 1) * pageSize),
  [sortedRows, page, pageSize],
)
```
Why it fails (right way): a `.sort` over thousands of rows is a real, order-N-log-N recompute that would run on every render and every keystroke if left unmemoized. Memoizing on `[result, sortField, sortDir]` skips the expensive divide-and-conquer sort on unrelated renders. The pagination memo is even cheaper to justify: it re-derives a page-sized slice so the table never re-renders a huge array. This is memoization for a genuine cost, not for a string.

**Complex — wrong**
```tsx
const displayLabel = useMemo(
  () =>
    i18n.resolved
      ? `${t("insights:range_from")} ${formatDate(range.from)}`
      : `${range.from} - ${range.to}`,
  [range.from, range.to, i18n.resolved],
)
```
Why it fails: this is the date-range-selector component (ui/src/features/insights/components/date-range-selector.tsx:97) taken from a real usage, but for a label whose computation is two string interpolations and a date formatter — sub-microsecond. Nothing here loops over thousands of objects. The memo buys zero time, costs a hook call, and forces the component to keep `[range.from, range.to, i18n.resolved]` exact; miss the `i18n` toggle and the label goes stale on language switch. A plain function call would be correct with no dep array to get wrong.

### §3 — Use useCallback only when you pass the same function reference to a memoized child component
**Simple — right**
```tsx
// Button is NOT memoized — a fresh onClick every render costs nothing
function Toolbar({ onSave }) {
  const handle = () => window.confirm("save?")
  return <button onClick={handle}>Save</button>
}
```
**Simple — wrong** — violates: "Wrapping every handler in useCallback even though the receiving component is not memoized buys nothing"
```tsx
function Toolbar() {
  const handleSave = useCallback(() => {
    setSaving(true)
  }, [setSaving])
  return <button onClick={handleSave}>Save</button> // no memo(Button)
}
```
Why it fails: `handleSave` is wrapped in useCallback so its reference is stable between renders, but nothing consumes that stability. The `<button>` is a host element, not a `memo()`-wrapped component, so it re-renders whenever the parent does regardless of the handler's reference. useCallback only matters when a memoized child does a shallow prop compare — with `memo(Button)`, `props.onClick` must be referentially equal to the previous prop or the memo breaks and the child re-renders. Without such a child, the wrap is a no-op that adds a dependency array to maintain.

**Complex — right**
```tsx
// ui/src/features/insights/components/canvas-grid.tsx:18-31 (context of a memoized grid row)
const Row = memo(function Row({ widget, onMove }: { widget: Widget; onMove: (id: string, g: GridPos) => void }) {
  return <div onClick={() => onMove(widget.id, ...)}>{widget.title}</div>
})

export function CanvasGrid({ widgets, onLayoutChange }) {
  // Stabilized because it is passed to memoized <Row> — and only then
  const handleMove = useCallback((id: string, g: GridPos) => onLayoutChange({ id, g }), [onLayoutChange])
  return widgets.map((w) => <Row key={w.id} widget={w} onMove={handleMove} />)
}
```
Why it fails (right way): `Row` is memoized, so a fresh `handleMove` each render would make `Row`'s prop compare fail and re-render every row on every parent render. useCallback keeps the reference stable across renders so the memoized rows skip re-render. The wrap is justified because a memoized consumer depends on the reference.

**Complex — wrong**
```tsx
import { useCallback } from "react"
// ui/src/features/insights/components/add-widget-wizard.tsx
const handleCreate = useCallback(async () => {
  await submit(widget)
  onDone()
}, [submit, onDone]) // dozens of useCallback wraps (wizard has ~12)
```
Why it fails: the wizard component passes these callbacks to ordinary `<button>`/`<RadioGroup.Item>` Radix host elements — none of which are `memo()`-wrapped and none of which shallow-compare their onChange props. The 12+ useCallback wraps here (add-widget-wizard.tsx:343-624) stabilize references nothing consumes. Every one is a no-op that only enlarges the dep-set a future editor must keep correct, and any one incorrect dep now silently recreates the "stable" callback. When the receiving component isn't memoized, drop the useCallback.

### §4 — Memoize nothing preemptively; add useMemo/useCallback only after profiling shows a real re-render bottleneck
**Simple — right**
```tsx
function Greeting({ name }) {
  const greeting = `Hello, ${name}!`
  return <h1>{greeting}</h1>
}
```
**Simple — wrong** — violates: "Memoizing as much as possible up front"
```tsx
function Greeting({ name }) {
  const greeting = useMemo(() => `Hello, ${name}!`, [name])
  const shout = useCallback(() => greeting.toUpperCase(), [greeting])
  return <h1 onClick={shout}>{greeting}</h1>
}
```
Why it fails: there is no profiled bottleneck; the developer "future-proofed" every derived value and handler. This reduces readability and, crucially, one always-fresh value anywhere in the dependency chain disables the whole memo. If `name` were itself a fresh object each render, `greeting`'s memo breaks anyway, and the preemptive `shout` wrap buys nothing. Memoization is a measured, targeted optimization — not a default posture.

**Complex — right**
```tsx
// ui/src/features/insights/components/canvas-grid.tsx:59
// A real, measured derivation: widgetsToLayout maps an unknown number of widgets
const layout = useMemo(() => widgetsToLayout(widgets), [widgets])
```
Why it fails (right way): the developers profiled the grid and found `widgetsToLayout` — a mapping that produces a full react-grid-layout layout array for every widget — was recomputed on unrelated renders. The memo on `[widgets]` is added after that measurement, targeting exactly the recompute that showed up as the bottleneck. It is the absence of a blanket `useMemo` around every other derivation in the file, and the presence of one around the single expensive step, that marks this as profiling-driven rather than preemptive.

**Complex — wrong**
```tsx
export function FilterBar({ filters, onChange }) {
  const clean = useMemo(() => filters.filter(Boolean), [filters])
  const visibleCount = useMemo(() => clean.length, [clean])
  const ok = useMemo(() => clean.every(f => f.value !== ""), [clean])
  const apply = useCallback(() => onChange(clean), [clean, onChange])
  const clear = useCallback(() => onChange([]), [onChange])
  return (
    <div>
      the real report expense here is <ResultTable rows={rows} />
    </div>
  )
}
```
Why it fails: `filters.filter(Boolean)` over a handful of filter chips (ui/src/features/.../filter-expression-editor.tsx:39 is a far smaller, simpler extension build) is trivial, yet everything is memoized preemptively and `apply`/`clear` are stabilized with no memoized consumer. The cascade `clean → visibleCount → ok → apply` creates a chain where any mistake in a dep makes the whole chain stale, and it gives the false impression that the expensive part of the screen was optimized. The real cost, the table, is where a targeted memo (or query caching) belongs — not the filter chips.

### §5 — Explicitly return your memoized object instead of using shorthand
**Simple — right**
```tsx
const user = useMemo(() => ({ id, name }), [id, name])
// parens body -> arrow returns the object literal
```
**Simple — wrong** — violates: "an arrow with braces needs an explicit return"
```tsx
const user = useMemo(() => { id, name }, [id, name])
// braces body -> arrow evaluates the statement 'id, name' and returns undefined
```
Why it fails: the arrow `() => { ... }` uses a block body, so it does not implicitly return. `() => { id, name }` is the comma operator statement — it evaluates `id`, then `name`, and the function returns `undefined`. `user` is now `undefined` everywhere, not `{ id, name }`. The one-char difference between `({ ... })` and `{ ... }` is the difference between an object and nothing. Any access like `user.name` throws a TypeError, and the linter sometimes can't catch it because the callback type-checks as `() => undefined`.

**Complex — right**
```tsx
// ui/src/features/insights/use-insights-identity.ts:18-27
export function useInsightsIdentity(): InsightsIdentity {
  const { me } = useAuth()
  const tenantId = me?.tenant?.id ?? "anon"
  const userId = me?.pk != null ? String(me.pk) : "anon"
  // Correct explicit-return form: parens after the arrow return the object literal
  return useMemo(() => ({ tenantId, userId }), [tenantId, userId])
}
```
Why it fails (right way): the outer `return` returns the `useMemo(...)` result, and the inner `({ tenantId, userId })` arrow returns the object because the parens wrap the expression. `useInsightsIdentity` is genuinely a correct use of memo (§6): the object it returns lands in React Query `queryKey` and `useCallback`/`useEffect` dependency arrays, so it must be referentially stable. The explicit-return form is exactly what ships in this real file.

**Complex — wrong**
```tsx
export function useInsightsIdentity(): InsightsIdentity {
  const { me } = useAuth()
  const tenantId = me?.tenant?.id ?? "anon"
  const userId = me?.pk != null ? String(me.pk) : "anon"
  return useMemo(() => { tenantId, userId }, [tenantId, userId]) // forgotten parens
}
```
Why it fails: dropping to `() => { tenantId, userId }` makes the memo return `undefined`. Downstream, the Insights `queryKey` becomes `["insights", undefined, featureId]`, silently breaking cross-tenant cache separation — every tenant/user now shares one `undefined` key entry (use-insights-identity.ts:4-7 documents that the key MUST be namespaced). The `useCallback`/`useEffect` deps that depend on this shape destructure `undefined`, and the board-detail auto-execute Effect churns. All from omitting two parentheses.

### §6 — Create a new function each render only when it breaks memo; function creation itself is not a problem to avoid
**Simple — right**
```tsx
function ExpensiveList({ rows, renderRow }) {
  return rows.map((r) => renderRow(r)) // fresh arrow each render — fine, no memo consumer
}
```
**Simple — wrong** — violates: "Avoid treating fresh functions or object literals as inherently expensive"
```tsx
const formatRow = useCallback((r: Row) => format(r), []) // no memoized consumer asked for stability
return rows.map((r) => formatRow(r))
```
Why it fails: creating a fresh function object on each render is not the cost — allocating a few dozen bytes is negligible. The only reason to stabilize a function with useCallback is a `memo()`-wrapped consumer that would otherwise re-render because its previous and next `onFormat` props differ. Here `formatRow` is called inline within the same component, so its reference is consumed and discarded in one render; stabilizing it is pure overhead that adds a dep array to audit.

**Complex — right**
```tsx
// ui/src/features/insights/use-insights-identity.ts:18-27
export function useInsightsIdentity(): InsightsIdentity {
  const { me } = useAuth()
  const tenantId = me?.tenant?.id ?? "anon"
  const userId = me?.pk != null ? String(me.pk) : "anon"
  // NOT premature: this object feeds TanStack Query keys and Effect deps.
  // A fresh literal each render would change those deps every render and
  // trigger an infinite execute loop. Stabilize on the primitive ids.
  return useMemo(() => ({ tenantId, userId }), [tenantId, userId])
}
```
Why it fails (right way): here a fresh object WOULD break behavior — not a memo, but real consumers. `tenantId` and `userId` are strings (primitive ids), so the memo genuinely stabilizes the returned object across renders. Passing that object to a `useEffect`/`useCallback` dependency array or a TanStack Query `queryKey` means the ref stays identical until the ids actually change, so the effect/query does not re-run on every render. The file comment (lines 22-25) names the exact failure it prevents (board-detail auto-execute infinite loop). Function/object creation was the problem only because a memoized consumer depends on the reference.

**Complex — wrong**
```tsx
export function useInsightsIdentity(): InsightsIdentity {
  const { me } = useAuth()
  // Fresh object literal every render — no memo
  return { tenantId: me?.tenant?.id ?? "anon", userId: me?.pk != null ? String(me.pk) : "anon" }
}
```
Why it fails: each render returns a NEW object with the same ids. Because this identity feeds TanStack Query `queryKey` arrays and `useCallback`/`useEffect` dependency arrays, the reference changes every render, so those deps change every render — the board-detail auto-execute Effect re-runs on every render, re-querying and re-triggering until it loops (use-insights-identity.ts:22-25 documents exactly this). Here the fresh-creation "non-problem" becomes a real bug because a consumer does a reference comparison, and stabilizing the object is the required fix — the §6 caveat that justifies the §4-preemptive exception.
