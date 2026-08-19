# jbe-30yr examples — react-hooks.md § react-19-action-hooks

Rules 1–9 of "React 19: useTransition, useOptimistic, useActionState, useEffectEvent". Stack: React 19.2 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5 / zod 4 / react-hook-form / i18next / Radix UI — mirroring quotery.io's `ui/` conventions (`@/shared/ui/*`, `useZodForm`, feature-colocated `hooks`, i18next `useTranslation`).

### §1 — Mark non-urgent state updates — large list renders, navigation, tabs — as Transitions with startTransition so they stay interruptible and non-blocking.

**Simple — right**
```tsx
import { startTransition, useState } from "react"

export function Tabs() {
  const [tab, setTab] = useState("billing")
  const [rows, setRows] = useState<Row[]>([])

  function selectTab(next: "billing" | "history") {
    // Heavy work is marked non-urgent; the click stays responsive.
    startTransition(() => {
      setTab(next)
      setRows(buildAuditRows(next)) // builds thousands of rows
    })
  }

  return <TabButtons value={tab} onChange={selectTab} />
}
```

**Simple — wrong** — violates: "Mark non-urgent state updates ... as Transitions"
```tsx
import { useState } from "react"

export function Tabs() {
  const [tab, setTab] = useState("billing")
  const [rows, setRows] = useState<Row[]>([])

  function selectTab(next: "billing" | "history") {
    // Urgent handler performs the expensive build synchronously → UI freezes.
    setTab(next)
    setRows(buildAuditRows(next))
  }
}
```

Why it fails: `setTab` and `setRows` run in the urgent path, so React blocks the main thread to render thousands of table rows before it can process further input; the user sees a hard freeze on every tab switch instead of an interruptible, low-priority render.

**Complex — right**
```tsx
// ui/src/features/audits/components/audit-tabs.tsx  (project Tabs + Quotery list conventions)
import { startTransition, useMemo, useState } from "react"
import { useTranslation } from "react-i18next"
import { Tabs, TabsList, TabsTrigger } from "@/shared/ui/tabs"
import { useAuditRowsQuery } from "../hooks"
import { AuditTable } from "./audit-table"

type TabKey = "billing" | "payments" | "disputes"

export function AuditTabs() {
  const { t } = useTranslation()
  const [tab, setTab] = useState<TabKey>("billing")
  const { data } = useAuditRowsQuery(tab) // TanStack Query 5, cached per tab

  // 40k+ rows rendered from a server payload — model it as a Transition.
  const rows = useMemo(() => sortRows(data ?? []), [data])

  function selectTab(next: TabKey) {
    startTransition(() => setTab(next)) // non-urgent tab switch stays interruptible
  }

  return (
    <Tabs value={tab} onValueChange={selectTab} aria-label={t("audits.tabs.label")}>
      <TabsList>
        {(["billing", "payments", "disputes"] as const).map((k) => (
          <TabsTrigger key={k} value={k}>
            {t(`audits.tabs.${k}`)}
          </TabsTrigger>
        ))}
      </TabsList>
      {tab === "billing" && <AuditTable rows={rows} />}
    </Tabs>
  )
}
```

**Complex — wrong**
```tsx
// ui/src/features/audits/components/audit-tabs.tsx  (same screen, no Transition)
import { useMemo, useState } from "react"
import { useTranslation } from "react-i18next"
import { Tabs, TabsList, TabsTrigger } from "@/shared/ui/tabs"
import { useAuditRowsQuery } from "../hooks"
import { AuditTable } from "./audit-table"

type TabKey = "billing" | "payments" | "disputes"

export function AuditTabs() {
  const { t } = useTranslation()
  const [tab, setTab] = useState<TabKey>("billing")
  const { data } = useAuditRowsQuery(tab)

  const rows = useMemo(() => sortRows(data ?? []), [data])

  function selectTab(next: TabKey) {
    setTab(next) // heavy render path runs as an URGENT update
  }

  return (
    <Tabs
      value={tab}
      onValueChange={(k) => selectTab(k as TabKey)}
      aria-label={t("audits.tabs.label")}
    >
      <TabsList>
        {(["billing", "payments", "disputes"] as const).map((k) => (
          <TabsTrigger key={k} value={k}>
            {t(`audits.tabs.${k}`)}
          </TabsTrigger>
        ))}
      </TabsList>
      {tab === "billing" && <AuditTable rows={rows} />}
    </Tabs>
  )
}
```

