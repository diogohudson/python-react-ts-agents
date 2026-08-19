# jbe-30yr examples — gotchas.md § react19-forwardref-ref-as-prop

Topic: **React 19 — forwardRef deprecation and ref-as-prop** — 4 rules. Stack used in Complex examples: React 19.2, Vite 8, TS 6, Tailwind 4, TanStack Query 5. The project is on `react@^19.2.4` (`ui/package.json:82` and `landing_page/package.json:31`), where `ref` is a plain prop and `forwardRef` is deprecated.

### §1 — In React 19, receive ref as a normal prop and forward it directly — do not wrap the component in forwardRef.

**Simple — right**
```tsx
// React 19: `ref` is just another prop. Declare it and forward it.
function MyInput({ ref, label }: { ref: Ref<HTMLInputElement>; label: string }) {
  return (
    <label>
      {label}
      <input ref={ref} />
    </label>
  )
}
```

**Simple — wrong** — violates: "receive ref as a normal prop and forward it directly — do not wrap the component in forwardRef."
```tsx
import { forwardRef } from "react"

const MyInput = forwardRef<HTMLInputElement, { label: string }>(function MyInput(
  { label },
  ref,
) {
  return (
    <label>
      {label}
      <input ref={ref} />
    </label>
  )
})
```
Why it fails: in React 19 `ref` is already delivered to a function component as an ordinary prop, so the `forwardRef` wrapper is pure boilerplate. Calling `forwardRef` here buys nothing except an extra component layer and a second indirection in the ref chain; the same input can be written with a plain `function MyInput({ ref, label })`. The rule instructs dropping `forwardRef` outright, so this React-18-era shape is the exact form to avoid.

**Complex — right**
```tsx
// ui/src/shared/ui/password-input.tsx — the React 19 ref-as-prop form.
// `ref` is a plain prop threaded straight onto the inner native input.
import { useState, type ComponentProps, type Ref } from "react"
import { Eye, EyeOff } from "lucide-react"
import { useTranslation } from "react-i18next"
import { Input } from "@/shared/ui/input"        // also a ref-as-prop component
import { Button } from "@/shared/ui/button"
import { cn } from "@/shared/lib/utils"

type PasswordInputProps = Omit<ComponentProps<"input">, "type"> & {
  ref?: Ref<HTMLInputElement>
}

export function PasswordInput({ ref, className, ...props }: PasswordInputProps) {
  const [visible, setVisible] = useState(false)
  const { t } = useTranslation()
  return (
    <div className="relative">
      <Input
        ref={ref}
        type={visible ? "text" : "password"}
        className={cn("pr-10", className)}
        {...props}
      />
      <Button
        onClick={() => setVisible((v) => !v)}
        aria-pressed={visible}
        aria-label={visible ? t("auth:login.password_hide") : t("auth:login.password_show")}
        className="absolute right-2 top-1/2 -translate-y-1/2 ..."
      >
        {visible ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
      </Button>
    </div>
  )
}
```

**Complex — wrong**
```tsx
// ui/src/features/auth/components/password-input.tsx:22-48 — the live React 18
// forwardRef form the codebase still carries (React 19.2 makes it redundant).
import * as React from "react"
import { Eye, EyeOff } from "lucide-react"
import { useTranslation } from "react-i18next"
import { Input } from "@/shared/ui/input"
import { Button } from "@/shared/ui/button"
import { cn } from "@/shared/lib/utils"

export const PasswordInput = React.forwardRef<
  HTMLInputElement,
  Omit<React.ComponentProps<"input">, "type">
>(function PasswordInput({ className, ...props }, ref) {
  const [visible, setVisible] = React.useState(false)
  const { t } = useTranslation()
  return (
    <div className="relative">
      <Input ref={ref} type={visible ? "text" : "password"} className={cn("pr-10", className)} {...props} />
      <Button onClick={() => setVisible((v) => !v)} aria-pressed={visible} ...>
        {visible ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
      </Button>
    </div>
  )
})
```
Why it fails: on React 19 a forward-looking rewrite is a plain function that takes `ref` as a prop (`function PasswordInput({ ref, className, ...props })`). The current `React.forwardRef<HTMLInputElement, Omit<React.ComponentProps<"input">, "type">>(...)` wrapper still works because React 19 keeps a legacy backward-compat path, but it is deprecated, bloats the type signature, and contradicts §1's directive to receive `ref` as a normal prop. The modern form is shorter, types `ref` directly alongside the other props, and removes the extra forward layer — which is why the §1 detection grep flags every `forwardRef(` in `src/`.

