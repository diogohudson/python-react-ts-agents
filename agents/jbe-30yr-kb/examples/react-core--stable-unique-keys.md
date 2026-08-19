# jbe-30yr examples — react-core.md § stable-unique-keys

### §1 — Give every JSX element produced inside `map()` a `key` that is unique among its siblings and stable across renders
**Simple — right**
```jsx
function List({ items }) {
  return (
    <ul>
      {items.map((item) => (
        <li key={item.id}>{item.name}</li>
      ))}
    </ul>
  )
}
```
**Simple — wrong** — violates: "Give every JSX element produced inside `map()` a `key`"
```jsx
function List({ items }) {
  return (
    <ul>
      {items.map((item) => (
        <li>{item.name}</li>   // no key → React logs "Each child in a list should have a unique key"
      ))}
    </ul>
  )
}
```
Why it fails: Omitting `key` makes React fall back to matching array order, which is useless when an item is inserted, deleted, or reordered — it cannot tell two adjacent `<li>` apart, so it recreates DOM and fires the lint/React devtools warning. Every mapped element must carry a key.
**Complex — right**
```tsx
// ui/src/features/insights/components/canvas-grid.tsx:66 (real project)
{widgets.map((widget) => (
  <div key={widget.id} className="min-h-[180px]">
    {renderWidget(widget)}
  </div>
))}
```
**Complex — wrong**
```tsx
{widgets.map((widget) => (
  <div className="min-h-[180px]">
    {renderWidget(widget)}
  </div>
))}
```
Why it fails: Dashboards reorder widgets on layout change (react-grid-layout emits an ordered `widgets` array). Without `key={widget.id}`, React matches widgets by index, so when a user drags a widget the DOM children are recreated instead of moved and any internal widget state (active tab, scroll, pending input) is lost. The real fix is the `key={widget.id}` at canvas-grid.tsx:66.

### §2 — Use the item's inherent database primary key or UUID as the list `key`; do not use the array `index`
**Simple — right**
```jsx
const profiles = [{ id: 'a1', name: 'Ada' }, { id: 'b2', name: 'Grace' }]
function Profiles() {
  return profiles.map((p) => <Profile key={p.id} userId={p.id} />)
}
```
**Simple — wrong** — violates: "do not use the array `index`"
```jsx
function Profiles() {
  return profiles.map((p, i) => <Profile key={i} userId={p.id} />)
}
```
Why it fails: When an item is deleted or reordered, indices shift — the 3rd item becomes index 2 — so React wrongly thinks the existing component at that index is the same item and carries over stale state/DOM instead of matching by identity. The index is not an inherent property of the item.
**Complex — right**
```tsx
// ui/src/features/clients/components/delivery-addresses-panel.tsx:241-251 (real project)
{addresses.map((addr) => (
  <AddressCard
    key={addr.id}          // the delivery-address row id (DB primary key)
    addr={addr}
    onEdit={() => setEditing(addr)}
    onDelete={() => handleDelete(addr)}
    onSetDefault={() => handleSetDefault(addr.id)}
    contactSep={contactSep}
  />
))}
```
**Complex — wrong**
```tsx
{addresses.map((addr, index) => (
  <AddressCard
    key={index}            // index as key
    addr={addr}
    onEdit={() => setEditing(addr)}
    onDelete={() => handleDelete(addr)}
    onSetDefault={() => handleSetDefault(addr.id)}
    contactSep={contactSep}
  />
))}
```
Why it fails: Deleting the default address at index 1 shifts everything after it left by one; React recycles the card components under their old indices, so the "Set default" button and the input focus land on the wrong address. The real code correctly uses `key={addr.id}` (delivery-addresses-panel.tsx:243) — the DB primary key — not `index`.

### §3 — Never generate a key during render — `key={Math.random()}` re-keys every item each render
**Simple — right**
```jsx
function Tasks({ tasks }) {
  return tasks.map((t) => <Task key={t.id} task={t} />)
}
```
**Simple — wrong** — violates: "Never generate a key during render"
```jsx
function Tasks({ tasks }) {
  return tasks.map((t) => <Task key={Math.random()} task={t} />)
}
```
Why it fails: Every render produces a fresh random key, so React cannot recognise any component from the previous pass and unmounts + remounts the entire list — every input loses focus, every scroll resets, all state is re-initialised, and every descendant re-renders on each keystroke. A key must be a stable identifier that survives renders.
**Complex — wrong**
```tsx
const query = useQuery({
  queryKey: ['clients'],
  queryFn: () => api.listClients(),
})
...
{query.data?.map((client) => (
  <ClientRow key={crypto.randomUUID()} client={client} />
))}
```
**Complex — right**
```tsx
const query = useQuery({
  queryKey: ['clients'],
  queryFn: () => api.listClients(),
})
...
{query.data?.map((client) => (
  <ClientRow key={client.id} client={client} />
))}
```
Why it fails: `crypto.randomUUID()` runs in the render body even when `react-query` serves a cached list with unchanged data — each background refetch or re-render remounts every `<ClientRow>` and destroys any editing state the row holds. The right key is the stable `client.id` returned by the query, which lets TanStack Query's cached data reconcile list items in place.

