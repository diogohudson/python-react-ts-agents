# jbe-30yr examples — state-and-data.md § zustand-usage

### §1 — Use zustand for global client state shared across components when React Context/prop drilling would be clumsy; never drill props through many levels for state that many unrelated branches read.
**Simple — right**
```ts
// auth-store.ts — global auth token shared by toolbars, nav, and pages
import { create } from 'zustand'

interface AuthState {
  token: string | null
  setToken: (token: string | null) => void
}

export const useAuthStore = create<AuthState>((set) => ({
  token: null,
  setToken: (token) => set({ token }),
}))
```
```tsx
// In unrelated branches: Sidebar reads it, ActivityLog reads it — no drilling
function AccountMenu() {
  const token = useAuthStore((s) => s.token)
  return token ? <span>Signed in</span> : <LoginLink />
}
```
**Simple — wrong** — violates: "Use zustand for global client state shared across components"
```tsx
// Token forced through three prop levels that never use it
<Shell token={token}>            // Shell only layouts children
  <Workspace token={token}>      // Workspace never touches token
    <ActivityLog token={token} /> // the only real consumer
  </Workspace>
</Shell>
```
Why it fails: The token is consumed only by a leaf, yet it is threaded through `Shell` and `Workspace`, which are unrelated to auth. Every re-render of either parent re-renders the whole chain, and any new consumer needs the prop added at every level. This is exactly the "clumsy prop drilling" §1 says a global store eliminates.
**Complex — right**
```tsx
// store/portal-session.ts — share selected supplier across client-portal branches
import { create } from 'zustand'

interface PortalSession {
  supplierId: string | null
  setSupplierId: (id: string) => void
}

// Mirrors ui/src/features/client-portal/cart.tsx's per-feature state pattern:
// one focused store per cross-cutting concern, consumed via a tiny hook.
export const usePortalSession = create<PortalSession>((set) => ({
  supplierId: null,
  setSupplierId: (supplierId) => set({ supplierId }),
}))

export const useSupplierId = () => usePortalSession((s) => s.supplierId)
```
```tsx
// Header selects it; the Cart drawer and the InvoiceList read it, no drilling
function CartToggle() {
  const supplierId = useSupplierId()
  return <CartBadge selected={supplierId !== null} />
}
```
**Complex — wrong**
```tsx
// supplierId drilled through Workspace → ProjectStrip → QuoteRow → QuoteActions
// even though QuoteActions is the only consumer
function SupplierWorkspace({ supplierId }: { supplierId: string | null }) {
  return (
    <ProjectStrip supplierId={supplierId}>
      <QuoteRow supplierId={supplierId} />
    </ProjectStrip>
  )
}
```
Why it fails: `supplierId` is a genuinely cross-cutting value read by a Cart drawer on one side of the tree and a QuoteActions leaf on another. Passing it down through `ProjectStrip` and `QuoteRow` — which never read it — couples unrelated layout branches and forces the parent to re-render the subtree on every change. Per §1 the store exists precisely to let unrelated branches read the same slice without props.

