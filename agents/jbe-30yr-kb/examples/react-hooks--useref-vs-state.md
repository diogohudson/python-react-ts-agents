# jbe-30yr examples — react-hooks.md § useRef vs State

### §1 — Use useState for information that must be displayed on the screen, because state changes trigger a re-render

**Simple — right**
```tsx
import { useState } from "react"

export function Counter() {
  const [count, setCount] = useState(0)
  return (
    <button onClick={() => setCount((c) => c + 1)}>
      Clicks: {count}
    </button>
  )
}
```

**Simple — wrong** — violates: "Storing UI-facing values in a ref updates silently without re-rendering, so the screen never reflects the change."
```tsx
import { useRef } from "react"

export function Counter() {
  const countRef = useRef(0)
  return (
    <button onClick={() => { countRef.current += 1 }}>
      Clicks: {countRef.current}
    </button>
  )
}
```
Why it fails: `countRef.current` is rendered into JSX, but mutating it does not schedule a re-render. The user clicks, the ref increments, yet the label stays frozen at its initial render value because React never learns the display-dependent value changed. Any value that appears on screen must live in `useState`.

**Complex — right**
```tsx
// ui/src/features/insights/components/ai-chat.tsx
// The message list height and the input value are UI-facing: state.
import { useState, useRef, useEffect } from "react"
import { useTranslation } from "react-i18next"

export function AIChat({ messages, onSend }: {
  messages: { id: string; role: "user" | "ai"; content: string; responseType?: string }[]
  onSend: (content: string) => void
}) {
  const { t } = useTranslation("insights")
  const [input, setInput] = useState("") // screen-facing -> useState
  const scrollRef = useRef<HTMLDivElement>(null) // DOM handle -> useRef (see §3/§4)

  const handleSend = () => {
    const trimmed = input.trim()
    if (!trimmed) return
    onSend(trimmed)
    setInput("") // visible typed text -> setState so the box clears on screen
  }

  return (
    <div className="flex h-full flex-col">
      <div ref={scrollRef} className="flex-1 space-y-3 overflow-y-auto px-4 py-3">
        {messages.map((msg) => (
          <div key={msg.id} role={msg.role} className="text-sm">{msg.content}</div>
        ))}
      </div>
      <textarea
        value={input}
        onChange={(e) => setInput(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) handleSend()
        }}
        className="border-border text-sm"
      />
    </div>
  )
}
```

**Complex — wrong**
```tsx
// Same screen but the typed input is now a ref: the visible box never updates.
import { useRef } from "react"

export function AIChatBad({ messages, onSend }: {
  messages: { id: string; role: "user" | "ai"; content: string }[]
  onSend: (content: string) => void
}) {
  const inputRef = useRef("")

  // eslint-disable-next-line @typescript-eslint/no-unused-vars
  const scrollRef = useRef<HTMLDivElement>(null)

  const handleSend = () => {
    if (!inputRef.current) return
    onSend(inputRef.current)
    inputRef.current = "" // mutates ref, no re-render fired
  }

  return (
    <div className="flex h-full flex-col">
      <div className="flex-1 overflow-y-auto px-4 py-3">
        {messages.map((msg) => (
          <div className="text-sm">{msg.content}</div>
        ))}
      </div>
      <textarea
        aria-label="message"
        defaultValue={""}
        onChange={(e) => { inputRef.current = e.target.value }}
        className="border-border text-sm"
      />
    </div>
  )
}
```
Why it fails: the `textarea` is uncontrolled (`defaultValue`, no `value`), so nothing drives React to re-render when `inputRef.current` changes — the typed characters vanish from the user's view the instant `handleSend` clears the ref, and the box never shows what was typed. Because the input's visible text is UI state, it must be `useState`, not a ref.

### §2 — Use useRef for values you need to persist across renders and change without triggering a re-render, such as interval IDs or mutable handles

**Simple — right**
```tsx
import { useRef, useEffect } from "react"

export function Spinner() {
  const intervalRef = useRef<number | null>(null)

  useEffect(() => {
    intervalRef.current = window.setInterval(() => {
      // network poll / heartbeat — nothing visible needs a re-render per tick
    }, 1000)
    return () => {
      if (intervalRef.current !== null) window.clearInterval(intervalRef.current)
    }
  }, [])

  return <div role="status" className="text-sm">Polling every second…</div>
}
```

