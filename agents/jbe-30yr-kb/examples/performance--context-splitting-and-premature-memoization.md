# jbe-30yr examples — performance.md § context-splitting-and-premature-memoization

Covers performance.md §1-3. All Complex examples are grounded in real quotery.io code where noted.

### §1 — Split context providers by fate — data that changes often vs data that is static — so consumers re-render only on their slice changing; never put frequently-updated state in one provider so every consumer re-renders on any unrelated change.

**Simple — right**
```tsx
// Two providers, each owns one fate.
const LocaleContext = createContext<{ locale: string }>({ locale: "en" });
const LiveDataContext = createContext<{ balance: number }>({ balance: 0 });

function App() {
  return (
    <LocaleContext.Provider value={{ locale: "en" }}>
      <LiveDataContext.Provider value={{ balance: useBalance() }}>
        <Header />          // reads LocaleContext only, never re-renders on balance ticks
        <AccountSummary />  // reads LiveDataContext only
      </LiveDataContext.Provider>
    </LocaleContext.Provider>
  );
}
```

**Simple — wrong** — violates: "never put frequently-updated state in one provider so every consumer re-renders on any unrelated change."
```tsx
const AppContext = createContext<{ locale: string; balance: number }>(...);

function App() {
  const balance = useBalance(); // ticks every few seconds
  return (
    <AppContext.Provider value={{ locale: "en", balance }}>
      <Header />          // needs only `locale` — still re-renders every balance tick
      <AccountSummary />
    </AppContext.Provider>
  );
}
```
Why it fails: `balance` and `locale` have opposite fates — one changes often, the other never. In a single provider, a balance tick produces a new context `value` object; every `useContext(AppContext)` consumer re-renders, including `<Header />` which only reads the static `locale`. The frequent-updater drags the whole subtree down with it on unrelated changes, exactly what §1 forbids.

**Complex — right**
Real code: `ui/src/features/quotes/components/bulk-selection-context.tsx` (`BulkSelectionProvider`) is a textbook fate-split. Selection changes often; the provider hands rows a *stable* `isSelected`/`toggle` (empty-deps `useCallback`, backed by `selectedIdsRef`) so `SortableLineRow` (wrapped in `React.memo`) does not re-render when *other* rows change selection. Only `BulkActionBar` reads `selectedIds`/`count`, which live together on the memoized `value`.
```tsx
// ui/src/features/quotes/components/bulk-selection-context.tsx (abridged)
const selectedIdsRef = useRef(selectedIds);
selectedIdsRef.current = selectedIds; // ref always points at the live set

const isSelected = useCallback((id: string) => selectedIdsRef.current.has(id), []); // stable
const toggle = useCallback((id: string) => { /* setSelectedIds via updater */ }, []); // stable

const value = useMemo<BulkSelectionValue>(
  () => ({ selectedIds, count: selectedIds.size, isSelected, toggle, ··· }),
  [selectedIds, isSelected, toggle, ···],
);
```
Key: frequently-changing data (`selectedIds`) and the *per-row read path* (`isSelected`/`toggle`) are separated by fate — the hot slice (the long table of rows) depends only on stable references, so a checkmark flip reconciles just the affected row, not the whole provider subtree.

**Complex — wrong**
```tsx
<SelectionContext.Provider value={{ selectedIds, toggle, isSelected }}>
  <QuoteItemsTable />  // every line row does useSelection() and gets a fresh `value` every toggle
</SelectionContext.Provider>
```
Why it fails: the whole frequently-changing `selectedIds` set is pushed to every row consumer un-split. Each selection change re-renders the entire table's rows — the exact N×-reconciliation cost `bulk-selection-context.tsx:38` exists to avoid. It couples a fast-moving slice to every consumer regardless of what each actually reads.

### §2 — Measure and confirm a re-render or memoization cost before applying useMemo/memo/useCallback to a hot path; never add memoization speculatively everywhere without profiling, trading complexity for no measured gain.

**Simple — right**
```tsx
// Verified slow in the profiler (e.g. summing 2,000 line items each render),
// so the memoization is earned.
const total = useMemo(() => sum(lines), [lines]);
```
**Simple — wrong** — violates: "never add memoization speculatively everywhere without profiling, trading complexity for no measured gain."
```tsx
// Every callback, every derived value wrapped on spec — zero profiler runs.
const x = useMemo(() => a + b, [a, b]);       // trivial — memo adds overhead, not savings
const handleClick = useCallback(() => doThing(x), [x]); // pure speculation
const Panel = memo(PlainPanel);               // no measured re-render to justify it
```
Why it fails: none of these were confirmed expensive by profiling. `useMemo`/`useCallback`/`memo` each add a stored deps array + identity check on every render; a trivial computation or a component that never re-renders is strictly *slower* behind memoization than without it. §2 requires a measured cost target first — memoizing without proof is complexity paid for zero gain.