### §2 — Treat forwardRef as deprecated and plan removal — it is no longer necessary as of React 19.

**Simple — right**
```tsx
// No forwardRef import at all. A forward-only presentational shell.
function Tooltip({ ref, children }: { ref: Ref<HTMLDivElement>; children: ReactNode }) {
  return <div ref={ref} role="tooltip">{children}</div>
}
```

**Simple — wrong** — violates: "Treat forwardRef as deprecated and plan removal — it is no longer necessary as of React 19."
```tsx
import { forwardRef } from "react"

// Kept "just in case" — still wrapping even though nothing needs a legacy ref bridge.
const Tooltip = forwardRef<HTMLDivElement, { children: ReactNode }>(function Tooltip(
  { children },
  ref,
) {
  return <div ref={ref} role="tooltip">{children}</div>
})
```
Why it fails: the wrapper is deprecated React-18 scaffolding kept out of inertia. Because React 19 passes `ref` as a prop, `forwardRef` does nothing here — the component is a pure forward, so removing the import and writing `function Tooltip({ ref, children })` is a zero-risk cleanup. Keeping it leaves deprecated surface in the tree (`displayName`, the second render argument) and gives the §2 "plan removal" migration homework for later. Treat it as dead weight and delete it now.

**Complex — right**
```tsx
// ui/src/shared/ui/card.tsx — cards are pure presentational shells with no
// legacy ref bridge; the modern form declares `ref` as a normal prop (or
// forwards via the shared helper) and drops forwardRef entirely.
import type { Ref, HTMLAttributes } from "react"
import { cn } from "@/shared/lib/utils"

export function Card({ ref, className, ...props }: HTMLAttributes<HTMLDivElement> & { ref?: Ref<HTMLDivElement> }) {
  return <div ref={ref} data-slot="card" className={cn("rounded-xl border ...", className)} {...props} />
}

export const CardHeader = forwardRedundantPlaceholder // moved to §1-style prop form
```

**Complex — wrong**
```tsx
// ui/src/shared/ui/card.tsx:5-21 — the deprecated form still on the branch.
// Every one of these 10+ shared primitives wraps forwardRef for the same prop.
import * as React from "react"

const Card = React.forwardRef<HTMLDivElement, React.HTMLAttributes<HTMLDivElement>>(
  function Card({ className, ...props }, ref) {
    return <div ref={ref} data-slot="card" className={cn("rounded-xl border bg-card ...", className)} {...props} />
  },
)
const CardHeader = React.forwardRef<HTMLDivElement, React.HTMLAttributes<HTMLDivElement>>(
  function CardHeader({ className, ...props }, ref) {
    return <div ref={ref} data-slot="card-header" className={cn("flex flex-col ...", className)} {...props} />
  },
)
```
Why it fails: this is deprecated surface that React 19 makes redundant. Each `React.forwardRef<HTMLDivElement, React.HTMLAttributes<HTMLDivElement>>(({ className, ...props }, ref) => ...)` re-typing a native `div` ref is pure boilerplate; the replacement is a one-line `function Card({ ref, className, ...props })` where `ref` is a typed prop, and a codemod can do the whole file in one pass. §2 is a planning directive: keep a migration list and strip `forwardRef` everywhere it adds no legacy bridge, starting with these pure-foward primitives, rather than leaving the deprecated API accreted across 10+ shared UI files.

### §3 — Expose only a limited imperative surface with useImperativeHandle instead of leaking the whole DOM node via ref.

