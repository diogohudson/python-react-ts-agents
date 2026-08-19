# jbe-30yr examples — design-system.md § prop-driven-api-design

### §1 — Model appearance through typed variant/size props with preset options instead of configuration files.

**Simple — right**
```tsx
type ButtonProps = {
  variant: "primary" | "secondary" | "ghost" | "danger";
  size: "sm" | "md" | "lg";
  children: React.ReactNode;
};

export function Button({ variant, size, children }: ButtonProps) {
  return <button className={cn(base, variants[variant], sizes[size])}>{children}</button>;
}
```

**Simple — wrong** — violates: "Model appearance through typed variant/size props with preset options instead of configuration files."
```tsx
// A config-driven button: appearance is resolved at runtime from a JSON map
export const buttonVariantsConfig = {
  primary: { bg: "#2563eb", text: "#ffffff", radius: "0.375rem" },
  secondary: { bg: "#e2e8f0", text: "#1e293b", radius: "0.375rem" },
};

export function Button({ color, children }: { color: string; children: React.ReactNode }) {
  const cfg = buttonVariantsConfig[color];
  return <button style={{ backgroundColor: cfg.bg, color: cfg.text, borderRadius: cfg.radius }}>{children}</button>;
}
```

Why it fails: appearance is modeled as a separate configuration map keyed by an untyped string, so a caller can pass `color="burnished"` and get `cfg` undefined at runtime — the failure surfaces in the browser, not at compile time. A typo in a config key, or a variant added to the config but never wired, is silently invisible. The section rule requires appearance to live on the component itself as typed preset options, so the type system rejects invalid choices and the styling (Tailwind classes) is colocated with the component.

**Complex — right**
The Quotery Button already does this exactly — appearance is a `variant` union and a `size` union of preset options, resolved through CVA, not a config file. See `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/ui/button.tsx:14-54`.
```tsx
const buttonVariants = cva(
  "inline-flex items-center justify-center gap-2 rounded-md text-sm font-medium cursor-pointer",
  {
    variants: {
      variant: {
        default: "bg-primary text-primary-foreground hover:bg-primary/90",
        destructive: "bg-destructive text-destructive-foreground hover:bg-destructive/90",
        outline: "border border-input bg-background hover:bg-accent hover:text-accent-foreground",
        ghost: "",
        link: "text-link hover:text-link-hover underline-offset-4 hover:underline",
        success: "bg-success text-success-foreground hover:bg-success/90",
        accent: "bg-accent text-accent-foreground hover:bg-accent/90",
        ai: "bg-ai text-ai-foreground hover:bg-ai/90",
      },
      size: {
        default: "h-10 px-4 py-2",
        sm: "h-9 rounded-md px-3",
        lg: "h-11 rounded-md px-8",
        icon: "h-10 w-10",
        xs: "h-7 px-2 text-xs",
        iconXs: "h-5 w-5",
      },
    },
    defaultVariants: { variant: "default", size: "default" },
  }
);
```

**Complex — wrong**
```tsx
// Appearance resolved through a runtime lookup into a variant→token map,
// instead of preset options typed on the component's props.
import { buttonStyleMap } from "@/shared/config/button-styles.json";

export function Button({
  variantKey,
  children,
}: {
  variantKey: string; // untyped — any string compiles
  children: React.ReactNode;
}) {
  const style = buttonStyleMap[variantKey] ?? buttonStyleMap.default;
  return (
    <button className={`bg-${style.bg} text-${style.text} ${style.radius}`}>{children}</button>
  );
}
```

Why it fails: the `variantKey: string` prop and the JSON lookup bypass the type system and the Tailwind purge. `bg-${style.bg}` builds class names dynamically, so Tailwind can never see the literal strings and they are stripped from the production build — the button renders unstyled. This is precisely the "config files instead of preset variant/size props" the rule forbids: appearance is not modeled by the component's public props, it's a runtime indirection nobody can statically verify.

---

### §2 — Prefer a single enum/state prop over multiple co-dependent boolean props.

