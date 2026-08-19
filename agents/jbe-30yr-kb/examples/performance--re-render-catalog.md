# jbe-30yr examples — performance.md § re-render-catalog

All content in English. Numbered rules taken from the "Re-render catalog (the N+1 of React)" section (§1-6). "Complex" examples use the real Quotery stack (React 19, Vite 8, TS 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI) and cite real Quotery code where applicable.

---

### §1 — Split state, context, and slow subtrees so that a state update re-renders only the components that consume it, never every ancestor; never lift frequently-changing state to a large parent when a single value change re-renders the whole subtree.

**Simple — right**
```tsx
function WidgetCard({ widget }: { widget: InsightWidget }) {
  const [dirty, setDirty] = useState(false)
  // dirty lives HERE — updating it re-renders only this card, not the grid.
  return (
    <div>
      <h3>{widget.title}</h3>
      <button onClick={() => setDirty((d) => !d)}>
        {dirty ? "Saved" : "Unsaved"}
      </button>
    </div>
  )
}
```

**Simple — wrong** — violates: "never lift frequently-changing state to a large parent when a single value change re-renders the whole subtree"
```tsx
function Dashboard() {
  const [dirtyWidgetIds, setDirtyWidgetIds] = useState<string[]>([])
  return (
    <div>
      {widgets.map((w) => (
        // Every card reads the parent's state slice...
        <WidgetCard
          key={w.id}
          widget={w}
          isDirty={dirtyWidgetIds.includes(w.id)}
          onDirty={() =>
            setDirtyWidgetIds((ids) =>
              ids.includes(w.id) ? ids : [...ids, w.id],
            )
          }
        />
      ))}
    </div>
  )
}
```

Why it fails: every `setDirtyWidgetIds` call in the shared-parent `Dashboard` re-renders `Dashboard` and therefore re-renders **every** `WidgetCard` child, even the ones whose widget never changed. One checkbox toggles the whole 12-column grid. The fix (§1) is to push the scalar `dirty` state down into each `WidgetCard`, so toggling one card re-renders exactly that one subtree.

**Complex — right**
```tsx
// ui/src/features/insights/components/canvas-grid.tsx
// Per-card state stays inside each card; the grid only re-renders when the
// layout itself changes, not on casual edits.
const layout = useMemo(() => widgetsToLayout(widgets), [widgets])
```

The grid holds no per-widget editing state. Each widget card is a self-contained subtree (`renderWidget(widget)` — ui/src/features/insights/components/canvas-grid.tsx:43, :101) that owns its own draft/editing flags. Dragging rows in `ResponsiveGridLayout` re-renders only the grid shell around the layout `useMemo` at line 59 — a single widget's internal dnd state never bubbles up to re-render its siblings.

**Complex — wrong**
```tsx
function Dashboard() {
  const { data: widgets } = useQuery(widgetsOptions())
  const [editId, setEditId] = useState<string | null>(null) // lifted too high

  return (
    <CanvasGrid
      widgets={widgets ?? []}
      renderWidget={(widget) => (
        <WidgetCard
          widget={widget}
          isEditing={editId === widget.id} // every card reads `editId`
          onStartEdit={() => setEditId(widget.id)} // one keystroke → Dashboard re-renders
        />
      )}
    />
  )
}
```

Why it fails: `editId` is defined on `Dashboard`, so the moment the user starts typing in one widget's editor, `Dashboard` re-renders and re-runs `renderWidget` for **every** widget. That sweeps the whole grid — the dashboard grid, the metric tiles, the charts — through reconciliation on a single focused field. §1 demands the editing state be local to the one widget being edited.

---

### §2 — Isolate stable, expensive UI inside memoized or stable-referenced components so parent re-renders do not force costly reconciliation; never write expensive components inline in a parent that re-renders often.

**Simple — right**
```tsx
const GaugeChart = memo(function GaugeChart({ value }: { value: number }) {
  return <radial-gauge value={value} /> // expensive SVG/re-render work
})
```

**Simple — wrong** — violates: "never write expensive components inline in a parent that re-renders often"
```tsx
function MetricCard({ value, onCustomize }) {
  return (
    <div>
      {/* fresh element type each render → always remounts, never reconciles */}
      <radial-gauge value={value / 2 + offset()} />
      <button onClick={onCustomize}>Customize</button>
    </div>
  )
}
```
(Also wrong: a plain function component is fine, but an expensive subtree written inline in a frequently-re-rendering ancestor gets reconciled every time.)

Why it fails: `GaugeChart` here is not memoized, and the gauge is rendered inline inside an ancestor that re-renders often (e.g. on every typeahead keystroke or websocket tick). Each parent render produces a fresh element for the expensive gauge, forcing React to reconcile (and often re-run) the whole gauge rendering each time — O(parent renders) work for UI that did not change. Memoizing the gauge and giving it a stable reference lets React bail out of reconciling it when its `value` prop is unchanged.