### §4 — Place the `key` on the extracted list component itself (in the array loop), not on a root element inside the extracted component
**Simple — right**
```jsx
function List() {
  return friends.map((f) => <FriendCard key={f.id} friend={f} />)
}
function FriendCard({ friend }) {
  return <div className="card">{friend.name}</div>   // no key here
}
```
**Simple — wrong** — violates: "Place the `key` on the extracted list component itself"
```jsx
function List() {
  return friends.map((f) => <FriendCard friend={f} />)   // key missing in the loop
}
function FriendCard({ friend }) {
  return <div key={friend.id} className="card">{friend.name}</div>  // key inside, outside the array context
}
```
Why it fails: The `key` placed on a root element inside `FriendCard` is not in the `map()` array scope, so React sees an unkeyed `<FriendCard>` in the list, warns, and falls back to index-based matching. Keys only have meaning where the array is produced — on the element that `map()` returns.
**Complex — right**
```tsx
// ui/src/features/clients/components/recent-activity.tsx:50-51 (real project)
{query.isSuccess &&
  query.data.map((entry) => (
    <ActivityRow key={`${entry.kind}:${entry.id}`} entry={entry} />
  ))}
```
**Complex — wrong**
```tsx
function ActivityRow({ entry }: { entry: ClientActivityEntry }) {
  return <li key={`${entry.kind}:${entry.id}`}>{entry.label}</li>   // key on a root <li>, not in the map loop
}
// and the map call drops the key:
{query.isSuccess &&
  query.data.map((entry) => (
    <ActivityRow entry={entry} />
  ))}
```
Why it fails: The key now lives inside `ActivityRow`'s JSX, far from the `map()` at recent-activity.tsx:50, so React emits the missing-key warning and reconciles the list by array position. Inserting a new activity at the top shifts every existing row one index down and remounts them — losing any row-local state — exactly the bug the real composite key `key={\`${entry.kind}:${entry.id}\`}` (recent-activity.tsx:51) prevents.

### §5 — Remember `key` is a React hint, never a prop: components never receive `key` as a prop
**Simple — right**
```jsx
function Profiles() {
  return people.map((p) => <Profile key={p.id} userId={p.id} />)
}
function Profile({ userId }) {
  return <p>Profile {userId}</p>   // reads userId, not key
}
```
**Simple — wrong** — violates: "components never receive `key` as a prop"
```jsx
function Profile({ key, userId }) {
  return <p>Profile {key ?? userId}</p>   // key is undefined here even though it was set
}
```
Why it fails: React strips `key` before the component function runs, so destructuring `key` yields `undefined`. Reading it as a prop silently breaks — the component cannot know which item it represents unless the id is passed separately (here `userId`). Persistently passing the id on its own prop is the contract.
**Complex — right**
```tsx
{widgets.map((widget) => (
  <WidgetTile key={widget.id} widget={widget} />
))}

function WidgetTile({ widget }: { widget: WidgetSummary }) {
  const { t } = useTranslation("insights")
  // key={widget.id} (canvas-grid.tsx:66) is consumed by React for reconciliation;
  // the component reads widget.id from the widget prop, never from a "key" prop.
  return <div>{t("widget.title")} — {widget.id}</div>
}
```
**Complex — wrong**
```tsx
{widgets.map((widget) => (
  <WidgetTile key={widget.id} />
))}

function WidgetTile({ key }: { key?: string }) {
  const { t } = useTranslation("insights")
  return <div>{t("widget.title")} — {key}</div>  // key is undefined at runtime
}
```
Why it fails: The `key={widget.id}` on the `<WidgetTile>` in the map is consumed by React's reconciler and never delivered to the function, so `key` is `undefined` inside `WidgetTile` and the title renders with an empty id. The data must be forwarded as an ordinary prop (e.g. `widget={widget}`), matching how the real dashboard passes the whole `widget` object and reads `widget.id` from it.