**Simple — wrong** — violates: "Tracking a timer or mutable handle in state re-renders on every tick for no user-visible reason."
```tsx
import { useState, useEffect } from "react"

export function SpinnerBad() {
  const [intervalId, setIntervalId] = useState<number | null>(null)

  useEffect(() => {
    const id = window.setInterval(() => {
      // poll logic — nothing changes on screen
    }, 1000)
    setIntervalId(id) // each tick/assignment schedules a re-render unnecessarily
    return () => window.clearInterval(id)
  }, [])

  return <div className="text-sm">Polling every second…</div>
}
```
Why it fails: the interval id is a plumbing handle, not display data. Storing it in `useState` means the component re-renders whenever the id is set, even though nothing visible changed — wasted renders with no user-facing benefit. A ref persists the handle across renders without ever triggering one.

**Complex — right**
```tsx
// ui/src/features/insights/components/ai-chat.tsx (msgCountRef)
// A "seen message count" used only for an Effect's change detection: persist, don't render.
import { useState, useRef, useEffect } from "react"

export function MessageList({ messages }: {
  messages: { id: string; role: "user" | "ai"; content: string }[]
}) {
  const scrollRef = useRef<HTMLDivElement>(null)
  const msgCountRef = useRef(messages.length) // mutable handle, never rendered

  useEffect(() => {
    if (messages.length > msgCountRef.current) {
      msgCountRef.current = messages.length
      if (scrollRef.current) {
        scrollRef.current.scrollTop = scrollRef.current.scrollHeight
      }
    }
  }, [messages])

  return (
    <div ref={scrollRef} className="h-full space-y-3 overflow-y-auto px-4 py-3">
      {messages.map((msg) => (
        <div key={msg.id} className="text-sm">{msg.content}</div>
      ))}
    </div>
  )
}
```

**Complex — wrong**
```tsx
// scroll-trigger logic re-expressed with the counter in state: re-renders on every message.
import { useState, useRef, useEffect } from "react"

export function MessageListBad({ messages }: {
  messages: { id: string; role: "user" | "ai"; content: string }[]
}) {
  const scrollRef = useRef<HTMLDivElement>(null)
  const [seenCount, setSeenCount] = useState(messages.length) // displayed nowhere!

  useEffect(() => {
    if (messages.length > seenCount) {
      setSeenCount(messages.length) // forces a full re-render to record a non-UI fact
      if (scrollRef.current) {
        scrollRef.current.scrollTop = scrollRef.current.scrollHeight
      }
    }
  }, [messages, seenCount])

  return (
    <div ref={scrollRef} className="h-full space-y-3 overflow-y-auto px-4 py-3">
      {messages.map((msg) => (
        <div key={msg.id} className="text-sm">{msg.content}</div>
      ))}
    </div>
  )
}
```
Why it fails: `seenCount` is a pure bookkeeping value that appears nowhere in the JSX, yet it lives in `useState`, so every message arrival triggers `setSeenCount` and a re-render — and because `seenCount` is now a dependency of the Effect, the read of latest state circularly re-runs the code that mutates it. This is exactly the interval-handle case: a persistent mutable handle (`useRef`) is required, and `useState` is wrong when the value has no screen representation.

### §3 — Read or write ref.current only in event handlers or Effects, never during the render body

**Simple — right**
```tsx
import { useRef, useEffect, useState } from "react"

export function FocusButton() {
  const inputRef = useRef<HTMLInputElement>(null)
  const [started, setStarted] = useState(false)

  useEffect(() => {
    if (!started) return
    inputRef.current?.focus() // DOM mutation happens after mount, in an Effect
  }, [started])

  return (
    <>
      <button onClick={() => setStarted(true)}>Start</button>
      {started && <input ref={inputRef} className="border" />}
    </>
  )
}
```