**Complex — right**
```tsx
// ui/src/features/insights/components/canvas-grid.tsx — heavy widget render isolated
// React 19 idiomatic: memo + stable render function so the grid's re-renders
// (drag/resize) don't re-run each widget's costly body.
export const CanvasGrid = memo(function CanvasGrid({
  widgets,
  renderWidget,
}: CanvasGridProps) {
  const layout = useMemo(() => widgetsToLayout(widgets), [widgets])
  return (
    <>
      <GridBackground />
      {widgets.length === 0 ? (
        <EmptyState />
      ) : (
        <ResponsiveGridLayout layout={{ lg: layout }}>
          {widgets.map((widget) => (
            <div key={widget.id}>{renderWidget(widget)}</div>
          ))}
        </ResponsiveGridLayout>
      )}
    </>
  )
})
```

Why it fails (contrast): the real grid isolates the expensive `GridBackground` (ui/src/features/insights/components/canvas-grid.tsx:17 — renders 12×30 = 360 cells) and each widget behind a stable `renderWidget` prop. When the parent dashboard re-renders for unrelated reasons, `CanvasGrid`'s own `memo` + `useMemo(layout, [widgets])` bail out, and the 360-cell background is never rebuilt. Writing `GridBackground` inline (fresh array of 360 divs on every render) forces that whole reconciliation each time.

**Complex — wrong**
```tsx
function Dashboard() {
  const [preview, setPreview] = useState<WidgetId | null>(null)
  // `renderWidget` is declared inline, without useCallback → NEW function
  // identity every Dashboard render → memoized children re-render anyway.
  return (
    <CanvasGrid
      widgets={widgets ?? []}
      renderWidget={(widget) => (
        <WidgetCard
          widget={widget}
          isActive={preview === widget.id}
          onClick={() => setPreview(widget.id)}
        />
      )}
    />
  )
}
```

Why it fails: even with `memo` on the grid, the inline arrow passed as `renderWidget` gets a **new reference on every `Dashboard` render**, so `memo` sees a changed prop and cannot bail out — the entire grid and every memoized widget re-renders on each keystroke. §2 requires stable references: hoist `renderWidget` out of the parent (or wrap it in `useCallback`) so parent re-renders do not cascade.

---

### §3 — Let the browser yield between discrete interaction updates by deferring non-render-critical work until after the next frame; never run all background and UI work synchronously in one event callback.

**Simple — right**
```tsx
function SaveButton() {
  const save = async () => {
    await api.save()                  // do the network write first
    requestAnimationFrame(() => {     // then let paint happen, then update UI
      setIsSaved(true)
    })
  }
}
```

**Simple — wrong** — violates: "never run all background and UI work synchronously in one event callback"
```tsx
function SaveButton({ widget }) {
  const onClick = async () => {
    audit.log(widget)             // sync, CPU-cheap but on the hot path
    const res = await save()
    metrics.report(res)           // another sync burst
    setIsSaved(!res.ok)
    prefetchCompanion()           // background work, not deferred
    recomputeLayout()             // happens in the SAME callback as UI update
  }
}
```

Why it fails: everything — the UI state update, the layout recompute, and the background prefetch — runs back-to-back in one event callback. The browser cannot paint between them, so the user sees the whole block as one long frame (a laggy "we're doing everything at once" pane). §3 wants the render-critical UI update isolated so painting can happen, then the non-critical background work deferred to after the next frame.

**Complex — right**
```tsx
// Quotery widgets dashboard — defer non-critical grid metric update past paint
function Dashboard() {
  const [toast, setToast] = useState<string | null>(null)
  const { mutate } = useMutation({
    mutationFn: (id) => api.reorderWidget(id),
    onSuccess: async (_, id) => {
      // 1) render-critical: show saved immediately
      setToast(t("dashboard.saved"))
      // 2) yield so the toast paints, then refresh the derived grid metrics
      requestAnimationFrame(() => {
        queryClient.invalidateQueries({ queryKey: ["grid-metrics"] })
      })
    },
  })
  /* react-hook-form + Radix toast bound to `toast`/`setToast` here */
}
```

Why it fails (contrast): the right example splits the block — `setToast` lands first so the Radix toast paints, and the background `invalidateQueries` (which re-runs the grid-metrics query and re-sorts the dashboard) is deferred via `requestAnimationFrame` so it does not join the interaction into one blocking task.

