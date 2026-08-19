# jbe-30yr examples — typescript.md § react-and-typescript

Stack for all Complex examples: React 19, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI primitives. Read the real project code where cited.

### §1 — Accept a ref as a plain prop in a function component (React 19) typed as `React.Ref<HTMLInputElement>` or `React.RefObject<HTMLInputElement>`, destructuring it directly — no `forwardRef` needed.
**Simple — right**
```tsx
function NameInput({ ref }: { ref?: React.Ref<HTMLInputElement> }) {
  return <input ref={ref} />
}
```
**Simple — wrong** — violates: "no `forwardRef` needed"
```tsx
const NameInput = React.forwardRef<HTMLInputElement, { placeholder?: string }>(
  ({ placeholder }, ref) => <input ref={ref} placeholder={placeholder} />
)
```
Why it fails: This is the React 18 pattern. `forwardRef` double-wraps the component, adds a `displayName`-handling ceremony, and is now redundant in React 19 — refs are just another prop. The detraction grep `forwardRef|ForwardRefExoticComponent` flags it as legacy. In React 19 a parent `<NameInput ref={someRef} />` works identically with the plain function that destructures `ref`.
**Complex — right**
```tsx
// ui/src/features/quotes/components/EditableDetailRow.tsx:21-24, 31-34 — the real React 19 ref-as-prop component
interface EditableDetailRowProps
  extends Omit<React.TextareaHTMLAttributes<HTMLTextAreaElement>, "value" | "onChange"> {
  value: string
  onCommit: (s: string) => void
  debounceMs?: number
  ref?: React.Ref<HTMLTextAreaElement>
}

export function EditableDetailRow({
  value, onCommit, debounceMs = 250, onFocus, onBlur, ref, className, ...rest
}: EditableDetailRowProps) {
  return (
    <Textarea {...rest} ref={ref} value={local} onChange={/* debounce logic */} />
  )
}
```
Why it fails: none — this is the pattern to copy. `EditableDetailRow` declares `ref?: React.Ref<HTMLTextAreaElement>` (`:20`), destructures it straight off the props object at the signature (`:31`), and forwards it to the inner `Textarea` (`ref={ref}` at `:38`). There is no `forwardRef` anywhere. The `text-sm` Textarea wrapper the row reads as `{...rest}` + `ref` keeps the full native textarea prop surface, including the ref, flowing through.
**Complex — wrong**
```tsx
// ui/src/features/auth/components/password-input.tsx:28-29 — the legacy wrapper still in the tree (React 18 style)
export const PasswordInput = React.forwardRef<
  HTMLInputElement,
  Omit<React.ComponentProps<"input">, "type">
>(function PasswordInput({ className, ...props }, ref) {
  const [visible, setVisible] = React.useState(false)
  return (
    <div className="relative">
      <Input ref={ref} type={visible ? "text" : "password"} className={cn("pr-10", className)} {...props} />
      {/* eye toggle button */}
    </div>
  )
})
```
Why it fails: `PasswordInput` still goes through `React.forwardRef<HTMLInputElement, ...>(function PasswordInput(...props, ref))` (`:28-29`). In React 19 the second-render-ref shim and the `ForwardRefExoticComponent` wrapper are unnecessary — the component could be a plain function that destructures `ref` from props exactly like `EditableDetailRow` does. The grep `forwardRef` flags this file as a React 18 holdover that a React 19 codebase should have migrated to the plain-prop form.

