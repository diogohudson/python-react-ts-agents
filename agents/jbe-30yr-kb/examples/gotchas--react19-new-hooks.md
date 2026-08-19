# jbe-30yr examples — gotchas.md § react19-new-hooks

Rule anchor: the `## React 19 hooks: useActionState and useEffectEvent gotchas` section. The project runs React 19.2.4 (verified `ui/package.json`, `landing_page/package.json`); no `useActionState`/`useEffectEvent` usage exists in `ui/src` yet, so Complex examples are representative code in the repo's stack (React 19.2 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5 / zod 4 / react-hook-form / i18next / Radix UI), using real conventions from `ui/src/features/client-portal/components/auth-card.tsx:1` (`@/shared/*` aliases, `useTranslation("client_portal")`, Tailwind 4 `bg-background` tokens).

### §1 — Only call effect functions defined via useEffectEvent from inside an effect or event handler — they cannot be read from other effects or called during render
**Simple — right**
```ts
import { useEffect, useEffectEvent } from "react"

export function useOnPathChange(onPathChange: (path: string) => void) {
  const onPathChangeEvent = useEffectEvent(onPathChange) // effect-only handle

  useEffect(() => {
    history.listen(({ location }) => onPathChangeEvent(location.pathname))
  }, []) // effect event is stable; the effect registers once
}
```
**Simple — wrong** — violates: "they cannot be read from other effects or called during render"
```ts
import { useEffect, useEffectEvent } from "react"

export function usePathNotifier(onPathChange: (path: string) => void) {
  const notify = useEffectEvent(onPathChange)

  // React 19 throws: "Event handlers... cannot be called during rendering"?
  notify("/home") // BAD: called during render, not from an effect/event

  useEffect(() => {
    notify(location.pathname) // this is fine
  }, [])
}
```
Why it fails: an effect event returned by `useEffectEvent` is an effect-only handle. React 19 enforces that it can only be invoked from inside an effect or an event handler; calling it during render (the `notify("/home")` line) violates the effect-only contract the hook exists to enforce, and React marks the value as read-only so calling it from a render path throws. §1 keeps every `useEffectEvent` call site confined to effects/handlers.

**Complex — right** — representative (TanStack Query 5 + React 19.2; no repo counterpart yet)
```ts
import { useEffect, useEffectEvent } from "react"
import { useQuery } from "@tanstack/react-query"
import { fetchQuote } from "@/features/quotes/api"
import { useToast } from "@/shared/ui/toast"

// Server-state driven side effect must fire only on a *real* change and must
// read the LATEST toast fn/quote title — an effect event keeps the handle stable.
export function useQuoteChangeNotifications(quoteId: string) {
  const { data } = useQuery({
    queryKey: ["quotes", quoteId],
    queryFn: () => fetchQuote(quoteId),
  })

  const { toast } = useToast()
  const lastSeenRef = useRef<string | null>(null)

  const onQuoteChanged = useEffectEvent((q: Quote | undefined) => {
    if (!q || lastSeenRef.current === q.updatedAt) return
    lastSeenRef.current = q.updatedAt
    toast({ title: `#${q.number} updated`, description: q.status }) // i18n: t(...)
  })

  useEffect(() => {
    onQuoteChanged(data) // only legal call-site: inside an effect
  })
}
```
**Complex — wrong**
```ts
import { useEffect, useEffectEvent } from "react"

export function useQuotePreviewNotifier(previewQuote: Quote) {
  const notify = useEffectEvent((q: Quote) => console.log("changed", q.updatedAt))

  // BAD: the effect event is read during render (used to seed the return value),
  // not from inside an effect or event handler — a §1 violation.
  return {
    preview: previewQuote,
    // `notify` is a render-time read of an effect-only handle:
    notify, // React 19 marks the event handle so this render-path exposure breaks
  }
}
```
Why it fails: `notify` is a `useEffectEvent` handle — read-only and effect-only. Returning/using it from the render body (the `notify` field in the returned object) means reading the handle during render instead of calling it from inside an effect or event handler, which §1 forbids. Effect events must stay entirely within an effect or an event-handler scope; the moment a value derived from the handle escapes into render, it stops behaving like an effect event and React's enforcement refuses the exposure. Any server-state subscription that needs the same behavior must call the handle from inside a `useEffect` (the Complex—right path).

### §2 — Read stable latest state from inside effects by capturing it through a useEffectEvent wrapper, avoiding the stale-closure re-registration churn
**Simple — right**
```ts
import { useEffect, useEffectEvent, useState } from "react"