**Simple — right**
```tsx
// Ask parent for an imperative handle that exposes only what it may call.
import { forwardRef, useImperativeHandle, useRef } from "react"

type SearchHandle = { focus(): void }

const MySearch = forwardRef<SearchHandle>(function MySearch(_, ref) {
  const inputRef = useRef<HTMLInputElement>(null)
  useImperativeHandle(ref, () => ({
    focus() {
      inputRef.current?.focus()
    },
  }))
  return <input ref={inputRef} />
})
```

**Simple — wrong** — violates: "Expose only a limited imperative surface with useImperativeHandle instead of leaking the whole DOM node via ref."
```tsx
import { forwardRef } from "react"

// Hands the entire <input> node to the parent — everything is reachable.
const MySearch = forwardRef<HTMLInputElement>(function MySearch(_, ref) {
  return <input ref={ref} />
})
```
Why it fails: the parent now holds a raw `HTMLInputElement`, so it can invoke every DOM method on it — `focus()`, but also `blur()`, `value`, `select()`, `setSelectionRange()`, even mutate attributes — bypassing the component's own invariants. When the component later gains real logic (network results, disabled state), leaking the node means the parent can drive it in ways the component didn't design for. §3 says to publish a narrow `{ focus() }`-style handle via `useImperativeHandle` and keep the DOM node private, so future changes to the backing DOM stay a private detail rather than a public contract.

**Complex — right**
```tsx
// ui/src/features/clients/components/client-form.tsx:74-101 — a limited
// imperative surface. The parent gets ONE method (setFieldError), never the
// whole react-hook-form internals or the DOM.
import { forwardRef, useImperativeHandle, useMemo } from "react"
import { useZodForm } from "@/shared/lib/rhf"
import { buildClientFormSchema, type ClientFormValues } from "./client-form.schema"

export interface ClientFormHandle {
  setFieldError: (field: string, message: string) => void
}

export const ClientForm = forwardRef<ClientFormHandle, ClientFormProps>(function ClientForm(
  { defaultValues, onSubmit, ...children },
  ref,
) {
  const { t } = useTranslation("clients")
  const schema = useMemo(() => buildClientFormSchema(t), [t])
  const form = useZodForm<ClientFormValues>(schema, { defaultValues })

  useImperativeHandle(ref, () => ({
    // The ONLY thing a parent may ask the form to do imperatively.
    setFieldError: (field: string, message: string) => {
      form.setError(field as FieldPath<ClientFormValues>, { type: "server", message })
    },
  }))

  return <form onSubmit={form.handleSubmit(onSubmit)}>{/* fields */}</form>
})
```

**Complex — wrong**
```tsx
// ui/src/features/clients/components/client-form.tsx:78 — hypothetical leak:
// expose the raw react-hook-form instance (or a DOM node) instead of a handle.
import { forwardRef } from "react"

export const ClientForm = forwardRef<UseFormReturn<ClientFormValues>, ClientFormProps>(
  function ClientForm(props, form) {
    return <FormProvider {...{ form, ...props }}>{/* fields */}</FormProvider>
  },
)
```
Why it fails: handing the full `UseFormReturn` to the parent opens the entire react-hook-form controller — `setValue`, `reset`, `watch`, `trigger`, `getValues`, `handleSubmit` — all reachable from outside the component. That defeats the component boundary: a parent could `form.reset()` or `form.setValue()` in ways the form's own orchestration (cross-field sync, ZIP auto-fill at `client-form.tsx:113`) was never built to survive, producing inconsistent state the component can't defend against. §3's `useImperativeHandle` surrogate is what keeps the parent to a single curated `setFieldError(field, message)` contract, so internal state transitions stay encapsulated.

### §4 — Forward ref through multiple intermediate components as an ordinary prop, since it is not special anymore in React 19.