### §2 — Type a wrapper around a DOM element with `ComponentPropsWithRef<'input'>` so props include the `ref` prop and spread cleanly.
**Simple — right**
```tsx
type WrapperProps = React.ComponentPropsWithRef<"input">
function LabeledInput(props: WrapperProps) {
  return <input {...props} className="rounded border px-2 py-1" />
}
```
**Simple — wrong** — violates: "props include the `ref` prop and spread cleanly"
```tsx
type WrapperProps = React.ComponentProps<"input">
function LabeledInput(props: WrapperProps) {
  return <input {...props} />
}
```
Why it fails: `ComponentProps<'input'>` omits `ref`, so a caller passing `ref={inputRef}` gets a TypeScript error even though the underlying `<input>` absolutely accepts one. The wrapper promises "all native input props" but silently drops ref from the contract. `ComponentPropsWithRef` is the type that carries ref through the spread.
**Complex — right**
```tsx
// ui/src/shared/ui/input.tsx:6-9 — the real stack: a forwardRef wrapper typed with ComponentProps<'input'>
const Input = React.forwardRef<HTMLInputElement, React.ComponentProps<"input">>(
  ({ className, type, ...props }, ref) => {
    return (
      <input type={type} ref={ref} className={cn(baseClasses, className)} {...props} />
    )
  }
)
Input.displayName = "Input"
export { Input }
```
Why it fails: none — this is the composable wrapper shape. `Input` (`ui/src/shared/ui/input.tsx:6`) types its second prop as `React.ComponentProps<'input'>`, strips `type` so it can gate the `date` branch, keeps the spread `{...props}` for every remaining native attribute, and forwards `ref` explicitly. Consumers get IDE autocomplete of every `input` attribute and can spread the whole thing (e.g. `password-input.tsx:24` uses `Omit<React.ComponentProps<"input">, "type">` to own the toggle while passing everything else through).
**Complex — wrong**
```tsx
// ui/src/features/auth/components/password-input.tsx:24 — wrong if ref were ignored; the ref is shadowed by the inner Input
export const PasswordInput = React.forwardRef<
  HTMLInputElement,
  Omit<React.ComponentProps<"input">, "type">
>(function PasswordInput({ className, ...props }, ref) {
  return (
    <div className="relative">
      {/* If this line dropped ref, the type would still say <input> props but the DOM input would never receive it */}
      <Input type={visible ? "text" : "password"} className={cn("pr-10", className)} {...props} />
    </div>
  )
})
```
Why it fails: The type is `Omit<React.ComponentProps<'input'>, 'type'>` — if the inner `<Input>` did not receive `ref={ref}`, the wrapper's public type would happily accept a `ref` (via the `React.forwardRef` first type arg) while the actual DOM input never attached to it, and nothing at compile time would catch a missing-forward. The whole point of `ComponentProps(WithRef)` is that the spread must actually forward — dropping `ref` between a correctly-typed wrapper and its DOM node is an untyped runtime gap.

### §3 — Create DOM-element refs with `useRef<HTMLInputElement>(null)` and null-check `.current` (e.g. `inputRef.current?.focus()`) before use, since it is typed `T | null`.
**Simple — right**
```tsx
const inputRef = useRef<HTMLInputElement>(null)
// later, in an effect or handler:
inputRef.current?.focus()
```
**Simple — wrong** — violates: "null-check `.current` ... since it is typed `T | null`"
```tsx
const inputRef = useRef<HTMLInputElement>(null)
inputRef.current.focus() // React.RefObject<HTMLInputElement>.current is possibly null
```
Why it fails: `useRef<HTMLInputElement>(null)` types `.current` as `HTMLInputElement | null`. Dropping the `?.` is a compile error under strictNullChecks; the optional-chaining `?.focus()` is the null-check that both silences the type and guards against the container having unmounted before the cleanup runs.
**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/profile-tab.tsx:27, 136 — a ref-prop null-checked at call site
// prop contract: uploadButtonRef: React.RefObject<HTMLInputElement | null> at :27
<Button
  onClick={() => uploadButtonRef.current?.click() /* :136 — null-checked */ }
  variant="outline"
>
  {t("tenant_settings:profile.upload_logo")}
