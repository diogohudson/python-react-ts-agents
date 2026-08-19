# jbe-30yr examples — design-system.md § radix-wrapping-cva

Real project reference: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/ui/`
- `button.tsx` — CVA `variant`/`size` props, `asChild` via `Slot`, `forwardRef`, exported `buttonVariants`
- `dialog.tsx` — composite root/portal/overlay/content/header/footer/title/description in a nested part hierarchy
- `select.tsx` — composite parts, `forwardRef` + full prop spread onto every Radix part
- `@/shared/lib/utils` — `cn(...)` and `interactionStates` helpers

---

### §1 — Wrap unstyled Radix primitives for behavior and bring your own styling
**Simple — right**
```jsx
// Radix ships no styles; wrap it and own the classes
<Dialog.Root>
  <Dialog.Trigger asChild>
    <button className="rounded-md bg-primary px-4 py-2 text-primary-foreground">Open</button>
  </Dialog.Trigger>
  <Dialog.Content className="rounded-lg border bg-background p-6 shadow-lg">
    <Dialog.Title>Title</Dialog.Title>
  </Dialog.Content>
</Dialog.Root>
```
**Simple — wrong** — violates: "Wrap unstyled Radix primitives for behavior and bring your own styling, since Radix ships without styles and works with any styling solution"
```jsx
<Dialog.Root>
  <Dialog.Trigger asChild><button>Open</button></Dialog.Trigger>
  <Dialog.Content>
    <Dialog.Title>Title</Dialog.Title>
  </Dialog.Content>
</Dialog.Root>
```
Why it fails: the primitive is consumed raw with zero styling. Because Radix is unstyled by design, this renders a bare, unstyled dialog that collides with every materialized design-system token — no border, no surface color, no foreground contrast. The wrapper's entire job (the styling layer) is skipped.

**Complex — right**
Real dialog wrapper owns all styling while Radix provides behavior (`dialog.tsx:120-135`, content classes at `dialog.tsx:181-188`):
```tsx
// dialog.tsx — behavior via Radix (context/open), styling via our classes
const DialogContent = React.forwardRef<HTMLDivElement, DialogContentProps>(({
  className, children, hideClose, ...props
}, ref) => {
  const { open, onOpenChange } = React.useContext(DialogContext)
  return (
    <DialogPortal>
      <AnimatePresence>
        {open && (
          <motion.div
            role="dialog" aria-modal="true" tabIndex={-1}
            className={cn(
              "fixed left-[50%] top-[50%] z-50 grid w-[calc(100vw-2rem)] max-w-lg max-h-[calc(100vh-2rem)] translate-x-[-50%] translate-y-[-50%] gap-4 overflow-y-auto border bg-background p-6 shadow-lg outline-none sm:rounded-lg",
              className,
            )}
            {...props}
          >
            {children}
            {!hideClose && <DialogPrimitive.Close className="…">…</DialogPrimitive.Close>}
          </motion.div>
        )}
      </AnimatePresence>
    </DialogPortal>
  )
})
```
The Radix primitive contributes the contract (open state, esc-to-dismiss, focus) while every visual property — surface, border, radius, shadow, animation — lives in our styled wrapper.

**Complex — wrong**
Keeping the styling but re-implementing the behavior by hand instead of wrapping Radix:
```tsx
function MyDialog({ open, onClose }: { open: boolean; onClose: () => void }) {
  if (!open) return null
  return (
    <div className="fixed left-[50%] top-[50%] z-50 …border bg-background p-6" role="dialog">
      {children}
    </div>
  )
}
```
Why it fails: this is a bespoke non-composable dialog with its own open plumbing — no escape handling, no focus trap, no overlay-dismiss, no aria wiring. The rule is to wrap the Radix primitive for behavior and add styling, not to hand-roll the behavior and only copy the classes. §1 of "Primitive vs composite" (`grep 'role="dialog"'` in the detection block) flags exactly this.

---

### §2 — Control variant and size appearance through the component's props using CVA (variant | size)
**Simple — right**
```jsx
const buttonVariants = cva("inline-flex items-center justify-center rounded-md text-sm", {
  variants: {
    variant: { primary: "bg-blue-600 text-white", ghost: "bg-transparent hover:bg-gray-100" },
    size:    { sm: "h-8 px-3", md: "h-10 px-4" },
  },
  defaultVariants: { variant: "primary", size: "md" },
})
```
**Simple — wrong** — violates: "Control variant and size appearance through the component's props using CVA (variant | size), not through separate configuration files"
```jsx
// appearance driven from an external config file
<button className={btnStyles({ color: "primary", height: "40px" })}>Save</button>
// config.cfg → { primary: "blue" } applied at read-time, outside the component
```
Why it fails: appearance is routed through a runtime configuration file (theme/size maps) that the component reads at render time, so a consumer cannot express the look with a typed `variant`/`size` prop. The variant matrix is invisible to the component's public API — invalid options compile instead of being rejected, and intent ("primary", "sm") is lost to raw values like `height: "40px"`.

**Complex — right**
Real `button.tsx:7-60` — typed `variant` and `size`, with `defaultVariants` and full consumer API (`button.tsx:62-87`):
```tsx
import { cva, type VariantProps } from "class-variance-authority"
import { cn, interactionStates } from "@/shared/lib/utils"

