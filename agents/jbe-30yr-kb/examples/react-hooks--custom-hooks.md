# jbe-30yr examples — react-hooks.md § custom-hooks

Source section: "Custom Hooks: Reusing Stateful Logic" (5 rules). Real project stack: React 19, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI. Complex examples are grounded in the quotery.io `ui/` codebase.

### §1 — Name custom Hooks starting with `use` followed by a capital letter, and give the `use` prefix only to functions that call Hooks.

**Simple — right**
```tsx
// Calls useState → correctly named with the use prefix and a capital letter after it
export function useToggle(initial = false) {
  const [visible, setVisible] = useState(initial)
  return { visible, toggle: () => setVisible((v) => !v) }
}
```

**Simple — wrong** — violates: "give the `use` prefix only to functions that call Hooks"
```tsx
// No Hook is called, but it is named "useStyled" → lies to the reader and disables linting
export function useLoginStatus() {
  return window.localStorage.getItem("login") === "yes"
}
// And conversely:
export function loginToken() {
  const [token, setToken] = useState("") // calls a Hook but has no use prefix
  return token
}
```

Why it fails: React and eslint-plugin-react-hooks infer a function is a Hook purely from the `use`-prefix + capital-letter convention. A hook-less helper wearing the `use` prefix leads the linter to treat its body with rules-of-hooks expectations (top-level, no-conditions) and misleads readers into thinking it holds state; a stateful function *without* the prefix is the harder kind — React refuses to reconcile `useState` called from a non-component scope, and the lint rule that a function calling Hooks must be a component/custom-Hook fires. Both directions break the convention named in §1.

**Complex — right**
```tsx
// ui/src/app/providers/use-auth.ts:4 — hook-less? No: calls useContext
import { useContext } from "react"
import { AuthContext } from "./auth-provider"

export function useAuth() {
  const context = useContext(AuthContext)
  if (context === undefined)
    throw new Error("useAuth must be used within an AuthProvider")
  return context
}
```

**Complex — wrong**
```tsx
// This helper calls NO Hook but is named use-* — a false positive for rules-of-hooks
export function useCurrencySymbol() {
  return "R$" // no useState/useEffect/useMemo — the prefix is a lie
}

// And the mirror: a pure formatter that reads no state, so it must NOT be use-*
export function formatQuoteNumber(n: number, cents: boolean) {
  const [divisor] = useState(cents ? 100 : 1) // useState in a non-use function → React error
  return (n / divisor).toFixed(2)
}
```

Why it fails: `useCurrencySymbol` carries the `use` prefix yet calls no Hook — the rules-of-hooks linter now expects Hook discipline that a pure look-up doesn't have, so a later edit adding a conditional branch inside it is silently accepted; worse, it reads as state-bearing to every caller. `formatQuoteNumber` calls `useState` from a plain function — React detects the non-component scope and throws "Rendered more hooks than during the previous render" / Refused, because state simply does not exist outside of a component or a `use`-prefixed custom Hook. Section §1 draws the line on the prefix as the machine-readable signal.

---

### §2 — Treat each custom Hook call as owning independent state; sharing a hook never shares its state between callers.

**Simple — right**
```tsx
// Every component that calls useCounter gets ITS OWN count
function ProductCard() {
  const { count, inc } = useCounter() // own state
  return <button onClick={inc}>{count}</button>
}
function SettingsTab() {
  const { count, inc } = useCounter() // independent state, starts at 0 again
  return <button onClick={inc}>{count}</button>
}
```

**Simple — wrong** — violates: "sharing a hook never shares its state between callers"
```tsx
// Author assumes a module-level shared object makes the two cards sync — it does not
let sharedCount = 0
export function useSharedCounter() {
  const [count, setCount] = useState(sharedCount)
  return { count, inc: () => { sharedCount += 1; setCount(sharedCount) } }
}
```

Why it fails: each call to `useSharedCounter` runs `useState` in its own component instance, so each caller's `count` state is a separate slot in that component's hook array. Mutating the module-level `sharedCount` side-channel then calling its own setter makes the two cards diverge — card A increments its copy, card B never re-renders on A's mutation — and the module global is now a shared-mutable foot-gun across renders. §2 states the contract directly: independence is the default, and no shared state emerges from merely calling the same Hook twice.

**Complex — right**
```tsx
// ui/src/features/quotes/hooks/use-discount-manager.ts:88 — one hook, per-invocation state
// Used independently by the quote-detail view; each open quote owns its debounce timers
// and target-margin state (lines 151-157). No module-level state is shared.
export function useDiscountManager(input: UseDiscountManagerInput): UseDiscountManagerOutput {
  const { quoteId, lines, maxDiscountPct, minMarginPct, isAdminOrManager } = input
  const [targetMargin, setTargetMarginRaw] = useState<number | null>(null)
  const [debouncedDiscount, setDebouncedDiscount] = useState<number | null>(null)
  const discountTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  // ... per-call derived values via useMemo, all keyed off this call's `input.lines`
  return { targetMargin, /* ... */ }
}
```