**Complex — right**
Real code: `ui/src/features/quotes/components/discount-manager.tsx:223` — `initialDiscount` is memoized because it is a real hot-path cost: a weighted-sum loop over every quote `line` (`l.quantity * l.unitPrice`, `l.discountPct`) executed on every render of the discount manager. The `[lines]` dep is precisely the input; re-render without a `lines` change recomputes nothing.
```tsx
// ui/src/features/quotes/components/discount-manager.tsx:223
const initialDiscount = useMemo(() => {
  let weightedSum = 0, totalRev = 0;
  for (const l of lines) {
    const rev = l.quantity * l.unitPrice;
    weightedSum += l.discountPct * rev;
    totalRev += rev;
  }
  return totalRev > 0 ? weightedSum / totalRev : 0;
}, [lines]);
```
Justified: iterating every line is O(n) work on a render-heavy component; the memoization removes it between `lines` changes. Real `ui/src/features/quotes/components/MobileLineCard.tsx:687` (`memo(MobileLineCardImpl)`) is likewise earned — documented against a parent that keeps callbacks referentially stable.

**Complex — wrong**
```tsx
const item = useMemo(() => ({ ...quote, cached: computeStuff(quote) }), [quote]);
const onSave = useCallback(() => saveQuote(item), [item]);
const LineRow = memo(Row); // wrapped speculatively, never profiled
```
Why it fails: `item`'s object identity is only stable if `quote` is a stable reference — otherwise the `useMemo` returns a fresh object each render, `onSave` re-created, and `memo(Row)`'s shallow compare bails out immediately. The memoization is simultaneously speculative (§2: no profiler run showed the cost) AND ineffective, because the memoized dependencies turn over every render. This is the premature-memoization trap: added complexity, no measured gain, and the bailed-out memo hid the real cost rather than reducing it.

### §3 — Fix the root inefficiency (state placement, context split) before layering memoization to paper over the symptom; never wrap components in memo() to hide a state-placed-too-high design rather than moving the state down.

**Simple — right**
```tsx
function Row() { return <Cell>{value}</Cell>; } // no memo — not needed

function Parent() {
  const [count, setCount] = useState(0);
  return <Row />; // state stays local; Row does not re-render on count change
}
```
**Simple — wrong** — violates: "never wrap components in memo() to hide a state-placed-too-high design rather than moving the state down."
```tsx
function Row() { return <Cell>{value}</Cell>; }

function Parent() {
  const [count, setCount] = useState(0); // state placed too high
  return <Child onCount={() => setCount(count + 1)}>{totalRows}</Child>; // Child re-renders every count
}
// Patch 1 (symptom): memo(
function Row() { return <Cell>{value}</Cell>; }
const Row = memo(Row); // masks the problem instead of moving state down
```
Why it fails: wrapping `Row` in `memo()` papers over the fact that the counter state lives far too high, forcing every descendant to reconcile on each tick. The memo is a per-consumer band-aid that must be re-applied (and re-verified) at every new consumer; the root defect — state placement — is untouched. §3 says move the state down to where it is actually consumed, which removes the need for the memo altogether.

**Complex — right**
Real-shaped: fix the root (state placement) rather than memoizing. The per-line editable draft is moved into the row component that owns the interaction, so a keystroke re-renders only that row in isolation — exactly the ownership contract `MobileLineCard.tsx:687` documents (the memo works only because the parent keeps callbacks/references stable; the durable fix is that ownership split, not more `memo()`).
```tsx
// Root fix: drafts live in the Row that owns the edit, not hoisted to the list.
function LineRow({ line }: { line: QuoteLine }) {
  const [draft, setDraft] = useState(line.unitPrice); // state placed down here
  return <PriceInput value={draft} onChange={(v) => setDraft(v)} />;
}

function QuoteItemsList({ lines }: { lines: QuoteLine[] }) {
  // No drafts, no memo needed: list state is only the stable `lines` slice.
  return lines.map((l) => <LineRow key={l.id} line={l} />);
}
```
This removes the requirement for `memo(LineRow)` entirely — the high-placed state that made every sibling re-render is gone, so there is no reconciliation to paper over.

**Complex — wrong**
Real-shaped: `MobileLineCard`'s own docs (`ui/src/features/quotes/components/MobileLineCard.tsx:687`) state the memo is only valid *because the parent keeps callbacks/`existingSkus` referentially stable*. If the parent instead hoisted per-line editable state (e.g. an inline `draftDiscount`) to the list level and re-created callbacks each render, patching the symptom would look like this — wrapping more rows in `memo()`:
```tsx
// Symptoms everywhere — state dragged to the top, memoized rows to cope.
const [drafts, setDrafts] = useState<Record<string, number>>({}); // too high
const LineRow = memo(Row);
const EditCell = memo(Cell);
const MobileLineCard = memo(MobileLineCardImpl);
```
Why it fails: every new bit of high-placed state multiplies the memo surface — `memo(Row)`, `memo(Cell)`, `memo(MobileLineCard)` all become load-bearing, each inheriting the memoization-contract fragility that `MobileLineCard.tsx:687`'s comment explicitly warns about. The root inefficiency is the state placement, and memoization only hides it with shallow-compare contracts that silently degrade when any parent reference turns over. The correct fix per §3 is to move `drafts` down to the row component that owns the interaction, so the rows re-render in isolation and the memos are unnecessary.

---

Note: real quotery.io is already on the *right* side of these rules — `bulk-selection-context.tsx` (fate-split, §1/§2), discount-manager's `initialDiscount` (measured expensive, §2), and `MobileLineCard = memo(MobileLineCardImpl)` (documented parent contract, §2/§3). The "wrong" Complex blocks above are the anti-patterns these real files were written to avoid.