const buttonVariants = cva(
  [
    "inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-md text-sm font-medium cursor-pointer",
    interactionStates.focusRing,
  ],
  {
    variants: {
      variant: {
        default: "bg-primary text-primary-foreground hover:bg-primary/90",
        destructive: "bg-destructive text-destructive-foreground hover:bg-destructive/90",
        outline: "border border-input bg-background hover:bg-accent hover:text-accent-foreground",
        ghost: "",
        link: "text-link hover:text-link-hover underline-offset-4 hover:underline",
        success: "bg-success text-success-foreground hover:bg-success/90",
        ai: "bg-ai text-ai-foreground hover:bg-ai/90",
      },
      size: { default: "h-10 px-4 py-2", sm: "h-9 rounded-md px-3", lg: "h-11 rounded-md px-8", icon: "h-10 w-10" },
    },
    defaultVariants: { variant: "default", size: "default" },
  }
)

export interface ButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement>,
  VariantProps<typeof buttonVariants> {
  asChild?: boolean
  plain?: boolean
}

export const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(
  ({ className, variant, size, asChild = false, plain = false, type, ...props }, ref) => {
    const Comp = asChild ? Slot : "button"
    return (
      <Comp
        type={asChild ? undefined : (type ?? "button")}
        className={cn(!plain && variant !== "ghost" && "quotery-button", buttonVariants({ variant, size, className }))}
        ref={ref}
        {...props}
      />
    )
  }
)
```
Consumers simply write `<Button variant="success" size="sm">Approve</Button>` — every appearance lives in the CVA variants, typed on the public props, with `defaultVariants` covering the common case.

**Complex — wrong**
Driving the same appearance from a runtime config map read outside the component:
```tsx
// theme.config.ts
export const buttonAppearance = {
  primary: { bg: "bg-primary", height: "h-10" },
  approve: { bg: "bg-success", height: "h-9" },
}
// in component
<button className={Object.entries(buttonAppearance[mode]).map(([, v]) => v).join(" ")}>
```
Why it fails: config-file-driven appearance bypasses the CVA variant/size props that §2 mandates, so the type-safety and IDE discovery of `VariantProps` are lost, `defaultVariants` never apply, and the variant matrix is not expressed as a prop (`variant`, `size`) on the component's public API. The `grep -rE 'import.*config|readFile\(.*\.(json|ts)' src/components` detection in "Prop-driven API design" would catch this.

---

### §3 — Compose complex composite components (Dialog, Combobox, Data Table) from smaller focused primitives in a nested part hierarchy
**Simple — right**
```jsx
<Dialog.Root>
  <DialogTrigger />
  <DialogPortal>
    <DialogOverlay />
    <DialogContent>
      <DialogHeader><DialogTitle/><DialogDescription/></DialogHeader>
      <DialogFooter />
    </DialogContent>
  </DialogPortal>
</Dialog.Root>
```
**Simple — wrong** — violates: "Compose complex composite components (Dialog, Combobox, Data Table) from smaller focused primitives in a nested part hierarchy rather than as a single flat element"
```jsx
<DialogComposite>
  <p>Are you sure?</p>
  <button>Cancel</button>
  <button>Delete</button>