**Complex — wrong**
```tsx
// A "shared in-flight indicators" hook that stores flags in a module map.
// Two list screens call it "sharing" the same debounce; the author expects
// one fetch spinner to drive both.
const inflight = new Map<string, boolean>()
export function useDebouncedFetch(key: string) {
  const [fetching, setFetching] = useState(inflight.get(key) ?? false)
  const start = () => {
    inflight.set(key, true)
    setFetching(true)
    setTimeout(() => {
      inflight.set(key, false)
      setFetching(false)
    }, 300)
  }
  return { fetching, start }
}
```

Why it fails: two callers (e.g. the Quotes list and the Bills list, both calling `useDebouncedFetch("list")`) each allocate their own `fetching` state via `useState` — but they READ and WRITE the shared `inflight` map. The list that starts its fetch flips the map, and the second list re-renders only if it happens to be reading its own copy at that moment; more importantly the map is never a render dependency, so nothing tells the sibling to re-render, and one screen's spinner goes stale while the other's is correct. That is exactly the "sharing a hook shares state" fallacy §2 rejects: state lives where the Hook is *called*, once per caller, never on a module that the Hook touches.

---

### §3 — Call only Hooks at the top level of the custom Hook body, and keep the Hook's code pure like a component body.

**Simple — right**
```tsx
export function useGeoLabel(country: string) {
  const [label, setLabel] = useState(`Country: ${country}`) // top level, always called
  return label
}
```

**Simple — wrong** — violates: "Call only Hooks at the top level of the custom Hook body"
```tsx
export function useGeoLabel(country: string) {
  if (country === "BR") {
    const [local, setLocal] = useState("Brazil") // Hook in a branch — illegal
  }
  const [label] = useState(country) // call count diverges between renders
  return label
}
```

Why it fails: the `if (country === "BR")` branch runs `useState` only on renders where the country is "BR", and every render must produce the same Hook call order. On a render where `country` flips to something else, the branch's `useState` is skipped, the Hook array order shifts, `label`'s state slot moves, and React throws "Rendered fewer hooks than during the previous render" — corrupting state for the whole component. §3 requires the Hook body to be a pure, top-level sequence with no conditional calls, identical for identical inputs.

**Complex — right**
```tsx
// ui/src/features/ap/hooks/use-bill-form.ts:53 — top-level Hooks, unconditional,
// then derived logic. State setters and KeyHooks are all declared up front.
export function useBillForm(existingBill, opts) {
  const counterRef = useRef(0)                       // top level
  const { t } = useTranslation("ap")
  const navigate = useNavigate()
  const createMutation = useCreateBillMutation()     // TanStack Query — top level
  const updateMutation = useUpdateBillMutation()
  const submitMutation = useSubmitBillMutation()
  const [supplier, setSupplier] = useState<Supplier | null>(null) // top level
  const [amount, setAmount] = useState(existingBill?.amount ?? "")
  // ... all useState* calls declared unconditionally before any branching logic
  const isEdit = Boolean(existingBill)               // derived, not a branch on Hooks
  return { supplier, amount, handleSubmit, /* ... */ }
}
```

**Complex — wrong**
```tsx
// Same Bill form, but routed through a helper that returns a Query hook on condition
function billSelectors(isEditing: boolean) {
  if (isEditing) return useBill(existingId)     // conditional Hook inside a plain fn → refuses to reconcile
  return useBillsDraft()                        // second Hook — call count differs per branch
}

export function useBillForm(existingBill) {
  const draft = billSelectors(Boolean(existingBill)) // Hook buried in a non-Hook helper + a branch
  const createMutation = useCreateBillMutation()
  return { draft, createMutation }
}
```

Why it fails: `billSelectors` is a plain function (no `use` prefix) that internally calls `useBill` or `useBillsDraft` — React refuses to reconcile Hooks invoked from a non-component scope, throwing on the first call — and even if the helper were `use`-prefixed, the `if (isEditing)` branch still makes the call count differ between renders. The fix that matches §3 is to lift every Hook into the `useBillForm` body unconditionally (as the real file does at `use-bill-form.ts:61-77`), keeping the custom Hook's body a top-level pure sequence and deferring any branching to derived values produced *after* all Hook calls.

---

### §4 — Extract an Effect into a custom Hook when it synchronizes with an external system, so intent and data flow are explicit.

**Simple — right**
```tsx
export function useDocumentTitle(title: string) {
  useEffect(() => {
    document.title = title                      // external system sync, reusable
  }, [title])
}
// Any page: useDocumentTitle("Quotes")
```

**Simple — wrong** — violates: "Leaving one-off external-system Effects inline and duplicating them across components"
```tsx
function QuotesPage() {
  useEffect(() => { document.title = "Quotes" }, [])
  return <QuoteTable />
}
function BillsPage() {
  useEffect(() => { document.title = "Bills" }, []) // repeated, scattered
  return <BillTable />
}
```