Why it fails: `setTab` is dispatched directly from the Radix `onValueChange` handler, so the 40k-row reconciled table becomes a blocking synchronous render; the tab switch and any in-flight animation/stale-table paint stall the main thread, whereas wrapping the state change in `startTransition` would keep the update interruptible.

### §2 — Wrap only the state-changing code inside startTransition, since Transitions interrupt and can be superseded by other updates.

**Simple — right**
```tsx
import { startTransition, useState } from "react"

export function Search() {
  const [query, setQuery] = useState("")
  const [results, setResults] = useState<Item[]>([])

  async function onSearch(e: React.FormEvent) {
    const term = e.currentTarget.value
    setQuery(term)                       // urgent: update the input box immediately
    const res = await search(term)       // async work runs OUTSIDE the Transition
    startTransition(() => setResults(res)) // only the state change is transitioned
  }

  return <input value={query} onChange={onSearch} />
}
```

**Simple — wrong** — violates: "Wrap only the state-changing code inside startTransition"
```tsx
import { startTransition, useState } from "react"

export function Search() {
  const [query, setQuery] = useState("")
  const [results, setResults] = useState<Item[]>([])

  function onSearch(e: React.FormEvent) {
    const term = e.currentTarget.value
    startTransition(async () => {
      setQuery(term)
      const res = await search(term)     // await INSIDE the Transition
      setResults(res)                    // queued after await → urgent again
    })
  }

  return <input value={query} onChange={onSearch} />
}
```

Why it fails: React cannot keep `await`-based work asynchronous inside a Transition, so `setResults` after the await escapes the Transition and is scheduled as an urgent update — the very blocking behavior the Transition was meant to prevent, and the state change is no longer safely interruptible.

**Complex — right**
```tsx
// ui/src/features/reports/components/warehouse-report.tsx  (TanStack Query + Transition)
import { startTransition, useState } from "react"
import { useTranslation } from "react-i18next"
import { useQueryClient } from "@tanstack/react-query"
import { Checkbox } from "@/shared/ui/checkbox"
import { warehouseRecentQuery } from "../hooks"

export function IncludeArchivedToggle() {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const [includeArchived, setIncludeArchived] = useState(false)

  function onToggle(next: boolean) {
    // Only the cache invalidation that re-renders the heavy table is transitioned.
    qc.setQueryData(warehouseRecentQuery.queryKey, (prev) => ({ ...prev, archived: next }))
    startTransition(() => {
      setIncludeArchived(next)
      void qc.invalidateQueries({ queryKey: warehouseRecentQuery.queryKey })
    })
  }

  return (
    <Checkbox
      checked={includeArchived}
      onCheckedChange={(n) => onToggle(Boolean(n))}
      label={t("report.filters.include_archived")}
    />
  )
}
```

**Complex — wrong**
```tsx
// ui/src/features/reports/components/warehouse-report.tsx  (state change after await inside Transition)
import { startTransition, useState } from "react"
import { useTranslation } from "react-i18next"
import { Checkbox } from "@/shared/ui/checkbox"
import { fetchArchivedCount } from "../api"

export function IncludeArchivedToggle() {
  const { t } = useTranslation()
  const [includeArchived, setIncludeArchived] = useState(false)
  const [count, setCount] = useState(0)

  function onToggle(next: boolean) {
    startTransition(async () => {
      setIncludeArchived(next)          // ok
      const n = await fetchArchivedCount() // await inside the Transition
      setCount(n)                       // queued after await → urgent, not a Transition
    })
  }

  return <Checkbox checked={includeArchived} onCheckedChange={() => onToggle(!includeArchived)} label={t("report.filters.include_archived")} />
}
```

Why it fails: the `setCount(n)` after `await fetchArchivedCount()` is queued outside the Transition, so React schedules it as an urgent update that re-renders the archived-table row; the expensive data is rerendered synchronously rather than staying interruptible, defeating §2's instruction to transition only the state-changing code.

### §3 — Drive optimistic UI with useOptimistic, calling its setter only from within an Action so it reverts to real state when the Action settles.

**Simple — right**
```tsx
import { useOptimistic, useTransition } from "react"

export function MessageForm() {
  const [messages, setMessages] = useState<Message[]>([])
  const [optimisticMessages, setOptimistic] = useOptimistic(messages)
  const [, startTransition] = useTransition()

  function send(msg: string) {
    startTransition(async () => {
      setOptimistic([...messages, { id: "temp", text: msg, pending: true }]) // only inside Action
      await api.postMessage(msg)         // real response
      setMessages(await api.listMessages()) // commits real state → optimistic reverts
    })
  }

  return <ul>{optimisticMessages.map((m) => <li key={m.id}>{m.text}</li>)}</ul>
}
```