**Simple — right**
```tsx
// `ref` travels through two HOC-ish wrappers as a plain prop.
function FieldShell({ ref, children }: { ref: Ref<HTMLInputElement>; children: ReactNode }) {
  return <div className="field">{children}</div>
}

function Field({ ref, ...props }: ComponentProps<"input"> & { ref?: Ref<HTMLInputElement> }) {
  return <FieldShell><input ref={ref} {...props} /></FieldShell>
}
```

**Simple — wrong** — violates: "Forward ref through multiple intermediate components as an ordinary prop, since it is not special anymore in React 19."
```tsx
import { forwardRef } from "react"

// React-18 style double-forward wrapper at every hop.
const FieldShell = forwardRef<HTMLInputElement, { children: ReactNode }>(function FieldShell(
  { children },
  ref,
) {
  return <div className="field">{children}</div>
})

const Field = forwardRef<HTMLInputElement, ComponentProps<"input">>(function Field(
  { ...props },
  ref,
) {
  return <FieldShell ref={ref}><input {...props} /></FieldShell>
})
```
Why it fails: each intermediate proxy reaches for the special `forwardRef` + second-arg pattern, turning a trivial prop thread into nested wrappers with duplicated generic types (`forwardRef<HTMLInputElement, ...>` twice). In React 19 `ref` is not special, so the intermediate components can simply accept it — and intentionally ignore it at `FieldShell` since the shell never attaches it to a DOM node — and pass it along. The wrapper-free version (`function Field({ ref, ...props })`) is shorter, has one source of truth for the ref type, and makes the multi-hop chain trivial to trace.

**Complex — right**
```tsx
// ui/src/features/auth/components/password-input.tsx — the modern multi-hop
// chain: PasswordInput receives `ref` as a prop and forwards it one hop to
// the shared <Input>, which forwards it one hop to the native <input>.
// No forwardRef at any of the three hops.
import { useState, type ComponentProps, type Ref } from "react"
import { Eye, EyeOff } from "lucide-react"
import { Input } from "@/shared/ui/input"

type PasswordInputProps = Omit<ComponentProps<"input">, "type"> & { ref?: Ref<HTMLInputElement> }

export function PasswordInput({ ref, ...props }: PasswordInputProps) {
  const [visible, setVisible] = useState(false)
  return (
    <div className="relative">
      <Input ref={ref} type={visible ? "text" : "password"} {...props} /> {/* hop 1 */}
    </div>
  )
}

// ui/src/shared/ui/input.tsx — hop 2: Input forwards its own `ref` prop down.
export function Input({ ref, className, type, ...props }: InputProps) {
  return <input ref={ref} type={type} className={cn(...)} {...props} />
}
```

**Complex — wrong**
```tsx
// ui/src/features/auth/components/password-input.tsx:22-48 + the shared Input
// — legacy forwardRef threaded across both hops (the current codebase shape).
import * as React from "react"

const PasswordInput = React.forwardRef<HTMLInputElement, Omit<React.ComponentProps<"input">, "type">>(
  function PasswordInput({ className, ...props }, ref) {
    return (
      <div className="relative">
        <Input ref={ref} type="password" className={cn("pr-10", className)} {...props} />
      </div>
    )
  },
)

// ui/src/shared/ui/input.tsx
const Input = React.forwardRef<HTMLInputElement, InputProps>(function Input(
  { className, type, ...props },
  ref,
) {
  return <input ref={ref} type={type} className={cn(...)} {...props} />
})
```
Why it fails: `ref` is special-cased at every layer — `React.forwardRef<HTMLInputElement, ...>` at `PasswordInput` and again at `Input` — so the ref traverses the chain through the deprecated bridge instead of an ordinary prop. Both wrappers are redundant on React 19.2: `PasswordInput` can declare `ref` in its props and pass it straight to `<Input ref={ref} ...>`, and `Input` can declare `ref` and forward it to `<input ref={ref} ...>` with no `forwardRef`, no second render argument, and one explicit `ref?: Ref<HTMLInputElement>` type per component. The deprecated bridge adds a wrapper and a secret second argument at each hop, making the multi-component ref chain harder to grep and migrate than the plain-prop form §4 prescribes.