</DialogComposite>
```
Why it fails: one flat element flattens two axes the nested hierarchy exists to provide — structural (overlay/content/header/footer/trigger are separate concerns with separate behaviors) and semantic (an accessible dialog needs a `Title`, a `Description`, an `aria-modal` `Content`). A single flat container can't expose title/description semantics, dismissal layers, or `asChild` composition per part.

**Complex — right**
Real `dialog.tsx:265-276` exports ten focused parts that consumers nest (`Dialog` → `DialogTrigger` → `DialogContent` → `DialogHeader` + `DialogTitle` + `DialogDescription` + `DialogFooter`):
```tsx
export {
  Dialog, DialogPortal, DialogOverlay, DialogClose, DialogTrigger,
  DialogContent, DialogHeader, DialogFooter, DialogTitle, DialogDescription,
}
```
A consumer composing them into a nested delete confirmation:
```tsx
<Dialog>
  <DialogTrigger asChild><Button variant="destructive">Delete group</Button></DialogTrigger>
  <DialogContent>
    <DialogHeader>
      <DialogTitle>{t("deleteDialog:title")}</DialogTitle>
      <DialogDescription>{t("deleteDialog:body")}</DialogDescription>
    </DialogHeader>
    <DialogFooter>
      <Button variant="outline" onClick={close}>Cancel</Button>
      <Button variant="destructive" onClick={confirmDelete}>Delete</Button>
    </DialogFooter>
  </DialogContent>
</Dialog>
```
`select.tsx` does the same (`export { Select, SelectGroup, SelectValue, SelectTrigger, SelectContent, SelectLabel, SelectItem, SelectSeparator, … }` at `select.tsx:228-239`) so a combobox-style picker nests Trigger→Content→Viewport→Item.

**Complex — wrong**
Authoring the dialog as a single monolithic element with everything inline as one node:
```tsx
<div className="fixed inset-0 z-50" role="dialog" aria-modal="true">
  <div onClick={() => setOpen(false)} className="absolute inset-0 bg-overlay/80" />
  <h2>{t("confirm:title")}</h2>
  <p>{t("confirm:body")}</p>
  <Button onClick={cancel}>Cancel</Button>
  <Button onClick={confirm}>Delete</Button>
</div>
```
Why it fails: the overlay, the title, the body, and the actions are a single flat block with no part boundary — no `DialogTitle`/`DialogDescription` for a11y, no footer/header division, no trigger/close parts, no `asChild` composition point. The `grep -rE 'Dialog\s*\{' src` detection (line 37) flags this exact shape: a dialog consumed flat with no `DialogTrigger|DialogContent|DialogTitle|DialogDescription` nesting.

---

### §4 — Copy the wrapped component source into your project (components/ui) so you own and can modify it, rather than treating it as a pinned library dependency
**Simple — right**
```bash
# vendor the wrapped parts into the project, not into node_modules
ui/src/shared/ui/button.tsx
ui/src/shared/ui/dialog.tsx
ui/src/shared/ui/select.tsx
```
**Simple — wrong** — violates: "Copy the wrapped component source into your project (components/ui) so you and your team own and can modify it, rather than treating it as a pinned library dependency"
```bash
npm install @someshadcn-package/button        # wrapped button shipped as a locked dependency
import { Button } from "@someshadcn-package/button"
```
Why it fails: the wrapped component is a pinned dependency, so customizing a variant, adding a token ref, or fixing a React-19 focus bug means waiting on an upstream release (or forking). The team no longer owns the source — they can only consume it via the resolved version, which is the anti-pattern the rule exists to prevent.

**Complex — right**
The real Quotery repo vendors the wrapped parts as editable source (`ui/src/shared/ui/button.tsx`, `dialog.tsx`, `select.tsx`) and modifies them freely — e.g. `button.tsx` adds a bespoke `success` / `ai` / `aiOutline` variant and a project-specific `plain` prop (`button.tsx:35-43, 67-68`), and `dialog.tsx` forgoes `DialogPrimitive.Content` entirely to use `motion.div` + `AnimatePresence` because "Radix Presence 1.1.10 does not honor `forceMount` for exit animations under React 19" (`dialog.tsx:9-19`):
```tsx
// dialog.tsx — owned source, modified to solve a React 19 bug the library won't
const DialogContent = React.forwardRef<HTMLDivElement, DialogContentProps>(({ className, children, hideClose, ...props }, ref) => (
  <DialogPortal>
    <AnimatePresence>
      {open && (
        <motion.div
          className={cn("…border bg-background p-6 shadow-lg outline-none sm:rounded-lg", className)}
          initial={{ opacity: 0, scale: 0.95 }} animate={{ opacity: 1, scale: 1, x: "0%", y: "0%" }}
          exit={{ opacity: 0, scale: 0.95, x: "-50%", y: "-48%" }}
          {...props}
        >
          {children}
        </motion.div>
      )}
    </AnimatePresence>
  </DialogPortal>
))
```
Because the source is vendored, the team owns the React-19-aware animation fix and can ship it without an upstream bump.

**Complex — wrong**
Depending on a published shadcn-style button package and patching over its API to branch on behavior:
```tsx
import { Button } from "@acme/radix-button"   // pinned, read-only