**Simple — wrong** — violates: "call its setter only from within an Action"
```tsx
import { useOptimistic } from "react"

export function MessageForm() {
  const [messages, setMessages] = useState<Message[]>([])
  const [optimisticMessages, setOptimistic] = useOptimistic(messages)

  function onTyping() {
    // Setter called OUTSIDE any Action → warning + immediate revert.
    setOptimistic([...messages, { id: "temp", text: "…" }])
  }

  return <textarea onChange={onTyping} />
}
```

Why it fails: `useOptimistic`'s optimistic state only persists while an Action is pending, so invoking the setter from a plain event handler produces a dev warning and the optimistic value reverts to real state on the very next render — it cannot drive optimistic UI and silently misleads the caller.

**Complex — right**
```tsx
// ui/src/features/suppliers/components/supplier-combo.tsx  (Radix Command + optimistic search)
import { useOptimistic, useTransition, useState } from "react"
import { useTranslation } from "react-i18next"
import { Command, CommandList, CommandInput, CommandItem } from "@/shared/ui/command"
import { useSuppliersQuery, createSupplierMutation } from "../hooks"

export function SupplierCombo() {
  const { t } = useTranslation()
  const { data } = useSuppliersQuery()
  const [search, setSearch] = useState("")
  const [optimisticSuppliers, setOptimistic] = useOptimistic(data ?? [])
  const [, startTransition] = useTransition()
  const moveSupplier = createSupplierMutation() // TanStack Query 5 mutation

  function quickAdd(name: string) {
    startTransition(async () => {
      setOptimistic((prev) => [...prev, { id: `tmp-${Date.now()}`, name, pending: true }])
      await moveSupplier.mutateAsync({ name })
    })
  }

  return (
    <Command>
      <CommandInput value={search} onValueChange={setSearch} aria-label={t("suppliers.pick")} />
      <CommandList>
        {optimisticSuppliers
          .filter((s) => s.name.toLowerCase().includes(search.toLowerCase()))
          .map((s) => (
            <CommandItem key={s.id} onSelect={() => quickAdd(s.name)}>
              {s.name}
            </CommandItem>
          ))}
      </CommandList>
    </Command>
  )
}
```

**Complex — wrong**
```tsx
// ui/src/features/suppliers/components/supplier-combo.tsx  (setter outside an Action)
import { useOptimistic, useState } from "react"
import { Command, CommandList, CommandInput, CommandItem } from "@/shared/ui/command"
import { useSuppliersQuery } from "../hooks"

export function SupplierCombo() {
  const { data } = useSuppliersQuery()
  const [search, setSearch] = useState("")
  const [optimisticSuppliers, setOptimistic] = useOptimistic(data ?? [])

  function onSelect(name: string) {
    setOptimistic((prev) => [...prev, { id: `tmp-${Date.now()}`, name }]) // no Action context
    setSearch("")
  }

  return (
    <Command>
      <CommandInput value={search} onValueChange={setSearch} />
      <CommandList>
        {optimisticSuppliers.map((s) => (
          <CommandItem key={s.id} onSelect={() => onSelect(s.name)}>
            {s.name}
          </CommandItem>
        ))}
      </CommandList>
    </Command>
  )
}
```

Why it fails: `setOptimistic` is called from Radix's `onSelect` handler — no pending Action exists — so React emits the useOptimistic warning and the row vanishes on the next render instead of staying optimistic until the `createSupplierMutation` settles. The optimistic update never survives to be reconciled with the server's real result.

### §4 — Use the reducer form `useOptimistic(currentState, reducer)` so optimistic state recomputes from fresh base state while an Action is pending.

**Simple — right**
```tsx
import { useOptimistic } from "react"

export function CartItem({ price, qty }: { price: number; qty: number }) {
  const [cart, setCart] = useOptimistic(
    { qty, subtotal: price * qty },          // current base state
    (base, next: number) => ({ qty: next, subtotal: next * price }), // recompute from base
  )
  return <span>{cart.qty} × ${price} = ${cart.subtotal}</span>
}
```

