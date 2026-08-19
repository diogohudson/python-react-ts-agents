# jbe-30yr examples — architecture.md § component-boundaries

### §1 — Associate component state with position in the UI tree, so state is preserved when the same component type renders at the same position across renders.

**Simple — right**
Render the same input component at the same position across both branches, so React reuses the instance and the field keeps its value.
```tsx
function NameField() {
  const [name, setName] = useState("")
  return <input value={name} onChange={(e) => setName(e.target.value)} />
}

// Both branches render <NameField/> at the SAME position in the tree.
function TogglePanel({ show }) {
  return (
    <div>
      <NameField />
      {show ? <Notice text="shown" /> : <Notice text="hidden" />}
    </div>
  )
}
```
**Simple — wrong** — violates: "Associate component state with position in the UI tree, so state is preserved when the same component type renders at the same position across renders."
```tsx
function BinaryField() {
  const [value, setValue] = useState("")
  return <input value={value} onChange={(e) => setValue(e.target.value)} />
}

function TogglePanel({ show }) {
  return (
    <div>
      {show ? (
        <>
          <BinaryField />
          <p>visible</p>
        </>
      ) : (
        <BinaryField />  // <> differs → position shifts, state resets each toggle
      )}
    </div>
  )
}
```
Why it fails: `show` flips the `<>` fragment, so the siblings `BinaryField` + `<p>` swap the child index of `BinaryField` (0 in one branch, still 0 in the other but the element *beneath it* differs). The presence of `<p>` between renders makes React treat `BinaryField` as a different position in the tree, so the instance is destroyed on every toggle and the typed value is lost — exactly what §1 forbids. In React, position (child index among siblings) is what decides identity, not just the component type.

**Complex — right**
A drawer that keeps the user's unsent search text across open/close, because the tooltip is always rendered in the same slot regardless of panel state.
```tsx
// features/clients/components/client-search-drawer.tsx (React 19, Radix UI)
import { useState } from "react"
import * as Dialog from "@radix-ui/react-dialog"

export function ClientSearchDrawer() {
  const [query, setQuery] = useState("")
  return (
    <Dialog.Root>
      <Dialog.Portal>
        <Dialog.Content>
          {/* The text input always occupies child-index 0 inside Content. */}
          <input
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            className="w-full rounded-md border px-3 py-2 text-sm"
            placeholder="Search clients…"
          />
          <Dialog.Close asChild>
            <button className="text-sm text-muted-foreground">{t("common.close")}</button>
          </Dialog.Close>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  )
}
```
**Complex — wrong**
The same drawer, but the conditional wraps the input; toggling a second control re-shuffles its position and resets the draft search.
```tsx
// features/clients/components/client-search-drawer.tsx — position-shuffling variant.
export function ClientSearchDrawer({ showFilters }: { showFilters: boolean }) {
  const [query, setQuery] = useState("")
  return (
    <Dialog.Content>
      <Dialog.Title>{t("clients.search.title")}</Dialog.Title>
      {showFilters && (
        <div className="flex flex-wrap gap-2">{/* filter chips */}</div>
      )}
      {/* input index now shifts between 1 (filters shown) and 0 (hidden) */}
      <input
        value={query}
        onChange={(e) => setQuery(e.target.value)}
        className="w-full rounded-md border px-3 py-2 text-sm"
        placeholder="Search clients…"
      />
    </Dialog.Content>
  )
}
```
Why it fails: inserting the filter chips *before* the input only when `showFilters` is true changes the input's child index among `Dialog.Content`'s children (1 vs 0). React matches state by position, so toggling the filters remounts the input and throws away the user's in-progress search — the exact reset §1 tells you to avoid. Keep stable, identity-bearing elements (the input) at a fixed position, or give it a recognized identity via `key` per §2 rather than relying on implicit position.

### §2 — Reset a component's state by changing the key, giving it an explicit identity that overrides position-based matching.