**Simple — wrong** — violates: "Reading or writing `myRef.current` inside the component body breaks the purity expectations of rendering."
```tsx
import { useRef } from "react"

export function BadValue() {
  const savedRef = useRef(0)
  savedRef.current = savedRef.current + 1 // WRONG: write during the render body
  return <div>render count: {savedRef.current}</div>
}
```
Why it fails: mutating `ref.current` during the render body is a side effect inside a pure render — the component no longer renders the same output for identical inputs, and React does not preserve such updates across renders. The value may be reset, over-written, or double-applied under StrictMode, so the render diverges from the intended state. Any `ref.current` read/write must live in an event handler or an Effect.

**Complex — right**
```tsx
// ui/src/features/insights/components/ai-chat.tsx (matches ui/src/.../ai-chat.tsx:84-91)
// ref.current is read/written only inside the Effect, never in the render body.
import { useRef, useEffect } from "react"

export function AutoScrollList({ messages }: {
  messages: { id: string; content: string; role: "user" | "ai" }[]
}) {
  const scrollRef = useRef<HTMLDivElement>(null)

  // read+write ref.current ONLY inside the Effect:
  useEffect(() => {
    if (scrollRef.current) {
      scrollRef.current.scrollTop = scrollRef.current.scrollHeight
    }
  }, [messages])

  return (
    <div ref={scrollRef} className="h-full space-y-2 overflow-y-auto px-4 py-3">
      {messages.map((m) => (
        <div key={m.id} className="text-sm">{m.content}</div>
      ))}
    </div>
  )
}
```

**Complex — wrong**
```tsx
// ref.current mutated during the render body -> impure render + lost update on re-render.
import { useRef } from "react"

export function AutoScrollListBad({ messages }: {
  messages: { id: string; content: string; role: "user" | "ai" }[]
}) {
  const scrollRef = useRef<HTMLDivElement>(null)
  const lastIdRef = useRef("")

  // WRONG: performed synchronously during render
  if (lastIdRef.current !== messages[0]?.id) {
    lastIdRef.current = messages[0]?.id
    if (scrollRef.current) {
      scrollRef.current.scrollTop = scrollRef.current.scrollHeight
    }
  }

  return (
    <div ref={scrollRef} className="h-full space-y-2 overflow-y-auto px-4 py-3">
      {messages.map((m) => (
        <div key={m.id} className="text-sm">{m.content}</div>
      ))}
    </div>
  )
}
```
Why it fails: the `ref.current` writes and the DOM scroll happen inline in the render body. Rendering is supposed to be pure and idempotent, but this mutation reads and mutates `lastIdRef` on every render — under StrictMode's double-invoke the scroll fires mid-render with a not-yet-attached `scrollRef.current` (null before mount), and React does not preserve the change across renders, so the auto-scroll is unreliable. The same logic moved into `useEffect` (as in the Complex-right version) runs only after commit, where the ref is attached and the mutation belongs.

### §4 — Attach a ref to a DOM node and read node-style mutations such as focus or scroll from event handlers or Effects after mount

**Simple — right**
```tsx
import { useRef } from "react"

export function SearchBox() {
  const inputRef = useRef<HTMLInputElement>(null)
  return (
    <>
      <button onClick={() => inputRef.current?.focus()}>Focus</button>
      <input ref={inputRef} placeholder="Search" />
    </>
  )
}
```

**Simple — wrong** — violates: "Trying to read a DOM ref.current as a value rendered into JSX is invalid because it is null before mount."
```tsx
import { useRef } from "react"

export function SearchBoxBad() {
  const inputRef = useRef<HTMLInputElement>(null)
  return (
    <>
      <button onClick={() => {}}>Focus</button>
      <input ref={inputRef} placeholder={`width=${inputRef.current?.offsetWidth ?? "?"}`} />
    </>
  )
}
```
Why it fails: `inputRef.current` is `null` during the first render — the element is not yet attached to the DOM when the JSX is evaluated. Using the ref's value inside JSX renders nothing (`null`) or a placeholder, because the DOM node does not exist at render time. Node-style reads (focus, scroll, bounding box) must happen after mount, in an event handler or an Effect.