**Simple — right**
```tsx
type ButtonState = "idle" | "loading" | "success";

export function SubmitButton({ state, onClick }: { state: ButtonState; onClick: () => void }) {
  return (
    <button disabled={state === "loading"} onClick={onClick}>
      {state === "loading" ? <Spinner /> : state === "success" ? "Saved" : "Save"}
    </button>
  );
}
```

**Simple — wrong** — violates: "Prefer a single enum/state prop over multiple co-dependent boolean props."
```tsx
export function SubmitButton({
  isLoading,
  isSaving,
  isSuccess, // three booleans that describe one state machine
  onClick,
}: {
  isLoading: boolean;
  isSaving: boolean;
  isSuccess: boolean;
  onClick: () => void;
}) {
  const busy = isLoading || isSaving;
  return (
    <button disabled={busy} onClick={onClick}>
      {isSuccess ? "Saved" : busy ? "Saving…" : "Save"}
    </button>
  );
}
```

Why it fails: `isLoading`, `isSaving`, and `isSuccess` are mutually-co-dependent flags that encode a single four-state machine (idle / loading / saving / success) with no shared invariant. Any combination is legal at compile time — `isLoading && isSaving` and `isSuccess && isLoading` both compile — so "busy" precedence and the rendered label drift depending on which of the three a caller happens to set. Consumers have to guess the precedence rules; the component can't enforce that exactly one state is set. The rule's fix is a single enum prop whose values are disjoint by construction.

**Complex — right**
The Quotery `SegmentedToggle` models its selection as one typed state value plus a single `onChange` callback, not as N boolean props, and the generic is constrained so the value is a valid option. See `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/ui/segmented-toggle.tsx:14-25`.
```tsx
interface SegmentedToggleProps<T extends string> {
  options: SegmentedToggleOption<T>[];
  value: T; // single state/value prop for the active option
  onChange: (value: T) => void;
  ariaLabel: string;
  size?: "sm" | "md";
  disabled?: boolean;
  className?: string;
}

// Consumer picks exactly one value from the options:
<SegmentedToggle
  options={[
    { value: "all", label: t("filters.all") },
    { value: "paid", label: t("filters.paid") },
    { value: "overdue", label: t("filters.overdue") },
  ]}
  value={filter}
  onChange={setFilter}
  ariaLabel={t("filters.state")}
/>
```

**Complex — wrong**
```tsx
// Three independent booleans where a single state enum belongs.
interface PurchaseFilterProps {
  showAll: boolean;
  showPaid: boolean;
  showOverdue: boolean; // caller must keep these mutually exclusive by hand
  onShowAll: () => void;
  onShowPaid: () => void;
  onShowOverdue: () => void;
}

export function PurchaseFilter({
  showAll,
  showPaid,
  showOverdue,
  onShowAll,
  onShowPaid,
  onShowOverdue,
}: PurchaseFilterProps) {
  // No invariant: showAll && showOverdue is legal and ambiguous
  const active = showOverdue ? "overdue" : showPaid ? "paid" : "all";
  return <SegmentedToggle ... />;
}
```

Why it fails: three booleans force the component to invent a shadow precedence (`active` picks `overdue` before `paid` before `all`) because the props don't declare that only one is true. A caller can set `showPaid` and `showOverdue` simultaneously and there is no compile error. The same `SegmentedToggle` exposes a single `value: T` — the invariant "exactly one option selected" is enforced by the type itself, matching the section rule.

---

### §3 — Design prop semantics to express intent (variant primary, size sm/md/lg) rather than raw primitive values.

**Simple — right**
```tsx
type ButtonProps = {
  variant: "primary" | "secondary"; // intent, not a hex color
  size: "sm" | "md" | "lg"; // step name, not a pixel count
  children: React.ReactNode;
};
```

**Simple — wrong** — violates: "Design prop semantics to express intent (variant primary, size sm/md/lg) rather than raw primitive values."
```tsx
// The consumer must reason in primitives: which hex is for a "primary action"?
export function Button({
  bg, // raw hex color
  heightPx, // raw pixel size
  children,
}: {
  bg: string;
  heightPx: number;
  children: React.ReactNode;
}) {
  return <button style={{ backgroundColor: bg, height: heightPx }}>{children}</button>;
}

<Button bg="#2563eb" heightPx={40}>Approve</Button>
```