</Button>
```
Why it fails: none — this is the pattern to copy. `ProfileTab` accepts `uploadButtonRef: React.RefObject<HTMLInputElement | null>` (`ui/src/features/tenant-settings/components/profile-tab.tsx:27`) and triggers the hidden file input with `uploadButtonRef.current?.click()` (`:136`). The `?.` is exactly the §3 null-check on `.current` — before the input has mounted, or in a portal after unmount, `.current` is `null` and the optional chain refuses to crash. Same shape shows in `tag-input.tsx:36` (`inputRef.current?.focus()`) and `import.tsx:153` (`fileInputRef.current?.click()`).
**Complex — wrong**
```tsx
function SomeEditor() {
  const ref = useRef<HTMLTextAreaElement>(null)
  function scrollToEnd() {
    ref.current.scrollTop = ref.current.scrollHeight // No null-check — TS: 'current' is possibly 'null'
  }
  return <Textarea ref={ref} />
}
```
Why it fails: Both reads of `ref.current` on the right side are used without a guard while `useRef<HTMLTextAreaElement>(null)` types them `HTMLTextAreaElement | null`. Under `strictNullChecks` this fails `tsc --noEmit` before runtime. The safe form — `if (ref.current) { ref.current.scrollTop = ref.current.scrollHeight }` or `ref.current?.scrollTo(0, ref.current.scrollHeight)` — is what the entire codebase (profile-tab, tag-input, imports) does.

### §4 — Pass a concrete initial value (e.g. `useRef(0)`) for refs that hold data, so `.current` is typed non-nullable instead of `T | null`.
**Simple — right**
```tsx
const countRef = useRef(0)          // React.MutableRefObject<number>
countRef.current++                  // .current is number, non-nullable
```
**Simple — wrong** — violates: "so `.current` is typed non-nullable instead of `T | null`"
```tsx
const countRef = useRef<number | null>(null)   // React.RefObject<number | null>
countRef.current++                               // .current is number | null — TS error
```
Why it fails: Passing `0` lets TS infer `.current: number`; every read is safe without a guard. The `useRef<number | null>(null)` alternative drags `| null` through every read and forces repeated null-checks on state that is initialized once and always present. Pick the concrete initial value whenever the ref's data is set at creation and never un-set.
**Complex — right**
```tsx
// ui/src/features/insights/components/add-widget-wizard.tsx:254 — a counter ref typed non-nullable via concrete init
const furthestReachedRef = useRef(0)
// ...
setSteps((s) => s.slice(0, furthestReachedRef.current + 1))  // .current is number, no null-guard needed
```
Why it fails: none — this is the pattern to copy. `add-widget-wizard.tsx:254` seeds a step-paginator counter with `useRef(0)`, so `furthestReachedRef.current` is `number` everywhere it is read (`furthestReachedRef.current + 1`). The whole codebase relies on concrete initializers for boolean/data refs: `ai-sidebar.tsx:64` `useRef(false)`, `portal.tsx:404` `useRef(0)`, `suppliers/pages/detail.tsx:103` `useRef(false)`. `.current` reads come out non-nullable and need no `??` or `if`.
**Complex — wrong**
```tsx
// ui/src/features/quotes/components/SortableLineRow.tsx:509 — a ref whose ergonomics suffer from an explicit null-ish type
const timer = useRef<ReturnType<typeof setTimeout> | null>(null)
// ...
if (timer.current) clearTimeout(timer.current)   // every read must re-check for the | null we drew in
timer.current = null                             // manual reset because the type says null is legal
```
Why it fails: `useRef<ReturnType<typeof setTimeout> | null>(null)` is the honest shape for a timer that is *cleared back to null* (a genuine `| null` contract, see `EditableDetailRow.tsx:19`). But that manual `current = null` reset is exactly the ergonomic cost §4 warns about: every consumer must re-code the `| null`. When a ref's data is set once and never un-set — like `furthestReachedRef` or a `false`/`0` flag — avoid the `| null` entirely by passing the concrete initial value so `.current` stays non-nullable for its whole life.

### §5 — Type component props as `React.ComponentProps<typeof SomeComponent>` or `React.ComponentProps<'button'>` when composing or wrapping an existing component to stay in sync with it.
**Simple — right**
```tsx
const Dialog = DialogPrimitive.Root
function MyDialog({ open, children }: React.ComponentProps<typeof DialogPrimitive.Root>) {
  return <DialogPrimitive.Root open={open}>{children}</DialogPrimitive.Root>
}
```
**Simple — wrong** — violates: "to stay in sync with it"
```tsx
function MyDialog({ open, onOpenChange, children }: { open: boolean; onOpenChange: (o: boolean) => void; children: React.ReactNode }) {
  return <DialogPrimitive.Root open={open} onOpenChange={onOpenChange}>{children}</DialogPrimitive.Root>
}
```
Why it fails: The hand-written prop type duplicates the primitive's surface by hand. When the Radix version adds or renames a prop (e.g. a new `modal` flag), the hand-rolled type silently drifts from what `DialogPrimitive.Root` actually accepts — no mismatch error, just missed props. `React.ComponentProps<typeof Root>` derives the exact prop set from the component itself, so it can never get out of sync.
**Complex — right**
```tsx
// ui/src/shared/ui/dialog.tsx:26-28 — the real wrapper typed from the primitive
export function Dialog({
  children,
  contentClassName,
  ...props
}: React.ComponentProps<typeof DialogPrimitive.Root>) {
  return (
    <DialogPrimitive.Root {...props}>
      <DialogPrimitive.Portal>{/* trigger + content split */}</DialogPrimitive.Portal>
    </DialogPrimitive.Root>
  )
}
```
Why it fails: none — this is the pattern to copy. `ui/src/shared/ui/dialog.tsx:28` types its props as `React.ComponentProps<typeof DialogPrimitive.Root>` so the Radix root's `open`, `onOpenChange`, `modal`, and every future prop flow through the spread `{...props}` without a separate hand-maintained interface. The same derivation appears across the shadcn stack in the tree: `context-menu.tsx:20`, `tooltip.tsx:22`, `alert-dialog.tsx:25`, `dropdown-menu.tsx:23`, `popover.tsx:20`. Tests reuse it too: `ComponentProps<typeof InviteTeammateDialog>` (`invite-teammate-dialog.test.tsx:26`).
**Complex — wrong**
```tsx
// ui/src/features/design-system/catalog.tsx:574, 593 — hand-typed surfaces that drift from the primitive
{ name: "...rest", type: 'ComponentProps<"input">', /* ... */ }
{ name: "...rest", type: 'ComponentProps<"textarea">', /* ... */ }
```
Why it fails: The design-system `catalog.tsx` hand-authors rows describing `ComponentProps<'input'>` / `ComponentProps<'textarea'>` as *strings* in a table (`:574`, `:593`). As a data table for docs that's tolerable, but as a working prop contract it's the wrong tool: the string is not the type, so if the `input`/`textarea` component's interface ever changes, the catalogue row and the real `React.ComponentProps<'input'>` can disagree and nothing in `tsc` re-checks the doc. Use the real `React.ComponentProps<'input'>` reference (or `ComponentProps<typeof Input>`) so the surface is derived, not copy-pasted as documentation text.

### §6 — Use the non-deprecated `RefObject<T>` type instead of `MutableRefObject<T>` for ref instances.
**Simple — right**
```tsx
type FocusHolder = React.RefObject<((x: number) => void) | null>
```
**Simple — wrong** — violates: "non-deprecated `RefObject<T>` type instead of `MutableRefObject<T>`"
```tsx
type FocusHolder = React.MutableRefObject<((x: number) => void) | null>
```
Why it fails: `MutableRefObject<T>` is deprecated in the React type definitions. It exists for the internal case where code explicitly mutates `.current`; every external contract that merely *carries* a ref should use the stable `RefObject<T>`. Using the deprecated name in a shared prop type spreads a deprecation warning across every consumer and is flagged by the detection grep `MutableRefObject`.
**Complex — right**
```tsx
// ui/src/features/tenant-settings/components/profile-tab.tsx:27 — a ref instance typed with the non-deprecated RefObject<T>
interface ProfileTabProps {
  tenant: Tenant
  // ...
  uploadButtonRef: React.RefObject<HTMLInputElement | null>
  onZipBlur: () => void
}
```
Why it fails: none — this is the pattern to copy. `ProfileTabProps` names `uploadButtonRef: React.RefObject<HTMLInputElement | null>` (`ui/src/features/tenant-settings/components/profile-tab.tsx:27`), and the same stable type appears for `fileInputRef` (`products/pages/detail.tsx:794`), the `scrollRef`s (`responsive-table-frame.tsx:815, 1147`), and the `FoundationsPage` refs record (`design-system/pages/FoundationsPage.tsx:18`). These are all *carried* refs — the components read `.current`, they don't promise mutation — so `RefObject<T>` is the correct, non-deprecated contract. It interoperates with `useRef`, whose result is assignable to it.
**Complex — wrong**
```tsx
// ui/src/features/quotes/components/MobileGroupSection.tsx:68 — a deprecated ref-prop type still in the tree
lastAddedFocusRef?: React.MutableRefObject<(() => void) | null>
```
Why it fails: `MobileGroupSection.tsx:68` (and `SortableLineRow.tsx:84`, `MovingGroupSection.tsx`) declare `lastAddedFocusRef?: React.MutableRefObject<(() => void) | null>`. The component never mutates the ref object itself — it only reads `lastAddedFocusRef.current` to focus a just-added row — so it needs no `MutableRefObject` and should use the stable `React.RefObject<(() => void) | null>`. The deprecation grep `MutableRefObject` flags every one of these sites; the fix is a rename to `RefObject<T>` with zero behavior change.
