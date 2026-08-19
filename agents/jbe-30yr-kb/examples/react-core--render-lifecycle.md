# jbe-30yr examples — react-core.md § Render Lifecycle & Reconciliation

### §1 — Keep components pure so React can safely skip re-rendering a component when its props have not changed; dependence on outside mutation breaks the same-inputs-same-output contract that makes skipping safe.
**Simple — right**
```tsx
function Greeting({ name }: { name: string }) {
  return <h1>Hello {name}</h1>
}
// Same (name) input always renders the same <h1>. React can memoize/skip safely.
```
**Simple — wrong** — violates: "Keep components pure so React can safely skip re-rendering a component when its props have not changed"
```tsx
let hits = 0
function Greeting({ name }: { name: string }) {
  hits++ // mutates a module variable during render
  return <h1>{name} ({hits})</h1>
}
```
Why it fails: `<Greeting name="Aloha"/>` renders `(1)` on one pass and `(2)` on the next even though `name` did not change — the output depends on an outside mutable counter, so repeated renders of the identical props diverge. Reconciliation sees a re-render is "safe to skip" and yet skipping changes the visible screen, and re-rendering bumps the counter again. Same input no longer implies same output.
**Complex — right**
```tsx
// ui/src/shared/components/responsive-table-frame.tsx
// The frame derives everything (checkbox injection, CSV export, page totals) from
// props via pure Children.map/useMemo — no module-level counters, no prop mutation.
import type { ReactNode } from "react"

interface ResponsiveTableFrameProps {
  columns: CsvColumn[]
  rows: unknown[]
  children: ReactNode
}

export function ResponsiveTableFrame({ columns, rows, children }: ResponsiveResponsiveTableFrameProps) {
  return (
    <div className="overflow-x-auto rounded-md border">
      <table>{children}</table>
      <TablePaginationFooter total={rows.length} />
    </div>
  )
}
```
**Complex — wrong**
```tsx
// A chart/table component that tags rows with an ever-growing counter at render time.
import type { ReactNode } from "react"

let renderCount = 0 // module-level accumulator mutated during render

export function RowsChart({ rows }: { rows: Array<{ id: string; amount: number }> }) {
  const charted = rows.map((row) => {
    renderCount += 1
    return { ...row, seq: renderCount } // output leaks outside render state
  })
  return <pre>{JSON.stringify(charted)}</pre>
}
```
Why it fails: every render mutates the module-level `renderCount`, so the same `rows` prop produces a different `seq` value on each pass. React's "skip re-render when props unchanged" optimization is now unsafe — skipping would freeze `seq`, re-rendering would keep advancing it. The component is impure, so reconciliation and any future `React.memo` behave unpredictably.

### §2 — Pass expensive children as JSX (via `children`) so a parent state change re-renders the parent but skips the stable child subtree; passing fresh elements re-renders the child on every parent update even when its props are unchanged.
**Simple — right**
```tsx
function Dashboard() {
  // <ExpensiveSidebar> is created ONCE as JSX; parent clicks re-render Dashboard but skip it.
  return (
    <Page>
      <ExpensiveSidebar />
    </Page>
  )
}
```
**Simple — wrong** — violates: "Pass expensive children as JSX (via children) so a parent state change re-renders the parent but skips the stable child subtree"
```tsx
function Dashboard() {
  const [open, setOpen] = useState(false)
  // <ExpensiveSidebar /> is rebuilt fresh on every toggle → tree re-created each render.
  return (
    <Page sidebar={<ExpensiveSidebar />} />
  )
}
```
Why it fails: `sidebar={<ExpensiveSidebar />}` creates a fresh element on every `setOpen` render, so React reconciles and re-renders the whole sidebar even though nothing it depends on changed. The `<Page>…child…</Page>` JSX form keeps the element identity stable across parent renders so the child subtree is skipped.
**Complex — right**
```tsx
// ui/src/shared/components/responsive-table-frame.tsx — children as ReactNode,
// parent passes the full <table> subtree as JSX and owns its re-render for unrelated state.
import type { ReactNode } from "react"

interface FrameProps {
  onDownload?: () => void
  children: ReactNode
}

export function ResponsiveTableFrame({ onDownload, children }: FrameProps) {
  // A parent button (downloading CSV) toggling here does not re-render the children subtree.
  return (
    <div className="space-y-2">
      <Toolbar onDownload={onDownload} count={/* untouched by re-render */} />
      {children}
    </div>
  )
}
```
**Complex — wrong**
```tsx
// ui/src/features/quotes/pages/quote-audit.tsx (concept) — passing the render result
// instead of the JSX, forcing the expensive list subtree to rebuild on every parent update.
export function QuoteAuditList({ events }: { events: Array<{ id: string; label: string }> }) {
  const [filter, setFilter] = useState("")

  // Fresh array literal each render: every toggle re-executes the map and re-creates nodes.
  return <QueryState data={events} render={() => (<div>{events.map((e) => <EventRow key={e.id} event={e} />)}</div>)} />
}
```
Why it fails: building the JSX array eagerly inside the prop (or via a render fn that returns fresh elements) defeats React's ability to bail out of the child subtree when `filter` changes. Compare the real `quote-audit.tsx:280`, where `QueryState`'s render function returns the mapped list once and the parent's unrelated state does not force per-node reconstruction.