**Simple — wrong** — violates: "Use the reducer form `useOptimistic(currentState, reducer)`"
```tsx
import { useOptimistic } from "react"

export function CartItem({ price, qty }: { price: number; qty: number }) {
  const [cart, setCart] = useOptimistic({ qty, subtotal: price * qty })

  function onQtyChange(next: number) {
    // Optimistic value derived from the ORIGINAL object, not fresh base state.
    setCart({ ...cart, qty: next, subtotal: next * price })
  }
  return <span>{cart.qty}</span>
}
```

Why it fails: the optimistic value is computed from a captured snapshot of `cart` (`...cart`) rather than re-derived from the current base state, so if `price` or `qty` changes mid-Action the optimistic result goes stale; the reducer form re-derives from fresh base state on every render.

**Complex — right**
```tsx
// ui/src/features/quotes/components/line-subtotal.tsx  (reducer re-derives from fresh base)
import { useOptimistic } from "react"
import { formatMoney } from "@/shared/format"

export function LineSubtotal({
  qty,
  unitPrice,
  discountPct,
}: {
  qty: number
  unitPrice: number
  discountPct: number
}) {
  const [base, optimisticSet] = useOptimistic(
    qty, // current base state (fresh on each render)
    (current, next: number) => next, // reducer: `current` is always the latest base qty
  )

  function handleChange(next: number) {
    optimisticSet(next) // inside an Action; base stays correct if base qty changes
  }

  const discount = (1 - discountPct / 100)

  return (
    <input
      type="number"
      value={base}
      onChange={(e) => handleChange(Number(e.target.value))}
      aria-label="Quantity"
      className="w-20 rounded-md border bg-background px-2 py-1"
    />
  )
}
```

**Complex — wrong**
```tsx
// ui/src/features/quotes/components/line-subtotal.tsx  (captures stale base, not a reducer)
import { useOptimistic, useState } from "react"
import { formatMoney } from "@/shared/format"

export function LineSubtotal({
  qty,
  unitPrice,
  discountPct,
}: {
  qty: number
  unitPrice: number
  discountPct: number
}) {
  const [local, setLocal] = useState(qty)
  const [optimisticQty, optimisticSet] = useOptimistic(local)

  function handleChange(next: number) {
    // Optimistic value built from `optimisticQty` captured at call time:
    const adjustment = next - (optimisticQty ?? 0)
    optimisticSet(local + adjustment)
    setLocal(next)
  }

  return (
    <input
      type="number"
      value={optimisticQty}
      onChange={(e) => handleChange(Number(e.target.value))}
      className="w-20 rounded-md border bg-background px-2 py-1"
    />
  )
}
```

Why it fails: without the reducer form, the optimistic quantity is derived from whatever `optimisticQty` (or `local`) held when the setter ran, so a subsequent quote-line change that updates base `qty` mid-Action is ignored — optimistic output goes stale instead of recomputing from the fresh base state as §4 requires.

### §5 — Capture form submission results with useActionState, passing the returned dispatchAction to the form's action prop so React wraps submission in a Transition.

**Simple — right**
```tsx
"use client"
import { useActionState } from "react"

export function AddItemForm() {
  const [state, formAction, pending] = useActionState(async (_, fd: FormData) => {
    const qty = Number(fd.get("qty"))
    await api.addItem(qty)
    return { ok: true as const }
  }, { ok: false as const })

  return (
    <form action={formAction}>          // dispatchAction bound to the built-in action
      <input name="qty" type="number" />
      <button disabled={pending}>Add</button>
      {state.ok ? <p>Added</p> : null}
    </form>
  )
}
```

**Simple — wrong** — violates: "Capture form submission results with useActionState, passing the returned dispatchAction to the form's action prop"
```tsx
"use client"
import { useEffect, useState } from "react"

export function AddItemForm() {
  const [pending, setPending] = useState(false)
  const [ok, setOk] = useState(false)

  async function onSubmit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault()                    // manual submit handling — no Transition, no action state
    setPending(true)
    const qty = Number(new FormData(e.currentTarget).get("qty"))
    await api.addItem(qty)
    setPending(false)
    setOk(true)
  }

  return (
    <form onSubmit={onSubmit}>
      <input name="qty" type="number" />
      <button disabled={pending}>Add</button>
      {ok ? <p>Added</p> : null}
    </form>
  )
}
```

Why it fails: managing `pending`/`ok` manually with `useState` + handlers skips `useActionState`, so submission is not wrapped in the built-in Transition and there is no `pending`/`formData` from the action hook — duplicate manual state that must be re-synced and loses the automatic is-pending rendering.