### §2 — Create stores via create() using set/get, reading slices with a per-hook selector function; never call the store hook without a selector and read the whole store, subscribing to every change.
**Simple — right**
```ts
import { create } from 'zustand'

interface UserPrefs {
  locale: 'pt' | 'en'
  density: 'comfortable' | 'compact'
  setLocale: (locale: 'pt' | 'en') => void
}

export const usePrefs = create<UserPrefs>((set) => ({
  locale: 'en',
  density: 'comfortable',
  setLocale: (locale) => set({ locale }),
}))
```
```tsx
function LocalePicker() {
  // Subscribes ONLY to locale, not density
  const locale = usePrefs((s) => s.locale)
  return <button onClick={() => usePrefs.getState().setLocale('pt')}>{locale}</button>
}
```
**Simple — wrong** — violates: "never call the store hook without a selector and read the whole store"
```tsx
function LocalePicker() {
  // No selector → subscribes to EVERY store field
  const { locale, density } = usePrefs()
  return <button onClick={() => usePrefs.getState().setLocale('pt')}>{locale}</button>
}
```
Why it fails: Calling `usePrefs()` with no selector subscribes the component to the whole store. Every time `density` changes — an unrelated preference — `LocalePicker` re-renders even though it only displays `locale`. §2 mandates a per-hook selector so the component re-renders only when its chosen slice changes.
**Complex — right**
```tsx
// store/bulk-selection.ts — bulk-selection state, the client-portal equivalent
// of the server-ownership logic in features/quotes/components/bulk-selection-context.tsx
import { create } from 'zustand'

interface BulkSelection {
  selectedIds: Set<string>
  toggle: (id: string) => void
  clear: () => void
}

export const useBulkSelection = create<BulkSelection>((set) => ({
  selectedIds: new Set(),
  toggle: (id) =>
    set((s) => {
      const next = new Set(s.selectedIds)
      next.has(id) ? next.delete(id) : next.add(id)
      return { selectedIds: next }
    }),
  clear: () => set({ selectedIds: new Set() }),
}))

export const useSelectedCount = () => useBulkSelection((s) => s.selectedIds.size)
```
```tsx
function BulkBar() {
  const count = useSelectedCount() // primitive selector → re-renders only on count change
  return count > 0 ? <span>{count} selected</span> : <span>Select rows</span>
}
```
**Complex — wrong**
```tsx
function BulkBar() {
  // Serializing the whole Set into a freshness-shifting string
  const raw = useBulkSelection() // no selector → subscribes to everything
  // And reading size through a .size property off the full state object
  return raw.selectedIds.size > 0 ? <span>selected</span> : <span>Select rows</span>
}
```
Why it fails: `useBulkSelection()` with no selector subscribes `BulkBar` to the entire store including the `toggle`/`clear` action functions, so any action identity change or unrelated write re-renders the bar. The correct slice is the scalar `selectedIds.size` returned by a selector (§2). Accessing `.size` off the whole-state object also defeats zustand's per-slice equality check, so re-renders are not bounded to the number actually relevant to this component.

### §3 — Keep zustand for cross-component/global state; don't bank route data or transient per-component UI in it — never put component-local UI state or router-owned route data into a global store.
**Simple — right**
```tsx
// Route data stays in the loader/route, transient UI stays in useState
function QuoteDetail() {
  const { quote } = useLoaderData()                    // route-owned, not in a store
  const [notesOpen, setNotesOpen] = useState(false)    // ephemeral local UI
  return <button onClick={() => setNotesOpen(true)}>Notes</button>
}
```
**Simple — wrong** — violates: "never put component-local UI state or router-owned route data into a global store"
```ts
import { create } from 'zustand'

// Two mistakes in one store:
interface BadStore {
  currentQuote: Quote | null     // route data the router already owns
  notesDrawerOpen: boolean       // one component's transient UI
  setCurrentQuote: (q: Quote | null) => void
  openNotesDrawer: () => void
}
export const useBadStore = create<BadStore>(...) // global store for both
```
Why it fails: `currentQuote` is router-owned loader data — the router already awaits and owns it, so mirroring it in a global store creates a second source of truth that drifts. `notesDrawerOpen` is single-component UI state that belongs in `useState`. §3 forbids banked route data and transient per-component UI in a global store; the store is only for state shared across unrelated components and not derived from the server.
**Complex — right**
```tsx
// Details that ONE panel needs stay local; cross-panel shared selection is global
function ClientPortalLayout() {
  const supplierId = useSupplierId() // zustand: cross-branch shared slice
  const { invoices } = useLoaderData() // router-ready route data, not banked
  const [showFilters, setShowFilters] = useState(false) // transient panel UI
  return (
    <InvoiceTable supplierId={supplierId} items={invoices} showFilters={showFilters} />
  )
}
```
**Complex — wrong**
```tsx
// Router loader data copied into zustand, plus a transient UI flag, in one store
function ClientPortalLayout() {
  // 'hydrate' duplicates what the loader already resolved — two sources of truth
  usePortalSession.setState({ invoices: /* fetched again here */ })
  const showFilters = usePortalSession((s) => s.showFilters)
  return <InvoiceTable showFilters={showFilters} />
}
```
Why it fails: Re-fetching invoices and writing them into the global store duplicates the loader's server-owned data, so a route reload and a store write disagree (server reads belong in loaders per §5 of the router section). The `showFilters` flag is a single panel's visibility state with no cross-branch consumers, so banking it globally subscribes every store subscriber to a local UI toggle. §3 keeps both out of zustand.