Why it fails: the consumer is forced to restate raw primitives (`#2563eb`, `40`) at every call site, which reproduces the same decision over and over and makes the component's semantics leak its implementation. There is no cross-feature consistency — one team writes `#2563eb`, the next `#1d4ed8`, and both are "the primary action" but render differently. The rule wants the prop to say *why* something looks a certain way (`variant="primary"`, `size="lg"`), so the intent is encoded in the API and resolves consistently.

**Complex — right**
Quotery's Button expresses intent through named variants and sizes — `destructiveOutline` and `aiOutline` encode *dangerous-secondary* and *AI-secondary* intent, not colors — and the sizes are readability steps (`xs/sm/default/lg/icon`), not pixels. See `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/ui/button.tsx:22-23`.
```tsx
// Intent via named variants:
<Button variant="destructiveOutline">Archive</Button>   // dangerous but secondary
<Button variant="ai" size="lg">Generate quote</Button>  // violet AI CTA, large
<Button variant="success">Approve payment</Button>      // positive confirmation
```

**Complex — wrong**
```tsx
// Raw primitives bleed into the public API, so intent is invisible.
<Button bgColor="#7c3aed" hPx={44} barColor="#6d28d9">AI action</Button>
<Button bgColor="#065f46" hPx={40}>Approve</Button>
```

Why it fails: `bgColor` and `hPx` force every call site to restate Hex codes and pixel heights, so the component carries no semantics about *what these actions are*. Because the values are arbitrary, two features pick different purples and the "AI action" intent diverges across the product. The real `buttonVariants` encodes that shared intent once as a `variant` name — `variant="ai"` — and every consumer gets the same violet without knowing its Hex.

---

### §4 — Fully type the public API so invalid combinations are rejected at compile time and consumers get predictable behavior.

**Simple — right**
```tsx
type ButtonProps = {
  variant: "primary" | "secondary";
  size: "sm" | "md" | "lg";
  children: React.ReactNode;
};
```

**Simple — wrong** — violates: "Fully type the public API so invalid combinations are rejected at compile time and consumers get predictable behavior."
```tsx
// Loosely typed: variant can be any string, so an invalid combo compiles.
export function Button({
  variant, // typed as string
  size, // typed as string
  children,
}: {
  variant: string;
  size: string;
  children: React.ReactNode;
}) {
  const cls = cn(base, sizes[size], variants[variant]); // lookup may be undefined
  return <button className={cls}>{children}</button>;
}

<Button variant="round" size="gigantic" /> // compiles, renders malformed
```

Why it fails: `string` props accept any value, so `variant="round"` and `size="gigantic"` compile cleanly and only yield a `className` of `undefined` at runtime. The consumer gets unpredictable behavior because nothing validates the combination up front; the failure is discovered visually, not by the compiler. Fully typing the union names the only legal values, so the same call would be a red underline in the editor instead of a silent broken button.

**Complex — right**
Quotery's `ButtonProps` extends the HTML button attributes and derives its variant/size unions from CVA via `VariantProps`, so every combination of the preset options is checked by TypeScript. See `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/ui/button.tsx:62-69`.
```tsx
export interface ButtonProps
  extends React.ButtonHTMLAttributes<HTMLButtonElement>,
    VariantProps<typeof buttonVariants> {
  asChild?: boolean;
  plain?: boolean;
}

const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(({ className, variant, size, asChild = false, plain = false, type, ...props }, ref) => {
  const Comp = asChild ? Slot : "button";
  return (
    <Comp type={asChild ? undefined : (type ?? "button")} className={cn(!plain && variant !== "ghost" && "quotery-button", buttonVariants({ variant, size, className }))} ref={ref} {...props} />
  );
});
```

**Complex — wrong**
```tsx
// A wide-open, loosely-typed API that lets invalid variant values compile.
export interface ButtonProps
  extends React.ButtonHTMLAttributes<HTMLButtonElement> {
  variant?: string | null; // any string accepted
  size?: string; // any string accepted
  children: React.ReactNode;
}

export const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(({ variant = "default", size = "default", ...props }, ref) => (
  <button className={buttonVariants({ variant, size })} ref={ref} {...props} />
));

<Button variant="round" size="wide" /> // type {} — no error, malformed at runtime
```