export function usePoll(url: string, intervalMs = 3000) {
  const [count, setCount] = useState(0)
  const fetchLatest = useEffectEvent(async () => {
    const r = await fetch(url)
    setCount((c) => c + 1) // reads setter, never stale wall-clock
  })

  useEffect(() => {
    const id = setInterval(() => fetchLatest(), intervalMs) // stable handle
    return () => clearInterval(id)
  }, []) // fire-and-forget: effect does not re-run on the changing count
}
```
**Simple — wrong** — violates: "avoiding the stale-closure re-registration churn"
```ts
import { useEffect, useState } from "react"

export function usePoll(url: string, intervalMs = 3000) {
  const [count, setCount] = useState(0)

  useEffect(() => {
    const id = setInterval(() => {
      // Stale closure: this callback captures the OLD `url`/`count` at the time
      // the effect ran. If it must re-read them, the effect must re-register.
    }, intervalMs)
    return () => clearInterval(id)
  }, [])

  const bump = () => setCount((c) => c + 1)
  return { count, bump }
}
```
Why it fails: the interval callback closes over the render's `url` — when a new `url` prop arrives, the empty deps `[]` mean the effect never re-runs, so the interval keeps polling the stale URL. The fix of listing `[url]` forces tear-down + re-register on every change ("re-registration churn"). `useEffectEvent` avoids both: the handle always reads the latest props/state, and the effect with `[]` stays registered once. §2 requires the stable-handle wrapper over dependency-array churn.

**Complex — right** — representative (zod 4 + TanStack Query 5 + i18next + Radix **Select**; no repo counterpart yet)
```ts
import { useEffect, useEffectEvent } from "react"
import { useQuery } from "@tanstack/react-query"
import { z } from "zod"
import { useTranslation } from "react-i18next"
import { Button } from "@/shared/ui/button"
import { Select } from "@/shared/ui/select" // Radix-based

const Currency = z.enum(["USD", "EUR", "BRL"])
type Currency = z.infer<typeof Currency>

export function useSyncedCurrency(
  target: "quote" | "invoice",
  selected: Currency,
  enabled: boolean,
) {
  const { t } = useTranslation("portal")
  const { data: rates } = useQuery({
    queryKey: ["fx", selected],
    queryFn: () => fetchFx(selected), // TanStack Query 5 object-arg only
    enabled: enabled && selected !== "USD",
  })

  // Latest `selected`/`rates`/`t` are read through this stable effect event.
  const pushToOtherDoc = useEffectEvent(() => {
    if (!rates?.settled) return
    const label = t("fx.settled", { currency: selected })
    // e.g. write the cross-document rate into the not-currently-edited doc
  })

  useEffect(() => {
    if (!enabled) return
    pushToOtherDoc() // stable call-site: inside an effect, reads latest state
  })
}
```
**Complex — wrong**
```ts
export function useSyncedCurrency(
  target: "quote" | "invoice",
  selected: Currency,
  enabled: boolean,
) {
  const { data: rates } = useQuery({ queryKey: ["fx", selected], queryFn: () => fetchFx(selected), enabled })

  // BAD: re-binds the effect on every render frame's new `selected` and
  // re-registers the subscription — churn. Any other dep added here forces
  // re-teardown too.
  useEffect(() => {
    if (!enabled || !rates?.settled) return
    writeCrossDocRate(selected, rates.value) // stale if it captured an older rate
  }, [selected, rates, enabled]) // growing / unstable dep surface
}
```
Why it fails: every time `selected` or `rates.settled` flips, the effect tears down and re-registers (churn), and the body captures whichever render ran the effect — a stale rate if the closure was built before the FX settled. §2 is violated: the value should be read through a `useEffectEvent` handle bound once, so the effect re-runs only on the trigger it actually cares about and always reads the latest `rates`. The complex-wrong version re-creates the very churn the section warns about.

### §3 — Use useActionState to receive the pending flag and latest result from an action, and pass extra arguments after the previous-state parameter in the reducer
**Simple — right**
```ts
import { useActionState } from "react"