**Complex — right**
```tsx
// ui/src/features/warehouse/components/report-shortage-dialog.tsx  (zod + TanStack Query mutateAsync)
"use client"
import { useActionState } from "react"
import { useTranslation } from "react-i18next"
import { Dialog, DialogContent, DialogFooter } from "@/shared/ui/dialog"
import { Button } from "@/shared/ui/button"
import { reportShortageMutation } from "../hooks"

type FormState = { ok: boolean; error?: string }

export function ReportShortageDialog({
  productId,
  open,
  onOpenChange,
}: {
  productId: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const shortage = reportShortageMutation()

  const [state, formAction, pending] = useActionState<FormState, FormData>(
    async (prev, fd) => {
      const qty = Number(fd.get("qty") ?? 0)
      const reason = String(fd.get("reason") ?? "")
      try {
        await shortage.mutateAsync({ productId, qty, reason })
        onOpenChange(false)
        return { ok: true }
      } catch (err) {
        return { ok: false, error: err instanceof Error ? err.message : undefined }
      }
    },
    { ok: false },
  )

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent aria-label={t("warehouse.report_shortage")}>
        <form action={formAction}> {/* dispatchAction → Transition-wrapped submission */}
          <input name="qty" type="number" min={1} className="w-28 rounded-md border px-2 py-1" />
          <input name="reason" className="w-full rounded-md border px-2 py-1" />
          <DialogFooter>
            <Button type="submit" disabled={pending}>
              {pending ? t("warehouse.submitting") : t("warehouse.submit")}
            </Button>
          </DialogFooter>
          {state.error && <p className="text-sm text-destructive">{state.error}</p>}
        </form>
      </DialogContent>
    </Dialog>
  )
}
```

**Complex — wrong**
```tsx
// ui/src/features/warehouse/components/report-shortage-dialog.tsx  (manual useState submit)
"use client"
import { useState } from "react"
import { useTranslation } from "react-i18next"
import { Dialog, DialogContent, DialogFooter } from "@/shared/ui/dialog"
import { Button } from "@/shared/ui/button"
import { reportShortageMutation } from "../hooks"

export function ReportShortageDialog({
  productId,
  open,
  onOpenChange,
}: {
  productId: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const shortage = reportShortageMutation()
  const [pending, setPending] = useState(false)

  async function onSubmit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault()
    setPending(true)
    const fd = new FormData(e.currentTarget)
    await shortage.mutateAsync({ productId, qty: Number(fd.get("qty")), reason: String(fd.get("reason") ?? "") })
    setPending(false)
    onOpenChange(false)
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <form onSubmit={onSubmit}>
          <input name="qty" type="number" className="w-28 rounded-md border px-2 py-1" />
          <DialogFooter>
            <Button type="submit" disabled={pending}>
              {pending ? t("warehouse.submitting") : t("warehouse.submit")}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}
```

Why it fails: `preventDefault` + `useState(pending)` reimplements what `useActionState` gives for free, and the submission is not wrapped in React 19's automatic Transition — the user loses interruptibility, the Cancellation/`FormData`-bound `action` contract is bypassed, and the extra `pending` state must be manually kept in sync with the mutation.

### §6 — Write the useActionState reducer with the `(previousState, actionPayload)` signature, reading FormData from the second argument.

**Simple — right**
```tsx
"use client"
import { useActionState } from "react"

type S = { open: boolean; err?: string }

export function RenameForm() {
  const [state, formAction, pending] = useActionState<S, FormData>(
    async (previousState, formData) => {         // (prev, payload) — FormData is the 2nd arg
      const name = String(formData.get("name") ?? "")
      if (name.trim().length < 2) {
        return { open: true, err: "Too short" }    // returns NEW state, prev handled by React
      }
      await api.rename(name)
      return { open: false }
    },
    { open: false },
  )
  return (
    <form action={formAction}>
      <input name="name" />
      <button disabled={pending}>Rename</button>
    </form>
  )
}
```

**Simple — wrong** — violates: "Write the useActionState reducer with the `(previousState, actionPayload)` signature, reading FormData from the second argument"
```tsx
"use client"
import { useActionState } from "react"

export function RenameForm() {
  // Second param is the payload — do NOT also read formData from it as `previousState`.
  const [state, formAction, pending] = useActionState<S, string>(
    async (formData, name) => {   // WRONG ORDER: formData treated as previousState
      return { err: `got ${String(formData)}` }
    },
    { open: false },
  )
  return (
    <form action={formAction}>
      <input name="name" />
      <button disabled={pending}>Rename</button>
    </form>
  )
}
```