**Complex — wrong**
```tsx
function Dashboard() {
  const { mutate } = useMutation({
    mutationFn: (id) => api.reorderWidget(id),
    onSuccess: async (data) => {
      setToast(t("dashboard.saved"))            // UI work...
      setGridMetrics(deriveMetrics(data))       // derived re-render work...
      await queryClient.invalidateQueries({     // ...and network-driven re-render
        queryKey: ["grid-metrics"],
      })                                        // ...all in one synchronous burst
      await prefetch("full-widgets")            // more, behind the same callback
    },
  })
}
```

Why it fails: the success handler performs the state update, the derived-metrics recompute, the query invalidation, and a prefetch all in one event callback. React batches these into a single commit and the extra network-backed re-renders happen before the browser yields — the whole interaction feels like one blocking pulse instead of discrete steps. §3 requires yielding to the frame boundary between the critical UI update and the deferred background refresh.

---

### §4 — Reduce DOM size so rendering work per update finishes quickly and scales sublinearly; never allow an unbounded, enormous DOM that makes every render and layout pass expensive.

**Simple — right**
```tsx
const rows = data.filter(Boolean).slice(0, 200) // bounded, paginated window
```

**Simple — wrong** — violates: "never allow an unbounded, enormous DOM that makes every render and layout pass expensive"
```tsx
const rows = hugeResponse                    // unbounded — entire AR/AP export
// rendered as <tr key={i}> for every single row with no pagination/windowing
```

Why it fails: rendering every row from an unbounded data source keeps `hugeResponse.length` nodes in the DOM. Every single update — a cell toggle, a filter re-run, a sort — walks the whole tree during reconciliation and forces a full layout pass proportional to the DOM size. An operation that should be O(visible) becomes O(total rows), which does not scale. §4 says bound the DOM (pagination, virtualization, windowing) so per-update work stays small.

**Complex — right**
```tsx
// Quotery AR/AP run-grid — cap the rendered DOM with client-side pagination
function SupplierPayGrid({ rows }: { rows: PaymentRow[] }) {
  const [page, setPage] = useState(0)
  const PAGE_SIZE = 50
  const pageRows = rows.slice(page * PAGE_SIZE, (page + 1) * PAGE_SIZE)
  // DOM is always ≤50 <tr>, regardless of a thousand-row AR export.
  return (
    <table>
      <tbody>
        {pageRows.map((r) => (
          <PaymentRow key={r.id} row={r} />
        ))}
      </tbody>
      <Pagination
        page={page}
        total={rows.length}
        onChange={setPage}
      />
    </table>
  )
}
```

Why it fails (contrast): the bounded version keeps at most 50 rows mounted. React's `key`-based diff and the browser's layout both operate on ≤50 rows, so a state update on any row is O(50) rather than O(thousands). §4's "scales sublinearly" goal is met by never letting the exported dataset translate 1:1 into DOM nodes.

**Complex — wrong**
```tsx
function SupplierPayGrid({ rows }: { rows: PaymentRow[] }) {
  return (
    <table>
      <tbody>
        {rows.map((r) => (
          <PaymentRow key={r.id} row={r} />
        ))}
      </tbody>
    </table>
  )
}
```

Why it fails: when `rows` is the full unpaid-supplier export (potentially thousands of rows), the table mounts every one. Sorting a column, ticking a checkbox, or keyboard-selecting a row walks all of them — reconciliation and layout grow linearly with the export. Over time rows grow, the DOM grows, and every render and layout pass gets slower. §4 forbids that unbounded DOM; paginate/virtualize so work is proportional to what is visible.

---

### §5 — Use content-visibility to lazily render off-screen elements so rendering work stays proportional to the visible viewport; never render off-screen DOM eagerly on every update when it is never near the viewport.

**Simple — right**
```css
/* index.css — only the visible cards' render/layout work is done on each frame */
.dashboard-panel {
  content-visibility: auto;
  contain-intrinsic-size: 480px;
}
```

**Simple — wrong** — violates: "never render off-screen DOM eagerly on every update when it is never near the viewport"
```css
.dashboard-panel {
  /* no content-visibility — every panel, on-screen or not, is laid out on every update */
}
```

Why it fails: without `content-visibility`, the layout engine treats every panel — including the ones far below the fold that the user will never scroll to — as fully renderable on every update and layout pass. Work is proportional to the **total** sheet, not the visible viewport. §5 says gate the off-screen panels with `content-visibility: auto` so rendering/layout cost stays proportional to what is on screen.

**Complex — right**
```tsx
// Quotery insights dashboard — long column of widget panels
function FullReportBoard({ widgets }: { widgets: InsightWidget[] }) {
  return (
    <main className="space-y-6">
      {widgets.map((w) => (
        <section
          key={w.id}
          className="dashboard-panel" // Tailwind + content-visibility (below)
        >
          <WidgetPanel widget={w} />
        </section>
      ))}
    </main>
  )
}
```

