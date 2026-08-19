# jbe-30yr examples — design-system.md § primitive-vs-composite

### §1 — Keep primitives low-level, unstyled, and single-purpose, then assemble composites from them.

**Simple — right**
```tsx
// A primitive is a dumb, unstyled building block: one just renders what it
// is given. No product styling, no layout, no business logic baked in.
function Icon({ IconComp, size = 16 }: { IconComp: LucideIcon; size?: number }) {
  return <IconComp size={size} aria-hidden />
}
```
**Simple — wrong** — violates: "Keep primitives low-level, unstyled, and single-purpose"
```tsx
function Icon({ name }: { name: string }) {
  // Product-specific hex color + a margin are embedded inside a low-level icon.
  return <SomeIcon name={name} className="text-brand-amber mt-4 drop-shadow" />
}
```
Why it fails: A primitive that carries a hex color, an arbitrary `mt-4`, and a shadow is no longer low-level or single-purpose — it hardcodes one consumer's layout into the atom. That styling belongs on the composite that uses the icon, or on semantic tokens, not inside the primitive. The right version takes a size prop but stays otherwise dumb so any composite can style it.
**Complex — right**
```tsx
// ui/src/shared/ui/button.tsx:7-60 — the Quotery Button is a precise
// primitive/composite boundary. The CVA variant map is pure intent + the
// low-level "unstyled-ish" base array. It assembles focus/disabled behavior
// (interactionStates) but carries NO layout and NO product color.
const buttonVariants = cva(
  [
    "inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-md text-sm font-medium cursor-pointer",
    interactionStates.focusRing,
    interactionStates.disabledButton,
  ],
  {
    variants: {
      variant: {
        default: "bg-primary text-primary-foreground hover:bg-primary/90",
        ghost: "", // inert click target — affordance comes from the consumer
        success: "bg-success text-success-foreground hover:bg-success/90",
        ai: "bg-ai text-ai-foreground hover:bg-ai/90",
        // ...
      },
      size: { default: "h-10 px-4 py-2", sm: "h-9 px-3", icon: "h-10 w-10", /* ... */ },
    },
    defaultVariants: { variant: "default", size: "default" },
  },
)
```
**Complex — wrong**
```tsx
// A composite assembled from primitives, but the "primitive" (a status icon
// driven by a raw boolean) now owns loading spinners and status color + layout.
function QuoteStatusUserMenu({ ready }: { ready: boolean }) {
  // layout (mt/pt), a spinner, AND status hue all live on one low-level part
  return (
    <div className="mt-4 pt-2 rounded-md bg-success/10 drop-shadow-lg">
      {!ready && <Spinner />}
      <UserIcon className="text-success-600" />
    </div>
  )
}
```
Why it fails: The low-level part (the status icon/badge) is doing the job of a composite AND carrying layout + product colors (`mt-4`, `bg-success/10`, `drop-shadow-lg`, a hex-ish `text-success-600`), violating "unstyland single-purpose." A primitive must expose a single intent (e.g. a render slot) and let the composite own spacing and tone. The real button keeps the base array mechanical and pushes the one consumer-specific layout/color out to the variant or the consumer.

---

### §2 — Expose state and behavior through data attributes and enums rather than redundant boolean props, so one state marker drives styling.

**Simple — right**
```tsx
// One data-state attribute drives all styling. No co-dependent flags.
<RadioGroupItem data-state="checked">...</RadioGroupItem>
```
**Simple — wrong** — violates: "Expose state and behavior through data attributes and enums rather than redundant boolean props"
```tsx
<Checkbox isChecked={checked} isHovered={hovered} isFocusVisible={focusVisible} className={...} />
```
Why it fails: Three co-dependent booleans (`isChecked`, `isHovered`, `isFocusVisible`) each independently reach into styling, so one visual outcome requires matching up several flags — exactly the class of `data-...={a ? ... : ...}` duplication the Detection grep targets. A single `data-state` marker (e.g. "checked" / "hovered" / "focus-visible") lets one attribute, via `[data-state=...]` selectors in CSS, drive the entire look.
**Complex — right**
```tsx
// ui/src/shared/ui/button.tsx — variant is a single state enum (not a flag
// web). One `variant` string selects the entire style; consumers never pass
// `isPrimary && isDestructive` — they pass `variant="destructive"`.
interface ButtonProps
  extends React.ButtonHTMLAttributes<HTMLButtonElement>,
    VariantProps<typeof buttonVariants> {
  asChild?: boolean
  plain?: boolean
}

// ui/src/shared/ui/switch.tsx / radio-group.tsx — the Radix wrappers let
// Radix expose state as a single `data-state` attribute that `[data-state=...]`
// CSS in globals.css consumes, so no redundant `isChecked` prop is threaded.
<Switch data-state="checked" />
```
**Complex — wrong**
```tsx
// A custom composite that re-invents state as booleans instead of one marker.
function SegmentedControl({ isPrimary, isSecondary, isTertiary }: {
  isPrimary: boolean; isSecondary: boolean; isTertiary: boolean;
}) {
  const cls = isPrimary ? "bg-primary-500"
    : isSecondary ? "bg-secondary-500"
    : isTertiary ? "bg-muted"
    : "bg-background"
  return <div className={cls}>...</div>
}
```
Why it fails: The Detection grep literally hunts `data-.*={[a-zA-Z]+ ?}` — co-dependent boolean props that should be a single variant/state enum. Here `isPrimary`/`isSecondary`/`isTertiary` are mutually exclusive, so they should collapse to one `variant="primary" | "secondary" | "tertiary"` prop. The boolean web invites impossible states (all three true) and forces each caller to coordinate flags; an enum rejects the invalid combination at compile time and one value drives styling.