### §6 — Use explicit `<Fragment key={...}>` when one list item must render multiple sibling DOM nodes
**Simple — right**
```jsx
function List() {
  return items.map((it) => (
    <Fragment key={it.id}>
      <dt>{it.term}</dt>
      <dd>{it.def}</dd>
    </Fragment>
  ))
}
```
**Simple — wrong** — violates: "the `<>` shorthand cannot take a key"
```jsx
function List() {
  return items.map((it) => (
    <>
      <dt>{it.term}</dt>
      <dd>{it.def}</dd>
    </>
  ))
}
```
Why it fails: The `<>` shorthand is syntax sugar for `<Fragment>` with no attributes, so there is nowhere to put a key — the mapped list produces two unkeyed siblings per item and React warns and reconciles by index. Only the explicit `<Fragment key={...}>` form can carry a key on a multi-node list item.
**Complex — right**
```tsx
{payments.map((payment) => (
  <Fragment key={payment.id}>
    <div className="col-amount">{formatCurrency(payment.total)}</div>
    <div className="col-status">{statusLabel(payment.status)}</div>
  </Fragment>
))}
```
**Complex — wrong**
```tsx
{payments.map((payment) => (
  <>
    <div className="col-amount">{formatCurrency(payment.total)}</div>
    <div className="col-status">{statusLabel(payment.status)}</div>
  </>
))}
```
Why it fails: Each payment row emits two adjacent grid-cells with no key on the container, so React treats every cell as a separate unkeyed list child. Reordering/inserting a payment scrambles which amount matches which status cell, and focus/state in those cells is not preserved across updates — the explicit `<Fragment key={payment.id}>` keeps the two cells attached to a single keyed item.

### §7 — Reuse the same key values safely across multiple different arrays — keys need uniqueness only among siblings of a single array
**Simple — right**
```jsx
// Both arrays key on the same ids — no conflict because they are separate sibling scopes
left.map((x) => <Row key={x.id} />)
right.map((x) => <Row key={x.id} />)
```
**Simple — wrong** — violates: "keys need uniqueness only among siblings of a single array; do not force global uniqueness"
```jsx
function List() {
  return a.map((x) => <A key={`global-${x.id}`} />)
    .concat(b.map((y) => <B key={`global-${y.id}`} />))
}
// "prefixing" keys to force global uniqueness across arrays is unnecessary
```
Why it fails: This is not a key bug but global-uniqueness cargo cult — appending `global-` prefixes to make keys unique across arrays adds noise and risks collision bugs of its own (e.g. when two different arrays legitimately share the same id space). Keys only need to differ from other keys in the same `map()`; separate arrays are separate reconciliation scopes.
**Complex — right**
```tsx
// ui/src/features/clients/components/portal-access-tab.tsx — contacts and
// company reps are two separate arrays; both key on their own `.id` and that's fine
{companyContacts.map((c) => (
  <tr key={c.id}> ... </tr>          // own sibling scope
))}
{reps.map((rep) => (
  <SelectItem key={rep.id} value={rep.id}> ... </SelectItem>  // separate scope
))}
```
**Complex — wrong**
```tsx
// Needlessly concatenating-contact + representant keys into one global namespace
const combinedKey = (kind: string, id: string) => `global:${kind}:${id}`
{companyContacts.map((c) => (
  <tr key={combinedKey("contact", c.id)}> ... </tr>
))}
{reps.map((rep) => (
  <SelectItem key={combinedKey("rep", rep.id)} value={rep.id}> ... </SelectItem>
))}
```
Why it fails: The contacts `<tr>` keyed by `c.id` and the reps `<SelectItem>` keyed by `rep.id` never clash because they live in different arrays (portal-access-tab.tsx:213 and :377), so forcing a `global:` namespace is pointless ceremony that conceals the real ids and can collide if the two id spaces ever overlap after a refactor. Each array keeps its own plain `.id` keys.

### §8 — Choose keys that identify an item throughout its lifetime so React can match, insert, delete, and reorder items correctly
**Simple — right**
```jsx
function tasks() {
  return todos.map((t) => <Todo key={t.id} todo={t} />)
}
```
**Simple — wrong** — violates: "Choose keys that identify an item throughout its lifetime"
```jsx
function tasks() {
  return todos.map((t, i) => <Todo key={`${t.status}-${i}`} todo={t} />)
}
```
Why it fails: The key changes the moment the item's status or position changes — i.e. exactly when the item's own state should be preserved (an in-progress checkbox may flip to done and the key recomposes). A key bound to mutable/derived data makes React treat the same logical todo as a brand-new element on every state change.
**Complex — right**
```tsx
// ui/src/features/insights/pages/board-list.tsx:138 — a widget keeps the same
// board.id key across every reorder, rename, and refetch
{boards.map((board) => (
  <BoardCard key={board.id} board={board} onRename={...} onArchive={...} />
))}
```
**Complex — wrong**
```tsx
{boards.map((board, i) => (
  <BoardCard
    key={`${board.title}-${i}`}     // key tied to mutable title + shifting index
    board={board}
    onRename={onRename}
    onArchive={onArchive}
  />
))}
```
Why it fails: Renaming a board changes `board.title`, so its key changes in the same render that should just relabel the existing card — React unmounts and remounts the card, dropping any open renaming input and any scroll position. Sorting the list by title also shifts `i` and rekeys every card. The stable lifetime identifier is `board.id` (board-list.tsx:138), unchanged through renames, reorders, and refetches, letting React match the same DOM/component across the whole lifetime.