### §4 — Wrap object/array selectors in useShallow (import { useShallow } from 'zustand/react/shallow') to compare by shallow equality; never return a fresh object/array (e.g. Object.keys) from a selector, causing re-renders on every update via Object.is.
**Simple — right**
```ts
import { create } from 'zustand'
import { useShallow } from 'zustand/react/shallow'

interface Filters { activeTag: string | null; query: string }
interface FilterState { filters: Filters; setQuery: (q: string) => void }

export const useFilterStore = create<FilterState>((set) => ({
  filters: { activeTag: null, query: '' },
  setQuery: (query) => set((s) => ({ filters: { ...s.filters, query } })),
}))
```
```tsx
function TagFilter() {
  // Returns an object → must useShallow so object identity changes don't re-render
  const { activeTag, query } = useFilterStore(
    useShallow((s) => ({ activeTag: s.filters.activeTag, query: s.filters.query }))
  )
  return <input value={query} placeholder={activeTag ?? 'all'} />
}
```
**Simple — wrong** — violates: "never return a fresh object/array from a selector"
```ts
import { create } from 'zustand'
// Missing the useShallow import entirely
interface FilterState {
  filters: { activeTag: string | null; query: string }
  setQuery: (q: string) => void
}
export const useFilterStore = create<FilterState>((set) => ({
  filters: { activeTag: null, query: '' },
  setQuery: (query) => set((s) => ({ filters: { ...s.filters, query } })),
}))
```
```tsx
function TagFilter() {
  // ✓ useShallow absent: Object.is fails on every fresh {..} object
  const { activeTag, query } = useFilterStore((s) => ({
    activeTag: s.filters.activeTag,
    query: s.filters.query,
  }))
  return <input value={query} placeholder={activeTag ?? 'all'} />
}
```
Why it fails: The selector builds a brand-new object literal on every store notification. `Object.is` compares by reference, so the returned object is never equal to the previous one, and the component re-renders on every store update even when `activeTag` and `query` are unchanged. Wrapping the selector in `useShallow` compares the two shallow containers field-by-field so the component re-renders only when a field actually changed (§4).
**Complex — wrong**
```tsx
// Tenant list derived in a selector without useShallow → re-renders every update
function TenantSwitcher() {
  const tenantNames = useTenantStore((s) =>
    Object.keys(s.tenants)                 // brand-new array every call
  )
  return (
    <ul>
      {tenantNames.map((name) => <li key={name}>{name}</li>)}
    </ul>
  )
}
```
Why it fails: `Object.keys(s.tenants)` allocates a fresh array on every store notification, and `Object.is` never considers a new array equal to the previous one — so `TenantSwitcher` re-renders constantly. Per §4 the array-producing selector must be wrapped in `useShallow` so the array is compared shallowly (element references) instead of by identity, and only re-renders when the tenant keys actually differ.