Why it fails: the reducer's first argument is always the *previous state*; placing the submitted `FormData` (or any payload) first shadows that history, breaks the documented `(previousState, actionPayload)` contract, and misadapts the second argument — the reducer then reads stale data instead of the fresh submission payload.

**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/profile-tab.tsx  (useActionState reducer + zod-safe parse)
"use client"
import { useActionState } from "react"
import { useTranslation } from "react-i18next"
import { z } from "zod"
import { Form, FormField, useZodForm } from "@/shared/forms"
import { Button } from "@/shared/ui/button"
import { updateProfileMutation } from "../hooks"

const schema = z.object({
  displayName: z.string().min(2),
  email: z.string().email(),
})

type S = { open: boolean; error?: string }

export function ProfileTab() {
  const { t } = useTranslation()
  const update = updateProfileMutation()
  const form = useZodForm({ schema })

  // (previousState, actionPayload) — FormData is read from the 2nd argument.
  const [state, formAction, pending] = useActionState<S, FormData>(
    async (prev, fd) => {
      const parsed = schema.safeParse({
        displayName: fd.get("displayName"),
        email: fd.get("email"),
      })
      if (!parsed.success) return { open: true, error: t("profile.invalid") }
      try {
        await update.mutateAsync(parsed.data)
        return { open: false }
      } catch (e) {
        return { open: true, error: e instanceof Error ? e.message : undefined }
      }
    },
    { open: false },
  )

  return (
    <form action={formAction} className="grid max-w-md gap-4">
      <FormField
        label={t("profile.display_name")}
        control={form}
        name="displayName"
        rules={schema.shape.displayName}
      />
      <FormField label={t("profile.email")} control={form} name="email" rules={schema.shape.email} />
      <Button type="submit" disabled={pending}>
        {pending ? t("profile.saving") : t("profile.save")}
      </Button>
      {state.error && <p className="text-sm text-destructive">{state.error}</p>}
    </form>
  )
}
```

**Complex — wrong**
```tsx
// ui/src/features/tenant-settings/components/profile-tab.tsx  (payload read as previousState)
"use client"
import { useActionState } from "react"
import { useTranslation } from "react-i18next"
import { Form, FormField, useZodForm } from "@/shared/forms"
import { Button } from "@/shared/ui/button"
import { updateProfileMutation } from "../hooks"

type S = { open: boolean; error?: string }

export function ProfileTab() {
  const { t } = useTranslation()
  const update = updateProfileMutation()
  const form = useZodForm({ schema: null }) // placeholder

  // WRONG: FormData treated as the FIRST param (previousState).
  const [state, formAction, pending] = useActionState<S, FormData>(
    async (fd, prev) => {
      const name = String(fd.get("displayName") ?? "") // `fd` is actually previous state → undefined
      return { open: true, error: `name=${name}` }
    },
    { open: false },
  )

  return (
    <form action={formAction}>
      <FormField label={t("profile.display_name")} control={form} name="displayName" />
      <Button type="submit" disabled={pending}>
        {pending ? t("profile.saving") : t("profile.save")}
      </Button>
    </form>
  )
}
```

Why it fails: the reducer names the first parameter `fd` and calls `.get()` on it, but React always passes the previous `state` as argument one — so `fd.get` throws or returns stale junk, and the real `FormData` that React passes as argument two is ignored, breaking validation and submission exactly as §6 flags.

### §7 — Read latest props/state inside an Effect with useEffectEvent and omit the Effect Event from the dependency array.

**Simple — right**
```tsx
import { useEffect, useEffectEvent, useState } from "react"

export function Room({ roomId }: { roomId: string }) {
  const [theme, setTheme] = useState("dark")
  const onConnect = useEffectEvent((msg: string) => {
    setTheme(msg.includes("light") ? "light" : "dark") // reads latest theme via Event
  })

  useEffect(() => {
    const s = connect(roomId)
    s.onMessage(onConnect) // Effect Event NOT in the dependency array
    return () => s.disconnect()
  }, [roomId])            // stable — does not include onConnect or theme
  return <div />
}
```

**Simple — wrong** — violates: "Read latest props/state inside an Effect with useEffectEvent and omit the Effect Event from the dependency array"
```tsx
import { useEffect, useState } from "react"