// cannot add a Quotery "success" variant without a PR to the package,
// so fall back to passing raw utility classes through a `className` escape hatch
<Button className="bg-success text-success-foreground hover:bg-success/90">Approve</Button>
```
Why it fails: the variant can't be declared in the wrapper's CVA because the source is locked behind the dependency, so it gets smuggled through `className` — every consumer re-types color+hover by hand, the `success` variant never becomes a typed prop, and a React-19 fix would have to wait for the package. §4 requires owning `components/ui/button.tsx` so the variant is a normal CVA entry the team can edit.

---

### §5 — When wrapping Radix parts that accept asChild, spread all props onto the underlying DOM node and forward refs so Radix-injected props/event handlers and refs work
**Simple — right**
```jsx
const Trigger = React.forwardRef<HTMLButtonElement, …>(({ className, ...props }, ref) => (
  <Radix.Trigger ref={ref} {...props} className={cn(base, className)} />
))
```
**Simple — wrong** — violates: "…spread all props onto the underlying DOM node and forward refs so Radix-injected props/event handlers and refs work"
```jsx
const Trigger = ({ className, onClick }) => (
  <Radix.Trigger className={cn(base, className)} />   // no {...props}, no forwardRef
)
```
Why it fails: Radix injects `data-state`/`aria-expanded` and event handlers onto the part it renders, and a consumer can pass a `ref` to measure/position the trigger. Removing `{...props}` drops those injected behaviors and consumer props, and failing to forward the ref breaks Radix's own focus management and any caller-driven measurement — the `grep -L 'forwardRef'` detection (line 35-36) flags exactly this.

**Complex — right**
Real `select.tsx:68-91` — `SelectTrigger` forwards its ref and spreads every remaining prop onto the Radix part:
```tsx
const SelectTrigger = React.forwardRef<
  React.ElementRef<typeof SelectPrimitive.Trigger>,
  React.ComponentPropsWithoutRef<typeof SelectPrimitive.Trigger>
>(({ className, children, ...props }, ref) => (
  <SelectPrimitive.Trigger
    ref={ref}
    className={cn(
      "flex h-10 w-full items-center justify-between rounded-md border border-input bg-background px-3 py-2 text-sm [&>span]:line-clamp-1",
      interactionStates.hoverInput, interactionStates.focusRing, interactionStates.disabledInput, className,
    )}
    {...props}
  >
    {children}
    <SelectPrimitive.Icon asChild><ChevronDown className="h-4 w-4 opacity-50" /></SelectPrimitive.Icon>
  </SelectPrimitive.Trigger>
))
```
The generic `React.ElementRef<typeof SelectPrimitive.Trigger>` + `React.ComponentPropsWithoutRef<…>` typing preserves Radix's own prop/ref contract while `{...props}` (after `className`, `children`) lets every Radix-injected and consumer prop reach the DOM node. `button.tsx:71-87` does the same for the `asChild` `Slot` path.

**Complex — wrong**
A wrapper that destructures props out but does not re-spread them (dropping Radix-injected behavior) and omits ref forwarding:
```tsx
const SelectContent = (props: { className?: string }) => (
  <SelectPrimitive.Content className={cn(base, props.className)} />
)
```
Why it fails: the props are accepted but never spread back onto `SelectPrimitive.Content`, so the Radix-injected `data-state`, popover positioning props, and `aria-*` attributes never reach the DOM node — the dropdown breaks positioning and state styling. There is no `forwardRef`, so `React.ElementRef<typeof SelectPrimitive.Content>` callers (e.g. next-focus logic) get nothing. Per §5 this must be `React.forwardRef` with `{...props}` last.