---

### §3 — Choose the smallest viable part granularity and compose parts via asChild so existing components gain behavior without duplication.

**Simple — right**
```tsx
// Compose a button into a trigger by slotting through asChild — the trigger
// gains Button's behavior/styling without re-implementing it.
function MenuTriggerButton({ children }) {
  return <Button asChild><DropdownMenuTrigger>{children}</DropdownMenuTrigger></Button>
}
```
**Simple — wrong** — violates: "compose parts via asChild so existing components gain behavior without duplication"
```tsx
function MenuTriggerButton({ children }) {
  // Re-implements hover/press styling that Button already owns.
  return <button className="rounded-md hover:bg-accent px-3 py-2 cursor-pointer">{children}</button>
}
```
Why it fails: Rather than reusing the existing Button primitive as an `asChild`, this duplicates its hover/press/focus styling by hand. The result drifts out of sync with the design system the moment Button changes. `asChild` (Radix Slots) passes the trigger's DOM and behavior into the styled slot so the trigger becomes a Button with zero duplication.
**Complex — right**
```tsx
// ui/src/shared/ui/button.tsx:71-86 — the real Button implements asChild with
// Radix Slot, picking the smallest viable composite: `Slot` when slotting, the
// plain <button> otherwise. This is exactly rule §3 in the codebase.
const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(
  ({ className, variant, size, asChild = false, plain = false, type, ...props }, ref) => {
    const Comp = asChild ? Slot : "button"
    const buttonType = asChild ? undefined : (type ?? "button")
    return (
      <Comp
        type={buttonType}
        className={cn(!plain && variant !== "ghost" && "quotery-button", buttonVariants({ variant, size, className }))}
        ref={ref}
        {...props}
      />
    )
  },
)
```
**Complex — wrong**
```tsx
// A dialog whose trigger re-implements hover/active semantics instead of
// reusing the existing Button primitive via asChild.
function QuoteDialog({ children }) {
  return (
    <Dialog>
      <span role="button" className="rounded-md hover:bg-accent px-2 cursor-pointer" tabIndex={0}>
        {children}
      </span>
    </Dialog>
  )
}
```
Why it fails: `role="button"` on a span with hand-rolled hover styling duplicates Button's behavior and accessibility instead of `asChild`-slotting the real Button into `DialogTrigger` (the Detection rule flags `role="(dialog|menu|combobox)"` hand-rolled UI outside `components/ui`). It also loses Button's variants (size, focus ring) for free. Composing `<DialogTrigger asChild><Button variant="outline">` gains all of it with no duplication.

---

### §4 — Provide granular access to each component part so consumers can wrap, restyle, and add their own props or refs.