Why it fails: `variant?: string | null` defeats CVA's own typing — `VariantProps` is bypassed with raw strings, so `variant="round"`/`size="wide"` pass the type checker and miss the utility map, producing `undefined` classes. The detected smell this rule closes is `(variant|size): string` props (`/design-system.md` §137); typing the props through `VariantProps<typeof buttonVariants>` (as the real button does) is what rejects the invalid combination at compile time.

---

### §5 — Uncontrolled by default where applicable, with the option to go controlled, so consumers supply state only when they need it.

**Simple — right**
```tsx
type ToggleProps = {
  defaultOn?: boolean; // uncontrolled: the component owns the state
  on?: boolean; // controlled override (optional)
  onToggle?: (next: boolean) => void;
};

export function Toggle({ defaultOn = false, on, onToggle }: ToggleProps) {
  const [internal, setInternal] = useState(defaultOn);
  const checked = on ?? internal; // controlled wins if supplied
  return (
    <input
      type="checkbox"
      checked={checked}
      onChange={(e) => {
        setInternal(e.target.checked);
        onToggle?.(e.target.checked);
      }}
    />
  );
}
```

**Simple — wrong** — violates: "Uncontrolled by default where applicable, with the option to go controlled, so consumers supply state only when they need it."
```tsx
// Fully controlled and mandatory: the consumer MUST raise state even for a toggle they never read.
export function Toggle({
  checked, // always required
  onCheckedChange, // always required — no default path
}: {
  checked: boolean;
  onCheckedChange: (next: boolean) => void;
}) {
  return <input type="checkbox" checked={checked} onChange={(e) => onCheckedChange(e.target.checked)} />;
}

// Every trivial usage must declare state it doesn't need:
<IQueryFilter><Toggle checked={filterEnabled} onCheckedChange={setFilterEnabled} /></IQueryFilter>
```

Why it fails: making the control path mandatory forces every consumer to own and thread `checked`/`onCheckedChange` even for the 90% of usages that don't read the value — they only set it. This duplicates state management into each parent for no benefit, violating "consumers supply state only when they need it." The uncontrolled default (`defaultOn`) plus an optional controlled override gives consumers a choice: read-only toggles just mount `<Toggle defaultOn />` and let the component own the state.

**Complex — right**
The real Quotery `date-input` delegates to a controlled Radix-style `value`/`onChange` pair but is used from both controlled and uncontrolled call sites; the design keeps the component state-free and lets the caller choose. The contrast rule here is the `SegmentedToggle`: it is fully typed around a single `value` + `onChange` and all its options are preset (no free-form string state to own), so consumers supply just an active `value` and a setter and nothing else. See `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/shared/ui/segmented-toggle.tsx:15-22`.
```tsx
// Consumers supply state only where they need it:
const [filter, setFilter] = useState<Filter>("all");

<SegmentedToggle
  value={filter}
  onChange={setFilter}
  ariaLabel={t("filters.state")}
  options={[
    { value: "all", label: t("filters.all") },
    { value: "paid", label: t("filters.paid") },
    { value: "overdue", label: t("filters.overdue") },
  ]}
/>
```

**Complex — wrong**
```tsx
// Controlled-and-mandatory wiring that forces lifting a value the consumer never reads.
export function StatusFilter({ value, onChange }: { value: Status; onChange: (s: Status) => void }) {
  return <SegmentedToggle value={value} onChange={onChange} ... />;
}

export function StatementsPage() {
  // The parent is forced to own "status" purely to satisfy the prop contract,
  // even though the Statement list re-fetches on every change anyway.
  const [status, setStatus] = useState<Status>("all");
  return <StatusFilter value={status} onChange={setStatus} />;
}
```

Why it fails: the page is coerced into a `useState` it never otherwise needs, solely to satisfy a mandatory controlled value. When a caller controls an internal value it derives nothing from, the state lives in the wrong place and the two-state ownership is duplicated. The uncontrolled default (component owns its initial state via `defaultValue`) would let `StatementsPage` express the default and only opt into control when it actually reads the selection.