### §3 — Drive screen updates via state setters, never by mutating props or pre-existing variables during render; a mutation 'update' is invisible to reconciliation.
**Simple — right**
```tsx
function Counter() {
  const [count, setCount] = useState(0)
  return <button onClick={() => setCount(count + 1)}>{count}</button>
}
```
**Simple — wrong** — violates: "Drive screen updates via state setters, never by mutating props or pre-existing variables during render"
```tsx
function Counter({ start }: { start: number }) {
  // Mutating the incoming value directly — reconciliation never sees the change.
  return <button onClick={() => start++}>{start}</button>
}
```
Why it fails: `start` is a prop (immutable snapshot); `start++` mutates it but does not schedule a re-render, so React's reconciliation sees no state transition and the screen never updates. Updates must flow through `setState`.
**Complex — right**
```tsx
// Update flows through a setter; filter copies state instead of mutating it.
function StatusFilter({ all }: { all: string[] }) {
  const [active, setActive] = useState<string[]>(all)
  return (
    <select
      onChange={(e) => setActive((prev) => [...prev, e.target.value])}
    >
      {all.map((s) => <option key={s} value={s}>{s}</option>)}
    </select>
  )
}
```
**Complex — wrong**
```tsx
function StatusFilter({ defaults = [] }: { defaults?: string[] }) {
  // Impure update hidden by React: push mutates in place, no new state reference,
  // so reconciliation gets nothing new and the UI never reflects the change.
  defaults.push("pending")
  return <p>{defaults.join(", ")}</p>
}
```
Why it fails: `defaults.push(...)` mutates the pre-existing props array during render. In-place mutation does not create a new value, so React's reconciliation (which diffs the new render snapshot against the old) sees no change and does not display the pushed item — the "update" is invisible to the commit phase. Screen changes must originate from a state setter producing fresh state.

### §4 — Reserve externally visible side effects for event handlers first, and only then `useEffect` as a last resort; network calls and analytics must never run during the render pass, which must stay side-effect-free for reconciliation.
**Simple — right**
```tsx
function SaveButton() {
  const save = () => analytics.track("save_click") // handler: correct home for side effects
  return <button onClick={save}>Save</button>
}
```
**Simple — wrong** — violates: "network calls and analytics must never run during the render pass"
```tsx
function SaveButton() {
  analytics.track("save_click") // runs on EVERY render — StrictMode double, mount, re-renders
  return <button>Save</button>
}
```
Why it fails: `analytics.track` executes synchronously in the render body. It runs on every render (and twice under StrictMode's double-invocation) rather than once per user action, polluting the analytics stream and making the render pass impure. Side effects belong in the event handler or an Effect, never in the render body.
**Complex — right**
```tsx
import { useEffect, useState } from "react"

function ProductList({ sku }: { sku: string }) {
  const [items, setItems] = useState([])
  // Data fetch lives in an Effect (renders must stay side-effect-free), keyed to its input.
  useEffect(() => {
    let live = true
    fetch(`/api/products?sku=${sku}`)
      .then((r) => r.json())
      .then((d) => live && setItems(d))
    return () => { live = false }
  }, [sku])

  return <ul>{items.map((i) => <li key={i.id}>{i.name}</li>)}</ul>
}
```
**Complex — wrong**
```tsx
import { useState } from "react"

function ProductList({ sku }: { sku: string }) {
  const [items, setItems] = useState([])
  // Fetch issued directly in the render body — runs during the render pass itself.
  fetch(`/api/products?sku=${sku}`).then((r) => r.json()).then(setItems)
  return <ul>{items.map((i) => <li key={i.id}>{i.name}</li>)}</ul>
}
```
Why it fails: the `fetch` executes as part of the render pass, which must stay pure for reconciliation. Under StrictMode the render runs twice, so the network call fires twice; it also re-fires on every unrelated re-render (no dependency array to key it to `sku`), hammering the API and racing responses. Data fetching belongs in `useEffect` (`ui/src/features/quotes/pages/quote-audit.tsx` uses QueryState/hook-managed fetches — never a bare fetch in the body).

### §5 — Let reconciliation match list items by stable identity — React updates only what changed when items move, insert, or delete; recreated keys or omitted keys rebuild the entire list DOM each render, losing input and state.
**Simple — right**
```tsx
function Todos({ todos }: { todos: Array<{ id: number; text: string }> }) {
  return <ul>{todos.map((t) => <li key={t.id}>{t.text}</li>)}</ul>
}
```
**Simple — wrong** — violates: "recreated keys or omitted keys rebuild the entire list DOM each render"
```tsx
function Todos({ todos }: { todos: Array<{ id: number; text: string }> }) {
  return <ul>{todos.map((t, i) => <li key={i}>{t.text}</li>)}</ul>
}
```
Why it fails: `key={i}` binds each item to its *position*, not its identity. Inserting or deleting an item shifts every index, so React treats each moved item as a new element and rebuilds those DOM nodes — any text in an `<input>` inside the items is lost on reorder.
**Complex — right**
```tsx
// ui/src/features/quotes/pages/quote-audit.tsx:280 — map keyed by the item's DB id.
import type { EngagementEvent } from "./types"

export function AuditFeed({ data }: { data: { results: EngagementEvent[] } }) {
  return (
    <div className="space-y-0">
      {data.results.map((event) => (
        <EventRow key={event.id} event={event} />
      ))}
    </div>
  )
}
```
**Complex — wrong**
```tsx
import type { EngagementEvent } from "./types"

let seq = 0
export function AuditFeed({ data }: { data: { results: EngagementEvent[] } }) {
  return (
    <div className="space-y-0">
      {data.results.map((event) => (
        <EventRow key={seq++} event={event} />
      ))}
    </div>
  )
}
```
Why it fails: `key={seq++}` re-keys every item on every render because the counter advances on each pass — the same event gets a different key from one render to the next. React therefore treats every row as a brand-new element, tearing down and rebuilding the entire list DOM each render (exactly the "rebuild the entire list DOM ... losing input and state" the rule warns about). Compare the correct `key={event.id}` at `ui/src/features/quotes/pages/quote-audit.tsx:280`, where the stable id lets reconciliation match, move, and update only the changed rows.