**Simple — right**
```tsx
// Export each part individually so a consumer can restyle just the part it
// needs and forward a ref.
function Card({ title, children }) {
  return <section className="rounded-lg border">{title}</section>
}
```
**Simple — wrong** — violates: "Provide granular access to each component part so consumers can wrap, restyle, and add their own props or refs"
```tsx
// The caller wants to restyle the title with its own className. That option
// doesn't exist — title is fixed inside Card.
function Card({ title }) {
  return <section className="rounded-lg border">
    <h3 className="text-lg font-semibold">{title}</h3>  {/* cannot restyle from outside */}
  </section>
}
```
Why it fails: A single monolithic `Card` swallows its parts (`Header`, `Title`, `Footer`) behind one props hole, so consumers cannot wrap, restyle, or ref the title — the exact granular-access requirement of §4. Every variation forces the whole component to grow a new prop. The right version keeps `Card`, `CardTitle`, `CardContent` as separate composable exports.
**Complex — right**
```tsx
// ui/src/shared/ui/dialog.tsx — every part is its own export with ref plus
// spread props: Dialog / DialogTrigger / DialogOverlay / DialogContent /
// DialogHeader / DialogFooter / DialogTitle / DialogDescription. A consumer
// restyles only Title, or forwards a ref to Content for scroll management.
const DialogContent = React.forwardRef<HTMLDivElement, DialogContentProps>(
  ({ className, children, hideClose, ...props }, ref) => {
    return (
      <motion.div
        ref={ref} /* consumer can attach its own ref to the content node */
        role="dialog"
        aria-modal="true"
        tabIndex={-1}
        className={cn("fixed ... bg-background p-6 shadow-lg sm:rounded-lg", className)}
        {...props} /* caller-supplied props land on the part */
      >
        {children}
        {!hideClose && <DialogPrimitive.Close className="..."><X /></DialogPrimitive.Close>}
      </motion.div>
    )
  },
)

// Consumer gains access: restyle a part in isolation and forward a ref.
<DialogContent ref={myRef} className="w-[90vw] max-w-xl">
  <DialogTitle className="text-xl">Shipment</DialogTitle>
</DialogContent>
```
**Complex — wrong**
```tsx
// A composite that exposes NO open part surface — consumers cannot wrap or
// restyle any sub-part, only the whole thing through one className.
function ReportDownloadDialog({ onDownload }: { onDownload: () => void }) {
  return (
    <Dialog>
      <DialogContent className="p-3"> {/* caller can only touch this one node */}
        <div>Download report?</div>   {/* title/footer are un-restyleable here */}
        <Button onClick={onDownload}>Download</Button>
      </DialogContent>
    </Dialog>
  )
}
```
Why it fails: If `ReportDownloadDialog` hardcodes its inner layout instead of exposing granular parts (`DialogTitle`, `DialogFooter`) as the dialog.tsx exports do, a consumer in another feature cannot wrap or restyle the title/footer independently — they get a single opaque `className` hole. §4 requires each part be reachable so features compose the dialog, not fight it. The real dialog.tsx (ui/src/shared/ui/dialog.tsx) exports DialogHeader/DialogFooter/DialogTitle/DialogDescription precisely so consumers can do this.

---

### §5 — Copy a primitive in and make it composable, adjusting its style to match your design system, when the primitive or composite you need does not yet exist.

**Simple — right**
```tsx
// The needed primitive doesn't exist → copy a known-good one in, make it ownable,
// and match it to your tokens (--color-success) instead of pinning a raw variant.
const SuccessBadge = ({ children }) => (
  <span className="rounded-full bg-success text-success-foreground px-2">{children}</span>
)
```
**Simple — wrong** — violates: "Copy a primitive in and make it composable, adjusting its style to match your design system"
```tsx
// Copied a badge from a public snippet but left it on the snippet's brand hex
// and a hardcoded margin, ignoring your design-system tokens.
const SuccessBadge = ({ children }) => (
  <span className="rounded-full bg-[#10b981] mt-4 px-2">{children}</span>  // raw hex, raw margin
)
```
Why it fails: Copying a primitive is sanctioned only when you then make it composable and match your design system. Leaving an un-namespaced hex (`#10b981`) and a hardcoded `mt-4` in a low-level part defeats the point — it bypasses your semantic tokens so a rebrand or dark-mode flip won't touch it, and the margin leaks a consumer's layout into the primitive. Adjust it onto `--color-success`/`--color-success-foreground` tokens and strip layout.
**Complex — right**
```tsx
// ui/src/shared/ui/button.tsx — the Quotery Button is itself a copied-in
// shadcn/Radix primitive that was adjusted to the Quotery design system:
// variant slots are backed by semantic tokens (--color-primary, --color-ai,
// --color-success) and it added Quotery-specific variants (ai/aiOutline,
// success, accent) that the stock button did not ship.
const buttonVariants = cva(
  [
    "inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-md text-sm font-medium cursor-pointer",
    interactionStates.focusRing,
    interactionStates.disabledButton,
  ],
  {
    variants: {
      variant: {
        default: "bg-primary text-primary-foreground hover:bg-primary/90",
        success: "bg-success text-success-foreground hover:bg-success/90",
        accent: "bg-accent text-accent-foreground hover:bg-accent/90",
        ai: "bg-ai text-ai-foreground hover:bg-ai/90",
        // ...
      },
    },
  },
)
```
**Complex — wrong**
```tsx
// Copied the same button primitive but left `variant` values on raw Tailwind
// color classes and added no Quotery-specific semantics — so it stays a
// foreign, un-ownable part that can't theme-flip.
const buttonVariants = cva({
  variants: {
    variant: {
      primary: "bg-blue-500 hover:bg-blue-600 text-white",  // raw palette, not tokens
      secondary: "bg-gray-100 hover:bg-gray-200",
    },
  },
})
```
Why it fails: This is a copy that was NOT made composable nor matched to the design system: it uses raw palette utilities (`bg-blue-500`, `bg-gray-100`) instead of semantic tokens such as `--color-primary` / `bg-accent`, so the copy sidesteps token governance (token-governance §1/§6) and won't update on a theme flip. It also added no Quotery-specific variant. Copying is right per §5 only when you then adjust the style to your tokens and keep it low-level — the real button.tsx does exactly that with `primary/success/accent/ai`.