**Simple — right**
Change `key` to force a brand-new instance with fresh state.
```tsx
function Selector({ profileId }: { profileId: string }) {
  const [choice, setChoice] = useState("")
  // New key → new instance → fresh state on every profile change.
  return <ProfilePicker key={profileId} choice={choice} onChange={setChoice} />
}
```
**Simple — wrong** — violates: "Reset a component's state by changing the key, giving it an explicit identity that overrides position-based matching."
```tsx
function Selector({ profileId }: { profileId: string }) {
  // No key — same component at same position keeps the OLD choice for a NEW profile.
  return <ProfilePicker choice={choice} onChange={setChoice} />
}
```
Why it fails: `ProfilePicker` sits at the same position across renders and React therefore preserves its instance. When `profileId` changes you still see the stale `choice`, even though the underlying data is different. §2 says the way to express "this is a different thing now" is a changed `key` — omitting it leaves React convinced nothing changed.

**Complex — right**
Reset the loaded quote whenever the selected client's identity changes, so the detail view starts in a clean loading state (real-world: `client-portal` tenant switching).
```tsx
// client-portal/components/quote-view.tsx (React 19, TanStack Query 5)
export function QuoteView({ quoteId }: { quoteId: string }) {
  const { data, isLoading, error } = useQuery({
    queryKey: ["portal", "quote", quoteId],
    queryFn: () => fetchQuote(quoteId),
  })

  return (
    <QuoteDetail
      key={quoteId}               // fresh mount when a different quote is opened
      quote={data}
      isLoading={isLoading}
      error={error}
    />
  )
}
```
**Complex — wrong**
```tsx
// client-portal/components/quote-view.tsx — no key on the re-used detail component.
export function QuoteView({ quoteId }: { quoteId: string }) {
  const { data, isLoading, error } = useQuery({
    queryKey: ["portal", "quote", quoteId],
    queryFn: () => quoteId ? fetchQuote(quoteId) : Promise.resolve(null),
  })

  return (
    <QuoteDetail quote={data} isLoading={isLoading} error={error} />
  )
}
```
Why it fails: `QuoteDetail` keeps its instance across `quoteId` changes, so internal state (expanded sections, a dismissible "quote updated" notice, scroll position held in `useRef`) carries over from the previous quote and misleads the reader. Its own internal `useState`/`useRef` does not reset just because the prop changed. §2's `key={quoteId}` is the correct reset primitive — it tears down the old instance and mounts a clean one, exactly like the pattern in §5.

### §3 — Declare component definitions at the top level of a module, never nested inside another component's body.

**Simple — right**
Define `Row` at module scope, so every render reuses one stable function reference.
```tsx
function Row() {
  return <tr><td className="px-2 py-1">…</td></tr>
}

function Table() {
  return (
    <table>
      {rows.map((r) => <Row key={r.id} />)}
    </table>
  )
}
```
**Simple — wrong** — violates: "Declare component definitions at the top level of a module, never nested inside another component's body."
```tsx
function Table() {
  // Nested definition: recreated as a NEW function type on every render.
  function Row() {
    return <tr><td className="px-2 py-1">…</td></tr>
  }
  return (
    <table>
      {rows.map((r) => <Row key={r.id} />)}
    </table>
  )
}
```
Why it fails: `Row` is redefined on every render of `Table`, so React sees a *new component type* each time and is forced to unmount+remount the whole `<tr>` subtree — wiping any state and throwing away the DOM instead of diffing it. It also violates §4 in practice because the children get remounted every render, defeating `key`. §3's fix is trivial: hoist `Row` to module scope so its reference is stable.