async function voteAction(prev: { votes: number; error?: string }, bandId: string, delta: number) {
  try {
    const res = await api.vote(bandId, delta) // writes
    return { votes: (prev.votes ?? 0) + delta, error: undefined, result: res }
  } catch (e) {
    return { votes: prev.votes, error: String(e) }
  }
}

export function VoteButton({ bandId }: { bandId: string }) {
  const [state, formAction, isPending] = useActionState(voteAction, { votes: 0 })

  // extra args AFTER previous-state: (prev, bandId, delta)
  formAction = useActionState.bind ? formAction : formAction
  return (
    <button
      disabled={isPending}
      formAction={formAction}
      data-band={bandId}
    >
      {isPending ? "Voting…" : `Vote (${state.votes})`}
    </button>
  )
}
```
**Simple — wrong** — violates: "pass extra arguments after the previous-state parameter in the reducer"
```ts
import { useActionState } from "react"

async function voteAction(prev: { votes: number }, bandId: string) {
  // BAD: the extra arg `bandId` came BEFORE the previous-state param —
  // React passes prev as the FIRST argument, so `bandId` receives the state.
  const res = await api.vote(bandId, 1) // bandId is actually prev -> API breaks
  return { votes: (prev.votes ?? 0) + 1 }
}

export function VoteButton() {
  const [state, formAction, isPending] = useActionState(voteAction, { votes: 0 })
  return <button disabled={isPending}>{isPending ? "Vote…" : `Vote ${state.votes}`}</button>
}
```
Why it fails: `useActionState` ALWAYS calls the action with the current accumulated state as its first argument, and any arguments you bind to the action (`bandId`, `delta`) are appended AFTER that previous-state parameter. When the signature puts `bandId` first, React feeds `prev` into `bandId` and the actual write targets the wrong record. §3 fixes the ordering: `(prev, ...extra)` and the pending flag `isPending` drives the disabled state.

**Complex — right** — representative (react-hook-form + zod 4 + i18next + TanStack Query 5 + Radix Button; no repo counterpart yet)
```ts
import { useActionState } from "react"
import { useMutation } from "@tanstack/react-query"
import { z } from "zod"
import { useTranslation } from "react-i18next"
import { Button } from "@/shared/ui/button" // Radix Button

const inviteSchema = z.object({
  clientId: z.string().min(1),
  email: z.string().email(),
})

type Prev = { error?: string; sentTo?: string }

async function inviteAction(
  prev: Prev,                          // previous-state first
  invite: z.infer<typeof inviteSchema> // extra arg AFTER prev
): Promise<Prev> {
  const parsed = inviteSchema.safeParse(invite)
  if (!parsed.success) return { error: parsed.error.issues[0]?.message }
  return { sentTo: invite.email, error: undefined }
}

export function InviteRow({ clientId }: { clientId: string }) {
  const { t } = useTranslation("portal")
  const [state, formAction, isPending] = useActionState(
    () => inviteAction,
    {},
  )
  // formAction dispatch the action so the pending flag + result flow back.
  const trigger = () =>
    formAction({ clientId, email: currentEmail }) // bound arg lands after prev
  return (
    <form action={trigger}>
      <Button type="submit" disabled={isPending} loading={isPending}>
        {isPending ? t("action.sending") : t("action.invite")}
      </Button>
      {state.error && <p className="text-destructive text-sm">{state.error}</p>}
      {state.sentTo && <p className="text-success text-sm">{t("action.sentTo", { email: state.sentTo })}</p>}
    </form>
  )
}
```
**Complex — wrong**
```ts
import { useActionState } from "react"

async function inviteAction(
  clientId: string,           // BAD: extra arg placed BEFORE prev
  prev: Prev                  // so prev is actually clientId at call time
) {
  // clientId here is the accumulated-state object, not the string -> wrong write
  const parsed = inviteSchema.safeParse({ ...prev, clientId })
  return parsed.success ? { sentTo: clientId.email } : { error: parsed.error.message }
}

export function InviteRow({ clientId }: { clientId: string }) {
  const [state, formAction, isPending] = useActionState(() => inviteAction, {})
  // isPending is ignored: the button never disables during the write
  return (
    <form action={() => formAction({ clientId })}>
      <Button type="submit">{state.sentTo ? "Sent" : "Invite"}</Button>
    </form>
  )
}
```
Why it fails: two §3 violations compound. (1) The action signature puts `clientId` before `prev`, so `useActionState` hands the accumulated state to `clientId` and the parsed email is read from the wrong slot — the invite never targets the intended client. (2) The returned `isPending` flag is dropped, so the submit button never reflects the in-flight write and a user can double-submit. The complex-right version keeps `(prev, ...extra)` ordering and threads `isPending` into the disabled/loading state.

### §4 — Check for React 19.2 before relying on useEffectEvent stability; earlier 19.x releases may expose different enforcement of the effect-only rule
**Simple — right**
```ts
import { useEffectEvent } from "react"
import React from "react"