Why it fails: the title-sync contract is duplicated in every page that needs it, so intent ("this page owns the browser tab title") is implicit and drift-prone — one page forgets the Effect, another uses a different lifecycle, and the external-system touchpoints are scattered rather than one named, testable unit. §4 says an Effect that talks to an external system should be a named custom Hook so the synchronization point and its data flow are explicit and shareable.

**Complex — right**
```tsx
// ui/src/features/insights/hooks/use-waiting-message.ts — an Effect extracted as a
// named hook that syncs to an external "waiting" indicator, reused across AI screens.
export function useWaitingMessage(canProceed: boolean, waitingText: string) {
  const { setStatus } = useAiConversation()          // external system (conversation store)
  useEffect(() => {
    if (canProceed) return
    setStatus({ mode: "waiting", text: waitingText }) // sync out to the external system
    return () => setStatus({ mode: "idle" })          // cleanup on change/unmount
  }, [canProceed, waitingText, setStatus])
  return null
}
```

**Complex — wrong**
```tsx
// Inline, duplicated external-system Effects across three AI screens
export function SchemaAssistant() {
  const { setStatus } = useAiConversation()
  useEffect(() => { if (!blocked) setStatus({ mode: "waiting", text: t("schema.waiting") }) }, [blocked, t])
  return <... />
}
export function ProductAssistant() {
  const { setStatus } = useAiConversation()
  useEffect(() => { if (!blocked) setStatus({ mode: "waiting", text: t("product.waiting") }) }, [blocked, t])
  return <... />
}
```

Why it fails: the waiting-indicator synchronization with the conversation store is copy-pasted into every assistant screen, so the external-system touchpoint (the `setStatus` protocol) has no single owner — changing the protocol means editing every screen, the `t()`/`blocked` dependency wiring can drift between copies, and the contract is implicit rather than a named Hook. §4 prescribes extracting it to `useWaitingMessage`, which centralizes the Effect, its deps, and its cleanup in one explicit place the same way the real codebase does.

---

### §5 — Start Effects by using the React API directly rather than inventing lifecycle hooks like useMount or useEffectOnce.

**Simple — right**
```tsx
// Use the built-in Effect directly; the dependency array IS the visible contract
export function useLatestValue(value: string) {
  useEffect(() => {
    sendAnalytics(value)            // runs when value changes, exactly once per change
  }, [value])
  return value
}
```

**Simple — wrong** — violates: "inventing lifecycle hooks like useMount or useEffectOnce"
```tsx
export function useEffectOnce(fn: () => void) {
  const ran = useRef(false)
  useEffect(() => {
    if (ran.current) return
    ran.current = true
    fn()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []) // empty deps hides the real dependency contract
}
```

Why it fails: a `useEffectOnce`-style wrapper hides which values the Effect actually reads behind an empty `[]` dependency array, so the exhaustive-deps contract that the dependency array is meant to expose is buried. The moment the Effect body reads a prop or state that a direct `useEffect(deps)` would list, this wrapper swallows it — stale reads and missed re-runs become silent, and the linter is disabled to keep it that way. §5 says to use the React API (`useEffect` with the real dep array) directly, not a lifecycle abstraction that obscures synchronization intent.

**Complex — right**
```tsx
// ui/src/features/ap/hooks/use-bill-form.ts:82-103 — two plain useEffect calls with explicit
// dep arrays, NOT a useMount/useEffectOnce helper: pre-fill supplier and allocations when an
// existing bill is loaded, each Effect lists exactly the reactive values it reads.
useEffect(() => {
  if (existingBill?.supplier_name) {
    setSupplier({ id: existingBill.supplier_id, name: existingBill.supplier_name } as Supplier)
  }
}, [existingBill?.supplier_id, existingBill?.supplier_name])

useEffect(() => {
  if (existingBill?.allocations?.length) {
    setAllocations(existingBill.allocations.map((a) => ({ key: nextKey(), /* ... */ })))
  }
}, [existingBill?.allocations])
```

**Complex — wrong**
```tsx
// With an invented useMount helper the same pre-fill becomes opaque and dependency-blind
export function useMount(fn: () => void, onUnmount?: () => void) {
  const fnRef = useRef(fn)
  fnRef.current = fn
  useEffect(() => {
    fnRef.current()
    return onUnmount
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])
}

export function useBillForm(existingBill) {
  const counterRef = useRef(0)
  useMount(() => {
    if (existingBill?.supplier_name)
      setSupplier({ id: existingBill.supplier_id, name: existingBill.supplier_name } as Supplier)
    // reads existingBill — but the dep array is [] forever, so edits never refill
  })
}
```

Why it fails: `useMount` runs the callback once with `[]` deps no matter what the callback reads. The supplier pre-fill reads `existingBill` (a prop), but the Effect never re-runs when `existingBill` changes, so navigating from bill A to bill B in the same mounted form leaves A's supplier — a silent stale-read bug the dependency array would have exposed. The real `use-bill-form.ts` code instead lists `existingBill?.supplier_id` / `existingBill?.supplier_name` directly (lines 89, 103), which is the React-idiomatic fix §5 demands: use the Effect directly with an explicit, honest dependency array.