**Complex — right**
Render a per-line row through a top-level component inside an ag-Grid-free virtual table (representative stack-accurate code for a `warehouse` movements list).
```tsx
// features/warehouse/components/movements-table.tsx (React 19, TanStack Query 5, Tailwind 4)
import { useQuery } from "@tanstack/react-query"

function MovementRow({ m }: { m: Movement }) {
  return (
    <tr className="border-b border-border">
      <td className="px-3 py-2 text-sm">{m.sku}</td>
      <td className="px-3 py-2 text-sm text-muted-foreground">{m.qty}</td>
    </tr>
  )
}

export function MovementsTable() {
  const { data } = useQuery({ queryKey: ["warehouse", "movements"], queryFn: fetchMovements })
  return (
    <table className="w-full">
      <tbody>
        {data?.map((m) => <MovementRow key={m.id} m={m} />)}
      </tbody>
    </table>
  )
}
```
**Complex — wrong**
```tsx
// features/warehouse/components/movements-table.tsx — row defined inside the table body.
import { useQuery } from "@tanstack/react-query"

export function MovementsTable() {
  function MovementRow({ m }: { m: Movement }) {
    return (
      <tr className="border-b border-border">
        <td className="px-3 py-2 text-sm">{m.sku}</td>
        <td className="px-3 py-2 text-sm text-muted-foreground">{m.qty}</td>
      </tr>
    )
  }

  const { data } = useQuery({ queryKey: ["warehouse", "movements"], queryFn: fetchMovements })
  return (
    <table className="w-full">
      <tbody>
        {data?.map((m) => <MovementRow key={m.id} m={m} />)}
      </tbody>
    </table>
  )
}
```
Why it fails: `MovementRow` is declared inside `MovementsTable`, so a new function type is born each render. React sees a brand-new component type for every row on every render — even with stable `key={m.id}`, the whole tbody subtree unmounts and remounts each time the query refetches. That throws away the DOM, breaks focus/scroll, and defeats the very keys §4 mandates. Hoisting `MovementRow` to module scope (§3) keeps the reference stable and lets React diff properly.

### §4 — Give every rendered array item a stable, unique key from the data (such as a database ID), not the array index.

**Simple — right**
Use the row's own `id` as the key; index-free and stable across reorders, inserts and filters.
```tsx
function List({ items }) {
  return <ul>{items.map((item) => <li key={item.id}>…</li>)}</ul>
}
```
**Simple — wrong** — violates: "Give every rendered array item a stable, unique key from the data (such as a database ID), not the array index."
```tsx
function List({ items }) {
  // index changes as items are reordered/filtered → React reuses the WRONG row's state.
  return <ul>{items.map((item, i) => <li key={i}>…</li>)}</ul>
}
```
Why it fails: `key={i}` ties each row to its position, not its data. When rows are reordered, filtered or deleted, the indices shuffle and React pairs each item's preserved state (an input value, a collapsed accordion) with the wrong row. It also silently swallows re-renders as `data` grows or shrinks, producing stale UI. §4 demands a key derived from the record itself — a database `id` — so each row keeps an identity that moves with it.