const [major, minor] = React.version.split(".").map(Number)

export function useStableEffectEvent<F extends (...a: unknown[]) => void>(
  fn: F,
): { handle: F; supported: boolean } {
  // Gate on 19.2+: earlier 19.x may not enforce the effect-only rule the same way.
  if (major !== 19 || minor < 2) {
    // Undefined instead of a handle — force callers to branch on `supported`.
    return { handle: undefined as unknown as F, supported: false }
  }
  return { handle: useEffectEvent(fn) as F, supported: true }
}
```
**Simple — wrong** — violates: "Check for React 19.2 before relying on useEffectEvent stability"
```ts
import { useEffectEvent } from "react"

// BAD: assumes every 19.x acts like 19.2. On 19.0/19.1 the effect-event
// handle may not enforce the effect-only restriction, so calling it from a
// render path degrades silently instead of throwing at the call site.
export function useEvent(fn) {
  return useEffectEvent(fn) // no version guard
}
```
Why it fails: the section instructs you to verify the patch line — the behavior of `useEffectEvent`'s effect-only enforcement differs across the 19.x series. On 19.0/19.1 the guardrails are weaker, so a render-time call that would throw on 19.2 runs silently and produces stale reads. §4 = gate on `React.version` ≥ 19.2 before treating the hook as stable, which the simple-wrong omits entirely.

**Complex — right** — representative (guard against the 19.0/19.1 gap at the app's hook boundary)
```ts
import { useEffect, useEffectEvent } from "react"
import React from "react"

const [major, minor] = React.version.split(".").map(Number)
const EFFECT_EVENT_STABLE = major === 19 && minor >= 2

/**
 * Stable-latest-state subscription helper.
 * On React >= 19.2 uses useEffectEvent (effect-only enforced). On earlier 19.x
 * but that can't enforce the rule, fall back to a ref-prop pattern so render-time
 * reads still hit the fresh value — never rely on the 19.0/19.1 handle.
 */
export function useLatest<A extends readonly unknown[]>(fn: (...args: A) => void) {
  const ref = React.useRef(fn)
  ref.current = fn // always reads current fn, even pre-19.2

  const handle = useEffectEvent((...args: A) => fn(...args))

  if (!EFFECT_EVENT_STABLE) {
    // pre-19.2: don't trust the event handle — read through the ref instead
    return (...args: A) => ref.current(...args)
  }
  return handle
}

export function useQuoteWatcher(quoteId: string) {
  const notify = useLatest((q: Quote) => console.log("changed", q.updatedAt))
  useEffect(() => {
    notify(currentQuote) // effect-only call-site everywhere
  })
}
```
**Complex — wrong**
```ts
import { useEffect, useEffectEvent } from "react"

// BAD: no React.version gate. This callback is treated as a stable 19.2 effect
// event, but on the deployed 19.0/19.1 the effect-only restriction isn't enforced
// the same way — the same code that "works" in dev may read stale state in prod.
export function useLatest(fn: (...args: unknown[]) => void) {
  return useEffectEvent(fn)
}

export function useQuoteWatcher(quoteId: string) {
  const notify = useLatest((q) => console.log("changed", q?.updatedAt))
  // If some other path calls `notify` from a render body, no error surfaces on
  // 19.0/19.1 — the stale read silently ships to production.
  useEffect(() => notify(quoteFromCache), [quoteId])
}
```
Why it fails: the wrapper bypasses the §4 version check, so the team ships `useEffectEvent` usage without knowing whether the deployed React actually enforces the effect-only rule (19.0/19.1 differ from 19.2). A render-path misuse that would throw on 19.2 runs unguarded on earlier 19.x, producing stale reads that surface in production, not at the call site. The complex-right wrapper reads the current fn through a ref (`ref.current` is always fresh) and only trusts the `useEffectEvent` handle when `React.version` ≥ 19.2 — enforcement is verified, not assumed.