export function Room({ roomId }: { roomId: string }) {
  const [theme, setTheme] = useState("dark")

  useEffect(() => {
    const s = connect(roomId)
    s.onMessage((msg) => {
      setTheme(msg.includes("light") ? "light" : "dark") // binds old `theme`/closure
    })
    return () => s.disconnect()
  }, [roomId]) // `onMessage` closure captures a stale setTheme — but linter is silent
  return <div />
}
```

Why it fails: the inline callback closes over whatever `setTheme`/props were current when the Effect last ran; with `[roomId]` unchanged the Effect never re-runs, so the handler observes stale state. `useEffectEvent` would make the callback read the latest value while keeping the dependency array stable — and listing an Effect Event in deps would instead flag it and cause re-runs.

**Complex — right**
```tsx
// ui/src/features/quotes/hooks/use-live-quote-price.ts  (TanStack Query + userId via Effect Event)
import { useEffect, useEffectEvent } from "react"
import { useQueryClient } from "@tanstack/react-query"
import { quotePriceQuery } from "./queries"

export function useLiveQuotePrice(quoteId: string) {
  const qc = useQueryClient()

  // Reads latest quoteId/session WITHOUT restarting the socket on every change.
  const onServerPrice = useEffectEvent((cents: number) => {
    qc.setQueryData(quotePriceQuery(quoteId).queryKey, { cents })
  })

  useEffect(() => {
    const socket = connectRealtime()
    socket.on("quote.price", onServerPrice) // Effect Event — omitted from deps
    return () => socket.close()
  }, []) // stable: onServerPrice and quoteId are intentionally NOT deps
}
```

**Complex — wrong**
```tsx
// ui/src/features/quotes/hooks/use-live-quote-price.ts  (Effect Event wrongly in deps / raw closure)
import { useEffect } from "react"
import { useQueryClient } from "@tanstack/react-query"
import { quotePriceQuery } from "./queries"

export function useLiveQuotePrice(quoteId: string) {
  const qc = useQueryClient()

  useEffect(() => {
    const socket = connectRealtime()
    socket.on("quote.price", (cents: number) => {
      // Inline closure + quoteId logged as a dependency → socket re-created every change.
      qc.setQueryData(quotePriceQuery(quoteId).queryKey, { cents })
    })
    return () => socket.close()
  }, [quoteId, qc]) // re-subscribes and reconnects whenever quoteId or qc identity changes
}
```

Why it fails: putting `quoteId` (and `qc`) in the dependency array makes the Effect tear down and reopen the realtime socket on every quote change or query-client identity swap — needless reconnects and message gaps. An Effect Event, excluded from deps, would keep the subscription stable while reading the freshest `quoteId`. (The linter would also flag an Effect Event if you listed it here.)

### §8 — Invoke Effect Events only from Effects or other Effect Events, never from event handlers, and do not pass them to child components.

**Simple — right**
```tsx
import { useEffectEvent, useEffect } from "react"

export function Player({ url }: { url: string }) {
  const onTick = useEffectEvent(() => {
    // marker: only called from an Effect
    reportViewElapsed(url)
  })

  useEffect(() => {
    const id = setInterval(onTick, 1000) // Effect Event invoked from the Effect
    return () => clearInterval(id)
  }, [])
  return <PlayerControls onPlay={() => start(url)} /> // NO Effect Event passed down
}
```

**Simple — wrong** — violates: "Invoke Effect Events only from Effects or other Effect Events, never from event handlers"
```tsx
import { useEffectEvent } from "react"

export function Player({ url }: { url: string }) {
  const onTick = useEffectEvent(() => reportViewElapsed(url))

  return <button onClick={onTick}>Play</button> // INVOKED FROM AN EVENT HANDLER
}
```

Why it fails: Effect Events are non-reactive by contract and meant to be run inside an Effect loop; calling one from a button's `onClick` violates that contract — the Event's latest-reading semantics and its "not for event handlers" rule are both broken, producing behavior React does not guarantee.

**Complex — right**
```tsx
// ui/src/features/reports/hooks/use-session-reporter.ts  (Effect Event only inside the Effect)
"use client"
import { useEffect, useEffectEvent } from "react"
import { reportViewMutation } from "../api"

export function useSessionReporter(reportId: string) {
  // Effect Event: reads latest reportId without recreating the timer.
  const emitView = useEffectEvent(() => {
    reportViewMutation().mutate({ reportId })
  })

  useEffect(() => {
    const id = setInterval(emitView, 30_000) // only an Effect invokes it
    const onVisibility = () => {
      if (document.visibilityState === "visible") emitView() // still only from the Effect loop
    }
    document.addEventListener("visibilitychange", onVisibility)
    return () => {
      clearInterval(id)
      document.removeEventListener("visibilitychange", onVisibility)
    }
  }, []) // emitView omitted from deps — correct
}
```

**Complex — wrong**
```tsx
// ui/src/features/reports/hooks/use-session-reporter.ts  (Effect Event handed to a child / handler)
"use client"
import { useEffect, useEffectEvent } from "react"
import { ReportGrid } from "../components/report-grid"