**Complex — right**
```tsx
// ui/src/features/insights/components/ai-chat.tsx (scrollRef as a DOM node, ui/src/.../ai-chat.tsx:78,114)
// ref is attached to <div> and its node-style scrollTop/scrollHeight are read in an Effect after mount.
import { useRef, useEffect } from "react"

export function TerminalLog({ lines }: { lines: string[] }) {
  const logRef = useRef<HTMLDivElement>(null)

  // Node-style read is legal here: the ref is attached and the Effect runs after commit.
  useEffect(() => {
    if (logRef.current) {
      logRef.current.scrollTop = logRef.current.scrollHeight
    }
  }, [lines])

  return (
    <div
      ref={logRef}
      className="max-h-64 space-y-1 overflow-y-auto rounded-md border bg-muted p-3 font-mono text-xs"
    >
      {lines.map((line, i) => (
        <p key={i}>{line}</p>
      ))}
    </div>
  )
}
```

**Complex — wrong**
```tsx
// Scroll position read during render and rendered as if it were a data value.
import { useRef } from "react"

export function TerminalLogBad({ lines }: { lines: string[] }) {
  const logRef = useRef<HTMLDivElement>(null)

  return (
    <div
      ref={logRef}
      className="max-h-64 space-y-1 overflow-y-auto rounded-md border bg-muted p-3 font-mono text-xs"
    >
      {/* reading the DOM node's state while rendering is invalid: null before mount */}
      <span className="text-[10px] text-muted-foreground">
        scrolled: {logRef.current?.scrollTop ?? 0}px
      </span>
      {lines.map((line, i) => (
        <p key={i}>{line}</p>
      ))}
    </div>
  )
}
```
Why it fails: `logRef.current` is `null` for the entire first render — the `<div>` is only attached to the DOM after React commits the output, so `logRef.current?.scrollTop` always yields `0` (the null guard) and the rendered "scroll position" is frozen and never updates. Node-style reads like `scrollTop`/`scrollHeight` can only be trusted from a handler (after interaction) or from an Effect (after mount), never while the JSX that mounts the node is being evaluated.

### §5 — Forward a ref explicitly when a custom component should expose its inner DOM node

**Simple — right**
```tsx
import { forwardRef, useRef, type InputHTMLAttributes } from "react"

type Props = InputHTMLAttributes<HTMLInputElement> & { label: string }

const LabeledInput = forwardRef<HTMLInputElement, Props>(({ label, ...rest }, ref) => (
  <label className="block">
    <span className="text-sm">{label}</span>
    <input ref={ref} {...rest} className="border" />
  </label>
))
LabeledInput.displayName = "LabeledInput"

export function Form() {
  const inputRef = useRef<HTMLInputElement>(null)
  return (
    <>
      <button onClick={() => inputRef.current?.focus()}>Focus</button>
      <LabeledInput label="Email" ref={inputRef} />
    </>
  )
}
```