### §5 — Prefer multiple primitive selectors for individual independent fields; reach for useShallow when a selector derives a new collection — never wrap every selector in useShallow or merge independent primitives into one recreated object.
**Simple — right**
```ts
export const usePrefs = create<{ locale: 'pt' | 'en'; density: string; setLocale: (l: 'pt' | 'en') => void }>((set) => ({
  locale: 'en',
  density: 'comfortable',
  setLocale: (locale) => set({ locale }),
}))
```
```tsx
function LocaleBadge() {
  // Independent primitive fields → two plain selectors, no useShallow
  const locale = usePrefs((s) => s.locale)
  const density = usePrefs((s) => s.density)
  return <span>{locale} · {density}</span>
}
```
**Simple — wrong** — violates: "never wrap every selector in useShallow or merge independent primitives"
```tsx
import { useShallow } from 'zustand/react/shallow'

function LocaleBadge() {
  // Merging two independent primitives into one recreated object just to use useShallow
  const { locale, density } = usePrefs(
    useShallow((s) => ({ locale: s.locale, density: s.density }))
  )
  return <span>{locale} · {density}</span>
}
```
Why it fails: The selector recreates a new object on every notification, which only stays referentially stable because `useShallow` compares it field-by-field — but that per-field comparison re-runs on every store write and is pure overhead for two primitives with strict equality. §5 says independent primitives get plain selectors (each `Object.is`-stable), and `useShallow` is reserved for selectors that derive a new collection where identity is otherwise never stable.
**Complex — right**
```tsx
// Independent primitives: plain selectors. Derived list: useShallow once.
function ClientPortalHeader() {
  const supplierId = usePortalSession((s) => s.supplierId)          // primitive → plain
  const isOnline = usePortalSession((s) => s.online)                // primitive → plain
  const accessibleIds = usePortalSession(
    useShallow((s) => s.invoices.filter((i) => i.supplierId === s.supplierId).map((i) => i.id))
  )                                                                // derived array → useShallow
  return (
    <header>
      <span>{supplierId}</span>
      <span>{isOnline ? 'online' : 'offline'}</span>
      <WorkspaceCount count={accessibleIds.length} />
    </header>
  )
}
```
**Complex — wrong**
```tsx
import { useShallow } from 'zustand/react/shallow'

function ClientPortalHeader() {
  // useShallow applied unconditionally, including to two independent primitives
  const { supplierId, isOnline } = usePortalSession(
    useShallow((s) => ({ supplierId: s.supplierId, isOnline: s.online }))
  )
  const accessibleIds = usePortalSession((s) => s.invoices.filter((i) => i.supplierId === s.supplierId))
  return (
    <header>
      <span>{supplierId}</span>
      <span>{isOnline ? 'online' : 'offline'}</span>
      <WorkspaceCount count={accessibleIds.length} />
    </header>
  )
}
```
Why it fails: `useShallow` is applied where the two selected values are independent primitives, forcing a per-field shallow comparison on every store write for values that plain `Object.is` selectors handle faster with no wrapper. Meanwhile the derived `filter(...).map(...)` array — the exact case §5 reserves for `useShallow` — is left unwrapped, so its fresh array identity re-renders the header constantly. The wrapping logic is inverted: `useShallow` goes on the primitives and is omitted where a collection is actually rebuilt.

### §6 — Use plain selectors for primitives since equality is strict; useShallow is only for object/array outputs — never apply useShallow (or not) regardless of whether the selected value is a primitive or a derived collection.
**Simple — right**
```ts
export const usePrefs = create<{ locale: string; setLocale: (l: string) => void }>((set) => ({
  locale: 'en',
  setLocale: (locale) => set({ locale }),
}))
```
```tsx
function LocaleBadge() {
  // Primitive selectors → plain selector; strict equality is enough
  const locale = usePrefs((s) => s.locale)
  return <span>{locale}</span>
}
```
**Simple — wrong** — violates: "never apply useShallow (or not) regardless of whether the selected value is a primitive"
```tsx
import { useShallow } from 'zustand/react/shallow'

function LocaleBadge() {
  // useShallow on a primitive string selector — no object/array is returned
  const locale = usePrefs(useShallow((s) => s.locale))
  return <span>{locale}</span>
}
```
Why it fails: `useShallow` compares shallow containers; it only matters when the selector returns an object or array that would otherwise fail `Object.is` equality. A primitive string already passes strict equality, so wrapping it is unnecessary overhead and signals a misunderstanding of what `useShallow` guards against (§6). The decision to use `useShallow` must follow the selected value's output type, not be applied uniformly.
**Complex — right**
```tsx
function ClientPortalStatus() {
  const count = usePortalSession((s) => s.invoices.length)          // primitive number → plain
  const firstId = usePortalSession((s) => s.invoices[0]?.id)        // primitive | undefined → plain
  const recentIds = usePortalSession(
    useShallow((s) => s.invoices.slice(-5).map((i) => i.id))        // derived array → useShallow
  )
  return (
    <dl>
      <dt>Count</dt><dd>{count}</dd>
      <dt>Recent</dt><dd>{recentIds.join(', ')}</dd>
    </dl>
  )
}
```
**Complex — wrong**
```tsx
import { useShallow } from 'zustand/react/shallow'

function ClientPortalStatus() {
  // useShallow on a primitive; TWO stale-derived arrays left unwrapped
  const count = usePortalSession(useShallow((s) => s.invoices.length))
  const recentIds = usePortalSession((s) => s.invoices.slice(-5).map((i) => i.id))
  return <div>{count} recent: {recentIds.join(', ')}</div>
}
```
Why it fails: `s.invoices.length` is a primitive `number` whose selector under `useShallow` gets compared pointlessly, while `slice(-5).map(...)` creates a fresh array on every notification that — unwrapped — re-renders the status block constantly. Both are out of step with §6: `useShallow` is applied to the primitive that doesn't need it and omitted on the derived collection that does. Selector wrapping must follow the output type of each slice.