export function useSessionReporter(reportId: string) {
  const emitView = useEffectEvent(() => reportViewMutation().mutate({ reportId }))

  // Violation 1: passing the Event down as a prop.
  // Violation 2: also invoked from a synthetic handler inside the child.
  return (
    <ReportGrid
      onGridRender={() => emitView()} // Effect Event called from an event handler
      exposeRef={emitView}            // Effect Event passed to a child component
    />
  )
}
```

Why it fails: `emitView` is (a) passed into `<ReportGrid>` as a prop — §8 forbids handing Effect Events to children — and (b) invoked as a handler inside the child's render loop. Both break the Event's "Effects-only" contract and its non-reactive semantics, so the reporter's latest-reading guarantees no longer hold.

### §9 — Reserve useEffectEvent for genuine event-flavored logic; do not use it to hide dependencies from the dependency array.

**Simple — right**
```tsx
import { useEffect, useEffectEvent } from "react"

export function Profile({ userId }: { userId: string }) {
  const load = useEffectEvent(async () => {
    await api.loadProfile(userId)   // genuine event-flavored work (a "load this id" event)
  })

  useEffect(() => {
    load()
  }, []) // fine: load is an Effect-lifetime action, not hidden hygiene
  return <div />
}
```

**Simple — wrong** — violates: "do not use it to hide dependencies from the dependency array"
```tsx
import { useEffect, useEffectEvent } from "react"

export function Profile({ userId }: { userId: string }) {
  // Dark pattern: wrap a reactive read to silence exhaustive-deps.
  const _latestUserId = useEffectEvent(() => userId) // userId is a REAL reactive dependency

  useEffect(() => {
    void api.fetch(userId)      // still reads userId — but deps claim "nothing"
  }, [])                        // linter silenced ⇒ stale-read bug
  return <div />
}
```

Why it fails: `userId` is a genuine reactive value the Effect actually reads; shoving it through an Effect Event just to make the `[]` deps lint-pass conceals a real dependency, so switching users never refetches. §9 reserves Effect Events for event-shaped logic, not for hiding real dependencies.

**Complex — right**
```tsx
// ui/src/features/clients/hooks/use-zip-autofill.ts  (real Event-style, latest-values handled by the Event)
"use client"
import { useEffect, useEffectEvent, useState } from "react"
import { useZipLookupMutation } from "./queries"

export function useZipAutofill(zip: string) {
  const [status, setStatus] = useState<"idle" | "resolving">("idle")
  const lookup = useZipLookupMutation()

  // Genuinely event-flavored: "look up whatever the current zip is".
  const runLookup = useEffectEvent(async (z: string) => {
    setStatus("resolving")
    await lookup.mutateAsync({ zip: z })
    setStatus("idle")
  })

  useEffect(() => {
    if (zip.length === 5) void runLookup(zip)
  }, []) // stable — runLookup not listed; zip read at the moment the effect runs
  return { status }
}
```

**Complex — wrong**
```tsx
// ui/src/features/clients/hooks/use-zip-autofill.ts  (Effect Event used to hide a real dep)
"use client"
import { useEffect, useEffectEvent, useState } from "react"
import { useZipLookupMutation } from "./queries"

export function useZipAutofill(zip: string) {
  const [status, setStatus] = useState<"idle" | "resolving">("idle")
  const lookup = useZipLookupMutation()

  // MISUSE: hides `zip` (a genuine reactive dependency) from the Effect.
  const getZip = useEffectEvent(() => zip)

  useEffect(() => {
    const z = getZip()
    if (z.length === 5) {
      void lookup.mutateAsync({ zip: z })
    }
  }, []) // `zip` hidden ⇒ Effect never re-runs when the zip changes
  return { status }
}
```

Why it fails: `zip` is a real reactive dependency the Effect body consumes; wrapping it in `getZip` and leaving `[]` in deps hides that relationship. When the user types a new 5-digit zip, `useEffectEvent(getZip)` returns only the latest value *within a running Effect*, but the Effect never re-fires because `zip` is absent from deps — exactly the masked-dependency bug §9 says to avoid. The autofill silently stops triggering.