**Simple — wrong** — violates: "Passing ref to a custom component ... fails unless the component forwardRefs that node; without an explicit forwardRef, ref is not connected to any DOM node."
```tsx
import { useRef } from "react"

// No forwardRef: the `ref` prop lands on the function component, not on <input>.
function LabeledInput({ label }: { label: string }) {
  return (
    <label className="block">
      <span>{label}</span>
      <input className="border" />
    </label>
  )
}

export function FormBad() {
  const inputRef = useRef<HTMLInputElement>(null)
  return (
    <>
      <button onClick={() => inputRef.current?.focus()}>Focus</button>
      <LabeledInput label="Email" ref={inputRef} />
    </>
  )
}
```
Why it fails: `<LabeledInput ref={inputRef}>` passes `ref` as a plain prop to a function component that never receives or binds it — the `ref` stays disconnected from the inner `<input>`, so `inputRef.current` is `null` and the focus call is a silent no-op. A component only receives a forwarded ref when it is wrapped in `forwardRef` (or exposes the `ref` via React 19's ref-as-prop), forwarding the node it wants to expose.

**Complex — right**
```tsx
// ui/src/features/clients/components/client-create-dialog.tsx + the ClientForm child
// A dialog holds a ref to a custom ClientForm (typed ClientFormHandle) and calls it
// imperatively — the child must forwardRef / expose a handle for the parent to reach.
import { useRef, useState } from "react"
import { ClientForm, type ClientFormHandle, type ClientFormValues } from "../components/client-form"

export function ClientCreateDialog({ onSubmit }: {
  onSubmit: (values: ClientFormValues) => Promise<void>
}) {
  const [open, setOpen] = useState(false)
  const formRef = useRef<ClientFormHandle>(null) // handle to the custom form child

  const handleSave = async () => {
    // Imperative call into the forwardRef'd child (validates + submits via the handle).
    const ok = await formRef.current?.submit?.()
    if (ok) setOpen(false)
  }

  return (
    <div>
      <button onClick={() => setOpen(true)}>New client</button>
      {open && (
        <ClientForm
          ref={formRef}            // reaches the inner form only because it forwards the ref
          onSubmit={onSubmit}
        />
      )}
      <button onClick={handleSave}>Save</button>
    </div>
  )
}
```
```tsx
// ui/src/features/clients/components/client-form.tsx (child that forwards its handle)
import { forwardRef, useRef, useImperativeHandle } from "react"
import { useForm } from "react-hook-form"
import { z } from "zod"
import { zodResolver } from "@hookform/resolvers/zod"

const schema = z.object({
  name: z.string().min(1),
  email: z.string().email(),
})
export type ClientFormValues = z.infer<typeof schema>

export interface ClientFormHandle {
  submit: () => Promise<boolean>
}

export const ClientForm = forwardRef<ClientFormHandle, { onSubmit: (v: ClientFormValues) => Promise<void> }>(
  function ClientForm({ onSubmit }, ref) {
    const { register, handleSubmit } = useForm<ClientFormValues>({
      resolver: zodResolver(schema),
    })

    useImperativeHandle(ref, () => ({
      // Expose the imperative submit that the parent's ref can call.
      submit: async () => handleSubmit(onSubmit)()
    }), [handleSubmit, onSubmit])

    return (
      <form className="space-y-3">
        <input {...register("name")} placeholder="Company name" className="border" />
        <input {...register("email")} placeholder="Email" className="border" />
      </form>
    )
  },
)
ClientForm.displayName = "ClientForm"
```

**Complex — wrong**
```tsx
// The custom ClientForm does NOT forwardRef / expose a handle: the parent ref is ignored.
import { useRef, useState } from "react"
import { useForm } from "react-hook-form"
import { z } from "zod"
import { zodResolver } from "@hookform/resolvers/zod"

const schema = z.object({ name: z.string().min(1) })

function ClientFormNoRef({ onSubmit }: { onSubmit: (v: { name: string }) => Promise<void> }) {
  const { register, handleSubmit } = useForm<{ name: string }>({
    resolver: zodResolver(schema),
  })
  return (
    <form className="space-y-3" onSubmit={handleSubmit(onSubmit)}>
      <input {...register("name")} placeholder="Company name" className="border" />
    </form>
  )
}

export function ClientCreateDialogBad() {
  const [open, setOpen] = useState(false)
  const formRef = useRef<{ submit: () => Promise<boolean> }>(null) // typed handle, never bound

  const handleSave = async () => {
    const ok = await formRef.current?.submit?.()
    if (ok) setOpen(false)
  }

  return (
    <div>
      <button onClick={() => setOpen(true)}>New client</button>
      {open && (
        <ClientFormNoRef
          ref={formRef as never} // ref lands on the function component, not on any DOM/form node
          onSubmit={async () => {}}
        />
      )}
      <button onClick={handleSave}>Save</button>
    </div>
  )
}
```
Why it fails: `ClientFormNoRef` is a plain function component that never `forwardRef`s — or exposes — its inner form, so `<ClientFormNoRef ref={formRef}>` never binds `formRef.current` to anything. The imperative `submit()` call in `handleSave` hits `undefined` and the guard `?.` silently swallows it, so the "Save" button appears to do nothing. For a ref to reach a custom component's inner DOM node (or an imperative handle), the child must `forwardRef` it — as the `ClientForm` does with `useImperativeHandle` in the Complex-right version.