**Complex — right**
Real-world anchor: the dashboard widget grid in `ui/src/features/insights/components/canvas-grid.tsx:66` keys each cell by `widget.id` — a stable DB identity, not the loop index.
```tsx
// features/insights/components/canvas-grid.tsx (React 19, TanStack Query 5, Tailwind 4)
import { useQuery } from "@tanstack/react-query"

export function CanvasGrid() {
  const { data } = useQuery({ queryKey: ["insights", "widgets"], queryFn: fetchWidgets })

  return (
    <div className="grid grid-cols-12 gap-3">
      {data?.map((widget) => (
        <div key={widget.id} className="col-span-6 min-h-[180px] rounded-lg border border-border bg-card">
          <WidgetCard widget={widget} />
        </div>
      ))}
    </div>
  )
}
```
**Complex — wrong**
Real-world anti-pattern anchor: `ui/src/features/insights/components/ai-proposal-card.tsx:122` keys the animated widget cards by `key={index}`.
```tsx
// features/insights/components/ai-proposal-card.tsx — index-based keys on the widget cards.
{widgets.map((widget, index) => {
  const isSelected = selectedSet.has(index)
  const cardStyle = isSelected ? "border-border bg-card" : "border-border/50 bg-muted/30"
  return (
    <div
      key={index}   // BUG: index, not widget identity
      className={`rounded-lg border transition-all ${cardStyle}`}
    >
      <WidgetCheckbox selected={isSelected} onChange={() => toggle(index)} />
    </div>
  )
})}
```
Why it fails: the cards carry selection state keyed off `index`, and the `key` is also `index`. Removing or reordering a widget from the list shifts every later index, so `selectedSet` — and the `WidgetCheckbox` instances — attach to the wrong widget after an edit. §4 says key by the record (`widget.id`); an index key travels with *position*, so state and DOM go stale as the array morphs. (Note the very same file's sibling UI, `canvas-grid.tsx:66`, gets it right with `key={widget.id}`.)

### §5 — Use keys to force a fresh mount and reset loading/internal state when a value's identity changes, e.g. key={image.src} to recreate an image.

**Simple — right**
Change `key` with the image source so each new src mounts a clean `<img>` that re-fires the load event and resets its own loading state.
```tsx
function Avatar({ src }: { src: string }) {
  const [loaded, setLoaded] = useState(false)
  // New src → new key → fresh <img>, `loaded` resets, onLoad fires again.
  return (
    <img
      key={src}
      src={src}
      onLoad={() => setLoaded(true)}
      className={loaded ? "" : "blur-sm"}
    />
  )
}
```
**Simple — wrong** — violates: "Use keys to force a fresh mount and reset loading/internal state when a value's identity changes, e.g. key={image.src} to recreate an image."
```tsx
function Avatar({ src }: { src: string }) {
  const [loaded, setLoaded] = useState(false)
  // Same <img> instance reused → src swaps but `loaded` stays true → stale UI.
  return (
    <img
      src={src}
      onLoad={() => setLoaded(true)}
      className={loaded ? "" : "blur-sm"}
    />
  )
}
```
Why it fails: without a `key{O src}`, the `<img>` element persists across `src` changes. React updates the `src` attribute but the internal `loaded` state (and any "image failed/loaded" flags) is never reset, and `onLoad` may not fire again for a cached URL, leaving the placeholder/lazy state stuck applied to the new image. §5's `key={image.src}` is the sanctioned way to tear down and remount so loading state resets per-identity.

**Complex — right**
A docked document preview that resets its zoom and page position for each newly selected quote PDF (real-world: `client-portal` signed-quote preview).
```tsx
// client-portal/components/quote-preview.tsx (React 19, TanStack Query 5, Tailwind 4)
export function QuotePreview({ pdfUrl }: { pdfUrl: string }) {
  const [zoom, setZoom] = useState(1)
  const [page, setPage] = useState(1)

  return (
    <div className="flex flex-col gap-2">
      <iframe
        key={pdfUrl}                    // new URL → fresh iframe, zoom/page reset
        src={pdfUrl}
        title="quote-preview"
        className="h-[70vh] w-full rounded-md border border-border"
      />
      <div className="flex items-center gap-2 text-sm">
        <button onClick={() => setZoom((z) => Math.max(0.5, z - 0.1))}>−</button>
        <button onClick={() => setZoom((z) => Math.min(2, z + 0.1))}>+</button>
        <button onClick={() => setPage((p) => Math.max(1, p - 1))}>prev</button>
        <button onClick={() => setPage((p) => p + 1)}>next</button>
      </div>
    </div>
  )
}
```
**Complex — wrong**
```tsx
// client-portal/components/quote-preview.tsx — same iframe reused across URLs.
export function QuotePreview({ pdfUrl }: { pdfUrl: string }) {
  const [zoom, setZoom] = useState(1)
  const [page, setPage] = useState(1)

  return (
    <div className="flex flex-col gap-2">
      <iframe
        src={pdfUrl}                    // url changes, but no key → instance reused
        title="quote-preview"
        className="h-[70vh] w-full rounded-md border border-border"
      />
      <div className="flex items-center gap-2 text-sm">
        <button onClick={() => setZoom((z) => Math.max(0.5, z - 0.1))}>−</button>
        <button onClick={() => setZoom((z) => Math.min(2, z + 0.1))}>+</button>
        <button onClick={() => setPage((p) => Math.max(1, p - 1))}>prev</button>
        <button onClick={() => setPage((p) => p + 1)}>next</button>
      </div>
    </div>
  )
}
```
Why it fails: the iframe is reused when `pdfUrl` changes, but `zoom`/`page` live in the surrounding component's state and are keyed to *nothing* — so switching to a second quote keeps the previous zoom and page, and the iframe's own internal render of the prior PDF lingers until it reloads. §5's rule (`key={pdfUrl}`) forces a fresh `iframe` mount for each new URL, resetting both the document's internal state and the parent's `zoom`/`page` to a clean 1/1 / 1. This mirrors the rotate/restart trick the ticker in `ui/src/features/screensaver/tiles/ticker.tsx` uses with `key={index}` to retrigger its `AnimatePresence` mount animation each cycle.
