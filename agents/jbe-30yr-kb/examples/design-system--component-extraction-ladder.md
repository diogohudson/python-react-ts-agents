# jbe-30yr examples — design-system.md § component-extraction-ladder

Real project reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/groups/`
- `group-list-page.tsx` — organism: wiring, data fetching, layout, orchestration
- `group-list-table.tsx` — molecule/component: reusable presentation over `ResponsiveTableFrame`
- `group-form-dialog.tsx` / `delete-group-dialog.tsx` — molecules
- `@/shared/ui/{badge,button,dialog}.tsx` — atoms

---

### §1 — Compose UI bottom-up from atomic-primitive to molecule to organism
**Simple — right**
```jsx
// Atom
<Button variant="primary">Save</Button>
// Molecule: atoms grouped into a purpose
<SaveFooter onSave={save} />   // Button + context + spacing
// Organism: molecules combined into a coherent section
<QuoteFormFooter>...</QuoteFormFooter>
```

**Simple — wrong** — violates: "atoms are the smallest functional unit, molecules group atoms into a purpose, and organisms combine molecules into a coherent section"
```jsx
<footer>
  <button className="bg-blue-600 px-4 py-2 ...">Save</button>
  <button className="bg-gray-200 px-4 py-2 ...">Cancel</button>
</footer>
```
Why it fails: the raw `<button>` is an unstyled element stamped inline inside the organism, so the atom (`Button`) and the molecule (`SaveFooter`) layers never exist. Bottom-up composition is skipped; every consumer re-asserts spacing and color by hand instead of stacking built blocks.

**Complex — right**
Real decomposition of the groups feature — the page (organism) composes molecules, which reuse atoms:
```tsx
// organism: src/features/groups/group-list-page.tsx:38-53
return (
  <div className="container mx-auto p-6 max-w-4xl">
    <div className="flex items-center justify-between mb-6">
      <h1 className="text-2xl font-semibold">{t("groups:title", "Groups")}</h1>
      <Button onClick={() => setCreating(true)}>           {/* atom */}
        <Plus className="h-4 w-4 mr-1" />
        {t("groups:new_group", "New Group")}
      </Button>
    </div>
    <GroupListTable groups={groups} onEdit={setEditing} onDelete={setDeleting} />  {/* molecule */}
  </div>
)
```
`group-list-table.tsx` (molecule) then groups atoms — `Badge`, ghost `Button`s — around a `ResponsiveTableFrame` (shared molecule).

**Complex — wrong**
A single flat full-page table with every concern bundled top-to-bottom:
```tsx
export default function GroupListPage() {
  const { data: groups = [], isLoading } = useQuery({ queryKey: ["groups"], queryFn: fetchGroups })
  const [deleting, setDeleting] = useState<GroupSummary | null>(null)
  if (isLoading) return null
  return (
    <div className="container mx-auto p-6 max-w-4xl">
      <table>
        {/* header, rows, edit/delete buttons, permission badge, and the
            delete-dialog state all co-located in one 300-line component */}
      </table>
      {deleting && <Delete ... />}
    </div>
  )
}
```
Why it fails: jumping straight to the organism skips the atom/molecule layers — there is no reusable `GroupListTable` nor a `Badge`/`Button` worth extracting later. §2's "only extract after demonstrated repetition" then has no seam to identify the shared presentation, so the whole page stays monolithic.

---

### §2 — Build the first concrete instance fully in context, extract only after demonstrated repetition
**Simple — right**
```jsx
// v1 — one usage, inline: no component yet
function ClientsPage() {
  return <ResponsiveTableFrame data={clients}>...rows...</ResponsiveTableFrame>
}
// v2 — a second page needs the same rows → now extract
export function EntityTable({ rows, onEdit }) { ... }   // used in >1 place
```

**Simple — wrong** — violates: "only extract a reusable component after you have demonstrated actual repetition, not preemptively"
```jsx
// First and ONLY consumer — premature abstraction
export function EntityTable({ rows, onEdit }) { ... }
export function ClientsPage() {
  return <EntityTable rows={clients} onEdit={edit} />   // the only caller
}
```
Why it fails: `EntityTable` was extracted on speculation — grep finds one consumer. Per §2 and the "When to build vs repeat" rule, a single-use "shared" component is dead weight: it adds an indirection layer, an API to stabilize, and a name to review for behavior that exists once.

**Complex — wrong**
The groups feature demonstrates the correct path — extract only the layer that actually repeats. A wrong version extracts the data-fetching too:
```tsx
// Wrong: the table (presentation, repeats) is folded together with the query (per-page wiring)
export function useEntityTable<T>(queryKey: string, fetcher: () => Promise<T[]>) {
  const { data = [], isLoading } = useQuery({ queryKey: [queryKey], queryFn: fetcher })
  return { rows: data, isLoading }  // now the "reusable" component owns fetching + tag + layout
}
```
Why it fails: `data fetching` is instance-specific (each page keys its own query, invalidates its own mutations), so extracting it preemptively into the reusable unit mixes the shared presentation (the table markup) with the per-page orchestration — exactly the seam §3 says must stay separate until real repetition (the table across pages) is demonstrated. The real code at `group-list-page.tsx:16-19` fetches in the page and hands plain `GroupSummary[]` to the presentation-only `GroupListTable`.

---

### §3 — Extract only the shared layer; keep instance-specific pieces (columns, data fetching, layout) separate
**Simple — right**
```jsx
// shared presentation — reusable
<EntityTable rows={groups} />
// instance-specific — page-level
const { data } = useQuery({ queryKey: ["groups"], queryFn: fetchGroups })
```

**Simple — wrong** — violates: "keeping instance-specific pieces (column definitions, data fetching, page layout) in separate files from the reusable presentation"
```jsx
// Reusable table, but columns + fetch baked in
<EntityTable type="groups" columns={["name", "type", "permissions"]} />
// → every page re-declares the schema inside the "shared" component
```
Why it fails: `columns` is per-consuer data — the whole point is that `EntityTable` renders it, not that callers restate it. When column definitions live inside the reusable unit, adding a column for one page ripples through the shared API and the "shared layer" stops being actual sharing.

**Complex — right**
The real groups code keeps columns, fetching, and layout in the page/organism while the table is a dumb presentation:
```tsx
// src/features/groups/group-list-table.tsx:14-19 — reusable layer: props in, markup out
interface Props { groups: GroupSummary[]; onEdit: (g: GroupSummary) => void; onDelete: (g: GroupSummary) => void }
export function GroupListTable({ groups, onEdit, onDelete }: Props) {
  return <ResponsiveTableFrame ariaLabel={/*...*/} data={groups}> ... </ResponsiveTableFrame>
}
// src/features/groups/group-list-page.tsx:16-23 — instance-specific: query (fetch), state, delete mutation
const { data: groups = [], isLoading } = useQuery({ queryKey: ["groups"], queryFn: fetchGroups })
const deleteMutation = useMutation({ mutationFn: (id) => deleteGroup(id), onSuccess: () => queryClient.invalidateQueries({ queryKey: ["groups"] }) })
```
The table never queries; the page never renders a row.

**Complex — wrong**
Folding the fetch into the table (as above) or folding page layout into it:
```tsx
// group-list-table.tsx — now also owns the page container + spacing (page layout)
export function GroupListTable({ groups, onEdit, onDelete }: Props) {
  return (
    <div className="container mx-auto p-6 max-w-4xl">  {/* page layout leaked into the reusable part */}
      <ResponsiveTableFrame data={groups}>...</ResponsiveTableFrame>
    </div>
  )
}
```
Why it fails: `container mx-auto p-6 max-w-4xl` is `group-list-page.tsx:39`'s page padding — layout. Baking it into `GroupListTable` forces every page that renders the table to inherit that exact width/title header, coupling the reusable presentation to one page's chrome (violates §1 organism layering) and making the table unusable inside an arbitrary narrower shell.

---

### §4 — Each component is a single concept with a single responsibility
**Simple — right**
```jsx
// one job: render a label surface
export function Badge({ children, variant }) { ... }
```

**Simple — wrong** — violates: "Treat each component as a single concept with a single responsibility so it stays reusable, testable, and consistent"
```jsx
// one component doing: loading + grouping + layout
export function Content({ isLoading, isGrouped, layout }) {
  if (isLoading) return <Spinner />
  if (isGrouped) return <GroupedRows />
  return <ColumnLayout />
}
```
Why it fails: three unrelated concepts (async state, data grouping, layout) share one entry point, so each call site gets tangled props and behavior is untestable in isolation — §4's own detection greps for `isLoading|isGrouped|layout` colliding in a `function / return (`.

**Complex — right**
One concept per file in the groups feature:
- `GroupListPage` — orchestrates query/mutation/dialog state (organism) — `group-list-page.tsx:13-19`
- `GroupListTable` — renders rows (presentation) — `group-list-table.tsx:14`
- `DeleteGroupDialog` — owns its exit animation + confirm/cancel, nothing else — `delete-group-dialog.tsx:24-31`
- Load state handled by the page (`if (isLoading) return null`, `group-list-page.tsx:36`), never by the table.

**Complex — wrong**
A single `GroupManagement` component absorbing dialog + table + query + layout:
```tsx
export default function GroupManagement() {
  const { data: groups = [], isLoading } = useQuery({ ... })
  const [deleting, setDeleting] = useState<GroupSummary | null>(null)
  const [open, setOpen] = useState(false)          // dialog animation state
  const requestClose = useCallback(() => { ... }, [])   // dialog exit logic
  return (
    <div className="container ...">                  // layout
      <table>...rows + badges + ghost buttons...</table>   // presentation
      <Dialog open={open} onOpenChange={...}>...</Dialog>  // composition
    </div>
  )
}
```
Why it fails: query orchestration, table presentation, and dialog exit animation all own the same state in one component — the three responsibilities have no revisit surface, cannot be unit-tested independently, and any change to the dialog touches the table and the query. §4's single-responsibility rule is why the real code keeps `DeleteGroupDialog`'s animation-close in its own file (delete-group-dialog.tsx:24-31) that the page can mount conditionally.

---

### §5 — Iterate the abstraction ladder against real content
**Simple — right**
```jsx
// page loads real content → a section repeats → promote it
function InvoicesPage() {
  return <>
    <InvoiceTable data={invoices} />
    <InvoiceTotals rows={invoices} />
  </>
}
// after the second page shows the same totals, lift them into a molecule
```

**Simple — wrong** — violates: "when a page fails, loop back and refine the molecules, organisms, and templates rather than designing atoms in isolation"
```jsx
// redesign atoms in a vacuum; page still broken
function Badge({ variant }) { /* churned labels/colors, no page re-checks */ }
```
Why it fails: polishing atoms without re-rendering the organism leaves the actual defect (e.g. the table overflowing, the molecule ignoring its parent's layout) untouched — tuning primitives in isolation never exercises the layer where the page fails.

**Complex — right**
The groups pages validated the shared presentation against real content and looped back: the exit-animation bug surfaced only when the page mounted the dialog conditionally (`{deleting && <DeleteGroupDialog/>}`), so `DeleteGroupDialog` was refined — it now keeps `open` internal, plays the exit, then calls `onClose` after a 500ms timeout — rather than redesigning `Button` in isolation (`delete-group-dialog.tsx:17-31`). The fix landed in the molecule that actually failed against page content.

**Complex — wrong**
Fixing a molecule failure by churning the atom instead of the molecule:
```tsx
// page fails because the table's delete-dialog exit never plays (unmount kills animation)
// "fix": rework the shared Button / Badge tokens across the whole app
//   → changes atoms nowhere near the failure, and the dialog still unmounts instantly
```
Why it fails: the failure is compositional — the *molecule's* lifecycle (page unmount → `open` prop) fights the exit animation. Iterating atoms changes colors/padding, not the unmount path, so the real defect persists; §5 says refine the molecule/organism layer where the page fails, which is exactly why the real fix (`delete-group-dialog.tsx:24-25,30`) introduced internal animation state in the molecule rather than touching low-level primitives.