```css
/* ui/src/index.css — off-screen panels skipped by the renderer/layout */
.dashboard-panel {
  content-visibility: auto;
  contain-intrinsic-size: 480px; /* placeholder size while off-screen */
}
```

Why it fails (contrast): each `.dashboard-panel` sets `content-visibility: auto` and `contain-intrinsic-size`, so the engine skips render/layout for panels outside the viewport and reserves an estimated 480px so the scrollbar stays stable. A dashboard with 40 widget panels only ever pays for the ~4 on screen — render/layout work is proportional to the viewport, exactly §5.

**Complex — wrong**
```tsx
function FullReportBoard({ widgets }: { widgets: InsightWidget[] }) {
  return (
    <main className="space-y-6">
      {widgets.map((w) => (
        <section key={w.id} className="space-y-2">
          {/* no content-visibility, no intrinsic size — every panel laid out on every update */}
          <WidgetPanel widget={w} />
        </section>
      ))}
    </main>
  )
}
```

Why it fails: with no `content-visibility`, when the scroll offset or any shared state changes the board re-lays-out all 40 panels even if the user is only looking at the top 4. Each keystroke or scroll-based state update pays for the full column. §5 forbids rendering off-screen DOM eagerly on every update. (This is also the exact class of problem `CanvasGrid`'s `GridBackground` — ui/src/features/insights/components/canvas-grid.tsx:17 — would cause if the 360-cell background were always laid out; `content-visibility` on the off-screen half keeps it cheap.)

---

### §6 — Keep event callbacks short so collective work never joins into a blocking long task other interactions wait behind; never do many small synchronous work items in a callback that together form a >50ms blocking long task.

**Simple — right**
```tsx
function onFilter(value: string) {
  setFilter(value)            // one state update, then done — the handler is short
}
```

**Simple — wrong** — violates: "never do many small synchronous work items in a callback that together form a >50ms blocking long task"
```tsx
function onFilter(value: string) {
  const filtered = rows.filter(matches)      // big scan
  setFiltered(filtered)
  updateCounts(filtered)                      // recompute aggregates
  reflowChart(filtered)                       // re-render heavy chart
  persistFilters({ value })                   // sync write
  auditLog.notify(value)                      // more sync work
  // ... many small sync items, added over time, now >50ms together
}
```

Why it fails: individually each line is trivial, but every interaction appends another synchronous step to the same callback. Across sessions the handler accumulates to >50ms of uninterruptible work — the browser cannot yield, so typing, scrolling, and other clicks sit behind this one block (a single long task). §6 says split or defer the non-critical sync work so any one callback stays short and never forms a blocking long task.

**Complex — right**
```tsx
// Quotery filter chip — keep the hot onChange minimal
function FilterChip({ onChange }: { onChange: (v: string) => void }) {
  return <Input onChange={(e) => onChange(e.target.value)} /> // 1 re-render, yields
}

function FilterPanel() {
  const [filter, setFilter] = useState<string>("")
  const query = useQuery(runOptions(filter))

  const commitFilter = useCallback(
    (v: string) => {
      setFilter(v)                                   // critical: update UI, let paint
      requestIdleCallback(() => {
        // defer non-critical derived work past the frame
        queryClient.invalidateQueries({ queryKey: ["filter-history"] })
      })
    },
    [queryClient],
  )

  return <FilterChip onChange={commitFilter} />
}
```

Why it fails (contrast): `commitFilter` does exactly one render-critical update (`setFilter`) and defers the derived history-refresh to an idle callback, so the keystroke yields to paint and other interactions. The right shape is a short handler — update, paint, defer the rest.

**Complex — wrong**
```tsx
function FilterPanel() {
  const [filter, setFilter] = useState<string>("")
  const { data: rows } = useQuery(runOptions(filter))

  const handleChange = async (v: string) => {
    setFilter(v)
    const filtered = rows.filter(r => matches(r, v))   // O(n) scan
    setFilteredRows(filtered)                          // big state write
    setAggTotals(totals(filtered))                     // recompute sums
    applyChartZoom(filtered)                           // nudge the chart component
    await prefetchNearby(filtered)                     // more sync work awaited
    writeAnalytics(v)                                  // analytics push
    // All in one event callback → joins into a single long task.
  }

  return (
    <FilterChip
      onChange={(v) => {
        setFilter(v)              // optimistic local echo
        handleChange(v)           // the whole block above
      }}
    />
  )
}
```

Why it fails: every keystroke now runs a filter scan, aggregate recompute, chart re-render, prefetch, and analytics push as one uninterruptible block. On a large AR/AP run the O(n) scan plus the chart re-render together cross 50ms, and because they all sit in the same event callback the browser never yields — the next keystroke and any other interaction stall behind it. §6 requires splitting these into short callbacks / deferring the non-critical pieces.
