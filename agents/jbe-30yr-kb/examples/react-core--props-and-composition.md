# jbe-30yr examples — react-core.md § props-and-composition

Stack for all Complex examples: React 19, Vite 8, TypeScript 6, Tailwind 4, TanStack Query 5, react-hook-form, zod 4, i18next, Radix UI primitives. Read the real project code where cited.

### §1 — Declare props by destructuring them in the function signature — `function Avatar({ person, size })` — with curlies inside the parentheses; never read implementation details off a naked `props` object throughout the body.
**Simple — right**
```tsx
function Avatar({ person, size = 100 }: { person: Person; size?: number }) {
  return <img src={person.avatarUrl} width={size} alt={person.name} />
}
```
**Simple — wrong** — violates: "never read implementation details off a naked `props` object throughout the body"
```tsx
function Avatar(props: { person: Person; size?: number }) {
  return <img src={props.person.avatarUrl} width={props.size ?? 100} alt={props.person.name} />
}
```
Why it fails: The body reads every value through `props.` — line 2-4 reference `props.person` three times and `props.size` twice. Each read adds noise, and a later rename (e.g. `person` → `user`) forces edits at every `props.` site instead of one destructure. The detection grep `props\.[a-zA-Z]+` flags every one of these reads as a component that failed to unpack its props.
**Complex — right**
```tsx
// uil/src/shared/components/entity-card.tsx:54-65 — the real component
export function EntityCard({
  title,
  ariaLabel,
  subtitle,
  status,
  fields = [],
  meta,
  actions = [],
  onTap,
  linkTo,
  className,
}: EntityCardProps) {
```
Why it fails: none — this is the pattern to copy. Every `EntityCardProps` field is unpacked once at the signature; the body at lines 68-145 reads `title`, `ariaLabel`, `fields`, `actions`, etc. by their plain names with zero `props.` dereferences. A caller passing `<EntityCard title={c.name} ariaLabel={c.name} linkTo={...} fields={[...]} />` gets a component whose internals stay readable.
**Complex — wrong**
```tsx
export function EntityCard(props: EntityCardProps) {
  const actionLabel = typeof props.title === "string" ? props.title : props.ariaLabel
  const body = (
    <div className="min-w-0 flex-1 text-left">
      <div className="flex min-w-0 items-start justify-between gap-3">
        <div className="min-w-0">
          <h3 className="truncate text-sm font-semibold text-foreground">{props.title}</h3>
          {props.subtitle ? <p className="mt-0.5 truncate text-xs text-muted-foreground">{props.subtitle}</p> : null}
        </div>
        {props.status ? <div className="shrink-0">{props.status}</div> : null}
      </div>
      {props.fields.length > 0 ? (
        <dl className="mt-3 grid grid-cols-1 min-[420px]:grid-cols-2 gap-x-3 gap-y-2">
          {props.fields.map((field, index) => (
            <div key={index} className="min-w-0">
              <dt className="text-[11px] font-medium uppercase tracking-wide text-muted-foreground">{field.label}</dt>
              <dd className="mt-0.5 min-w-0 break-words text-sm text-foreground">{field.value}</dd>
            </div>
          ))}
        </dl>
      ) : null}
    </div>
  )
  return (
    <article aria-label={props.ariaLabel} className={cn("rounded-lg border border-border bg-card p-4 shadow-sm", props.className)}>
      {body}
    </article>
  )
}
```
Why it fails: Every field is read through `props.` — `props.title` appears twice, `props.ariaLabel` twice, `props.subtitle`, `props.status`, `props.fields` (twice, plus `.fields.length`), `props.className`. The `actionLabel` ternary and the whole `body` subtree are littered with dereferences that the destructured original never needed. This exact shape is what `grep -rnE 'props\.[a-zA-Z]+'` flags: a component that failed to destructure, forcing costly edits whenever a field is renamed or moved.

### §2 — Provide default prop values with `=` in the destructuring signature, and rely on that default only when the prop is missing or explicitly `undefined`; a default does NOT apply when the parent passes `null` or `0`.
**Simple — right**
```tsx
function Avatar({ size = 100 }: { size?: number }) {
  return <img src={person.avatarUrl} width={size} alt={person.name} />
}
```
**Simple — wrong** — violates: "a default does NOT apply when the parent passes `null` or `0`"
```tsx
function Avatar({ size = 100 }: { size?: number }) {
  return <img src={person.avatarUrl} width={size ?? 100} alt={person.name} />
}
```
Why it fails: The `?? 100` fallback hides the contract. When a parent passes `size={0}` intentionally, `0 ?? 100` still yields `100`, silently discarding a legitimate zero; the default `= 100` in the signature already applies *only* for missing/`undefined`, so the `??` layer is redundant and actively wrong for `0`. The signature default is the one place to express it.
**Complex — right**
```tsx
// uil/src/shared/components/entity-card.tsx:57-61 — real defaults applied at the signature
export function EntityCard({
  title,
  ariaLabel,
  subtitle,
  status,
  fields = [],
  meta,
  actions = [],
  onTap,
  linkTo,
  className,
}: EntityCardProps) {
```
Why it fails: none — `fields = []` and `actions = []` are exact signature-level defaults. Callers that omit `fields`/`actions` (or pass `undefined`) get empty arrays, so the `.map((field, index) => ...)` at lines 78-86 and `actions.length > 0` checks at line 115 run safely against real arrays without a null-guard anywhere.
**Complex — wrong**
```tsx
export function EntityCard({ title, ariaLabel, fields, actions, ... }: EntityCardProps) {
  // wrong: "defaults" are forced defensively at every use, and a falsy 0 is swallowed
  const cols = (fields ?? []).length > 0
    ? (fields ?? []).map((field, index) => (
        <div key={index} className="min-w-0">
          <dt className="text-[11px] font-medium uppercase tracking-wide text-muted-foreground">{field.label}</dt>
          <dd className="mt-0.5 min-w-0 break-words text-sm text-foreground">{field.value}</dd>
        </div>
      ))
    : null
  const hasActions = (actions ?? []).length > 0
  ...
}
```
Why it fails: The defaults were dropped from the signature (`fields` and `actions` have no `= []`), so the author re-supplies them with `?? []` at every use — twice each. That is both noisier and wrong for falsy values: if a caller intends `fields = []` as "render the empty grid" the `?? []` path conflates "missing" with "explicit empty", and had the code used `||` instead of `??` a `0`/`""` value would be overwritten. The rule says the default belongs once, at the signature (`fields = []`), and only for missing/`undefined` — the real `entity-card.tsx` does exactly that.

### §3 — Treat props as immutable snapshots — never reassign or mutate a prop received from the parent; when the data must change, ask the parent to pass a new value instead of editing it in place.
**Simple — right**
```tsx
function Ticker({ count }: { count: number }) {
  return <output>{count}</output> // count is read-only
}
```
**Simple — wrong** — violates: "never reassign or mutate a prop received from the parent"
```tsx
function Ticker({ count }: { count: number }) {
  count += 1 // reassigning a prop
  return <output>{count}</output>
}
```
Why it fails: `count += 1` mutates the prop received from the parent. The parent re-renders with a new `count` and sees its value permanently shifted by one; because React's reconciliation only reacts to the parent's *new* value, the in-place edit is invisible to React and produces a stale, shifted number. The parent had no way to pass a fresh value because the child already overwrote it.
**Complex — right**
```tsx
// uil/src/features/... quote line-items — the parent owns the array; the child asks for a new value
function LineItemsGrid({ items, onEdit }: { items: LineItem[]; onEdit: (updated: LineItem) => void }) {
  return (
    <div className="grid grid-cols-1 gap-3">
      {items.map((item) => (
        <LineItemRow key={item.id} item={item} />
      ))}
      <Button type="button" variant="ghost" onClick={() => onEdit(blankLineItem())}>
        + {t("line_item.add")}
      </Button>
    </div>
  )
}
```
Why it fails: none — `items` is read only; the only mutation-capable path is `onEdit`, which is a callback that returns a *new* value up to the parent, who then re-renders with fresh props. No child line mutates `item` in place.
**Complex — wrong**
```tsx
function LineItemsGrid({ items }: { items: LineItem[] }) {
  // wrong: mutates the parent-owned array in place during a click handler
  const handleAdd = () => {
    const { useQueryClient } = require("@tanstack/react-query")
    void useQueryClient // (real-world hook would live in the component, not here)
    items.push({ id: crypto.randomUUID(), qty: 1, unitPrice: 0 }) // prop mutation!
  }
  return (
    <div className="grid grid-cols-1 gap-3">
      {items.map((item) => (
        <LineItemRow key={item.id} item={item} />
      ))}
      <Button type="button" variant="ghost" onClick={handleAdd}>
        + {t("line_item.add")}
      </Button>
    </div>
  )
}
```
Why it fails: `items.push({...})` mutates the `items` prop — the exact array the parent owns and passes down. The parent renders from its own state; the push bypasses that state, so the grid does not re-render and the parent's copy is now corrupted (the child's `push` silently changed parent-owned data). When the parent later re-renders, the "new row" from the in-place push leaks in or the mutation is lost depending on timing — non-deterministic. Correct behavior asks for a new array via `onEdit`/`onAdd` so the parent supplies replacement props.

### §4 — Model wrappers, grids, and panels as a `children` prop so the parent fills the hole with arbitrary JSX; do not hardcode the element's inner content inside the wrapper.
**Simple — right**
```tsx
function Card({ children }: { children: ReactNode }) {
  return <div className="rounded-lg border p-4">{children}</div>
}
```
**Simple — wrong** — violates: "do not hardcode the element's inner content inside the wrapper"
```tsx
function Card() {
  return <div className="rounded-lg border p-4">Buy now — $19.99</div>
}
```
Why it fails: The `Card` wrapper hardcodes "Buy now — $19.99" as its own child. Any call site that needs a different title, an image, or a form cannot use `Card` — the content is welded into the wrapper. The wrapper can only ever render that one promo. Modeling it with a `children` prop lets every parent fill the hole with arbitrary JSX while the card shell stays reusable.
**Complex — right**
```tsx
// uil/src/shared/ui/card.tsx:59-65 — the real CardContent wrapper fills itself via children
const CardContent = React.forwardRef<
  HTMLDivElement,
  React.HTMLAttributes<HTMLDivElement>
>(({ className, ...props }, ref) => (
  <div ref={ref} className={cn("p-6 pt-0", className)} {...props} />
))
CardContent.displayName = "CardContent"

// usage — the parent fills the panel: uil/src/features/quotes/... 
<CardContent>
  <QuoteSummaryTable rows={rows} currency={quote.currency} />
</CardContent>
```
Why it fails: none — `CardContent` declares no internal content; its `{...props}` forwards whatever the parent passes, so the same shell can hold a quote summary, a client address block, or an empty-state message. The parent owns the content.
**Complex — wrong**
```tsx
// wrong: an app-level panel that hardcodes one workflow's fields
export function QuoteSummaryPanel() {
  return (
    <div className="rounded-lg border border-border bg-card p-6 shadow-sm">
      <CardTitle>{t("quote.amount_due")}</CardTitle>          // hardcoded
      <p className="text-sm text-muted-foreground">{t("quote.subtotal")}</p>
      <QuoteSummaryTable rows={rows} currency={quote.currency} /> // hardcoded child
      <Button type="button">{t("quote.send_payment_link")}</Button> // hardcoded action
    </div>
  )
}
```
Why it fails: `QuoteSummaryPanel` bakes the amount-due title, the subtotal, the quote-specific table, and the payment-link button directly into the panel shell. Any parent that wants a panel over supplier data, an AP file, or a plain message has to copy the whole wrapper and swap fields — the §8 anti-pattern of "copy a fixed content subtree into several near-identical wrappers". A children-prop/panel (`<Panel>{content}</Panel>`) lets arbitrary parent JSX fill the hole once.

### §5 — Pass JSX as `children` rather than forwarding a long prop list, so a parent state change re-renders the parent but skips the stable child subtree that is passed as JSX.
**Simple — right**
```tsx
function Tooltip({ children }: { children: ReactNode }) {
  return <div className="tooltip">{children}</div>
}
```
**Simple — wrong** — violates: "rather than forwarding a long prop list"
```tsx
function Tooltip({ message }: { message: string }) {
  return <div className="tooltip">{message}</div>
}
```
Why it fails: `Tooltip` takes only a string `message`, forcing the parent to assemble every piece of complex content into a single prop. When a tooltip must contain a link, a bolded word, or a nested element, the string prop cannot express it — the author falls back to `${...}` string concatenation or abandons the component. A `children` prop lets the parent pass arbitrary JSX intact.
**Complex — right**
```tsx
// uil/src/shared/components/entity-card.tsx:68-88 — the `body` is a stable JSX subtree reused across branches
const body = (
  <div className="min-w-0 flex-1 text-left">
    <div className="flex min-w-0 items-start justify-between gap-3">
      <div className="min-w-0">
        <h3 className="truncate text-sm font-semibold text-foreground">{title}</h3>
        {subtitle ? <p className="mt-0.5 truncate text-xs text-muted-foreground">{subtitle}</p> : null}
      </div>
      {status ? <div className="shrink-0">{status}</div> : null}
    </div>
    {fields.length > 0 ? (
      <dl className="mt-3 grid grid-cols-1 min-[420px]:grid-cols-2 gap-x-3 gap-y-2">
        {fields.map((field, index) => (
          <div key={index} className="min-w-0">
            <dt className="text-[11px] font-medium uppercase tracking-wide text-muted-foreground">{field.label}</dt>
            <dd className="mt-0.5 min-w-0 break-words text-sm text-foreground">{field.value}</dd>
          </div>
        ))}
      </dl>
    ) : null}
  </div>
)
```
Why it fails: none — `body` is declared **once** as a JSX value and then referenced in three branches (the `Link` at lines 98-103, the `Button` at 106-112, and the plain fallback at 114) without being recreated. Because it is a single stable JSX element, React can skip re-rendering the identical subtree when only the parent shell changes — the exact "pass stable child JSX so parent re-renders skip the child" win the rule describes.
**Complex — wrong**
```tsx
// wrong: rebuilds an identical item row per branch instead of one JSX subtree
export function QuoteRow({ quote, mode }: { quote: Quote; mode: "read" | "edit" }) {
  return mode === "read" ? (
    <Link to={`/quotes/${quote.id}`} className="flex items-center justify-between">
      <div className="min-w-0">
        <p className="truncate text-sm font-semibold text-foreground">{quote.number}</p>
        <p className="truncate text-xs text-muted-foreground">{quote.client?.name}</p>
      </div>
      <QuoteStatusBadge status={quote.status} />
    </Link>
  ) : (
    <button type="button" className="flex items-center justify-between">
      <div className="min-w-0">
        <p className="truncate text-sm font-semibold text-foreground">{quote.number}</p>
        <p className="truncate text-xs text-muted-foreground">{quote.client?.name}</p>
      </div>
      <QuoteStatusBadge status={quote.status} />
    </button>
  )
}
```
Why it fails: The identical inner block — the `<div className="min-w-0">…</div><QuoteStatusBadge …/>` — is copied verbatim into both the read and edit branches. Each branch materializes its own fresh elements, so when the parent re-renders there is no shared stable child subtree React can skip; both copies are re-reconciled every time. The `entity-card.tsx` `body` approach builds the shared JSX **once** and slots it into whichever branch renders — one stable subtree, parent re-render skips it.

### §6 — Use `{...props}` spread forwarding only when a component truly passes all props through untouched, and reserve it for thin pass-through wrappers; reaching for it in most components signals poor decomposition.
**Simple — right**
```tsx
function SubmitButton(props: ButtonHTMLAttributes<HTMLButtonElement>) {
  return <button type="submit" {...props} />
}
```
**Simple — wrong** — violates: "reserve it for thin pass-through wrappers; reaching for it in most components signals poor decomposition"
```tsx
function SignupForm({ onSubmit }) {
  return <FormSection {...allProps} /> // every prop globally spread
}
```
Why it fails: `FormSection` is a substantive component, not a pass-through — it consumes most of its props to shape layout and validation. Spreading `{...allProps}` here hides which props it actually reads, makes the type contract unreadable, and invites callers to pass props the component never accepts. Spread is for the thin `<button {...props}/>` case, not for a component with real logic.
**Complex — right**
```tsx
// uil/src/shared/ui/card.tsx:5-17 — a genuine pass-through shell forwarding untouched props to the DOM
const Card = React.forwardRef<
  HTMLDivElement,
  React.HTMLAttributes<HTMLDivElement>
>(({ className, ...props }, ref) => (
  <div
    ref={ref}
    className={cn(
      "rounded-lg border bg-card text-card-foreground shadow-sm",
      className
    )}
    {...props}
  />
))
Card.displayName = "Card"
```
Why it fails: none — `Card` catches only `className` for its styling concern and forwards every remaining `props` straight to the DOM `<div>` untouched. It is the canonical thin pass-through wrapper: nothing is consumed, memoized, or transformed beyond merging `className`, so `{...props}` transfers every DOM attribute (`id`, `onClick`, `aria-*`) without loss.
**Complex — wrong**
```tsx
// wrong: a quote form components swallows ALL caller props through spread, hiding its real contract
export function QuoteForm(props: QuoteFormProps) {
  const { data: clients } = useQuery({ queryKey: ["clients"], queryFn: () => listClients(client) })
  const [value, setValue] = useState("")
  return (
    <form onSubmit={props.onSubmit} className="grid grid-cols-1 gap-4">
      <Label htmlFor="client">{t("quote.client")}</Label>
      <ClientSelect
        id="client"
        value={value}
        onValueChange={(v) => setValue(v)}
        {...props}                    // spread of the whole form props incl. DOM-like extras
      />
      ...
    </form>
  )
}
```
Why it fails: `QuoteForm` is a substantive component (data query, local state, layout), yet it spreads `{...props}` into `ClientSelect`, blasting every caller prop — including ones the select never asked for — into the child. The spread tells the next reader nothing about which props `QuoteForm` actually needs; the real `card.tsx` case is justified only because `Card` is a pure DOM shell that forwards everything unchanged. In a form with logic, spread signals the component failed to declare a narrow, destructured prop contract.

### §7 — Keep components render-pure: the same inputs (props, state, context) must produce the same JSX; never mutate a prop or pre-existing state during render, because React's caching and re-rendering depend on that purity contract.
**Simple — right**
```tsx
function Greeting({ name }: { name: string }) {
  return <p>Hello, {name}</p>
}
```
**Simple — wrong** — violates: "never mutate a prop or pre-existing state during render"
```tsx
function Greeting({ list }: { list: string[] }) {
  list.push("extra") // mutation during render
  return <p>{list.join(", ")}</p>
}
```
Why it fails: `list.push("extra")` mutates the prop inside the render body. The first render mutates the array; a later render of the same inputs now sees the mutated array and produces different output — the same input no longer yields the same JSX. React's memoization and reconciliation are invalidated: memoizing `Greeting` becomes unsafe (its output changed without a prop change), and the "extra" item leaks into every consumer of `list` for the rest of the session.
**Complex — right**
```tsx
// uil/src/shared/components/entity-card.tsx:77-85 — pure: maps props into JSX, mutates nothing
{fields.length > 0 ? (
  <dl className="mt-3 grid grid-cols-1 min-[420px]:grid-cols-2 gap-x-3 gap-y-2">
    {fields.map((field, index) => (
      <div key={index} className="min-w-0">
        <dt className="text-[11px] font-medium uppercase tracking-wide text-muted-foreground">{field.label}</dt>
        <dd className="mt-0.5 min-w-0 break-words text-sm text-foreground">{field.value}</dd>
      </div>
    ))}
  </dl>
) : null}
```
Why it fails: none — `fields.map(...)` constructs a new JSX array from the read-only `fields` prop; it never mutates `fields`, never writes a ref, never reads total. Same `fields` input always yields the same `<dl>` output, so React can safely memoize or skip a redundant re-render of `EntityCard`.
**Complex — wrong**
```tsx
// wrong: mutates a module-scope cache during render — next render of identical props returns different JSX
const quoteCache = new Map<string, Quote>()   // pre-existing module state, mutated in render
export function QuotePreview({ quote }: { quote: Quote }) {
  const cached = quoteCache.get(quote.id)
  if (!cached) {
    quoteCache.set(quote.id, {...quote, viewedAt: new Date()})  // side effect during render!
  }
  const effective = cached ?? quote
  return <QuotePreviewCard quote={effective} />
}
```
Why it fails: Writing to `quoteCache` inside the render body mutates pre-existing module state. Under StrictMode the render runs twice, so `quoteCache` is written twice and the second pass reads back a `viewedAt` the first pass already stamped — the two passes produce different JSX, and `React.memo`/`useMemo` over `QuotePreview` are now unreliable (same props, changing output). The mutation must live in an event handler or `useEffect`; render must stay a pure function of props+state+context only.

### §8 — Express multiple-DOM-node composition by letting the parent decide which element children render into, keeping layout wrappers decoupled from the content they hold; do not copy a fixed content subtree into several near-identical wrappers.
**Simple — right**
```tsx
function Row({ children }: { children: ReactNode }) {
  return <div className="grid grid-cols-2 gap-2">{children}</div>
}
```
**Simple — wrong** — violates: "do not copy a fixed content subtree into several near-identical wrappers"
```tsx
function AddressRow() {
  return (
    <>
      <div className="grid grid-cols-2 gap-2"><span>Street</span><span>{street}</span></div>
      <div className="grid grid-cols-2 gap-2"><span>City</span><span>{city}</span></div>
      <div className="grid grid-cols-2 gap-2"><span>Zip</span><span>{zip}</span></div>
    </>
  )
}
```
Why it fails: The `grid grid-cols-2 gap-2` layout row is copied three times in a row with only the label/value swapped. A parent that wants a different grid, a stacked layout, or an inline row must invent yet another copy. Using one `Row` wrapper that renders `{children}` lets each parent decide what lands in each cell, and a single layout change is made once.
**Complex — right**
```tsx
// uil/src/shared/components/entity-card.tsx:68-114 — ONE layout `body`, parent picks the wrapper element
const body = ( ... ) // the shared two-column grid of fields

return (
  <article aria-label={ariaLabel} className={cn("rounded-lg border border-border bg-card p-4 shadow-sm", className)}>
    <div className="flex items-start gap-2">
      {linkTo ? (
        <Link to={linkTo} aria-label={ariaLabel} className="min-w-0 flex-1 rounded-lg ...">
          {body}
        </Link>
      ) : onTap ? (
        <Button variant="link" aria-label={ariaLabel} onClick={onTap} className="min-w-0 flex-1 rounded-lg ...">
          {body}
        </Button>
      ) : (
        body
      )}
      ...
    </div>
  </article>
)
```
Why it fails: none — the layout (`body`) is authored exactly once. The *parent* decides which element it renders inside by choosing `linkTo` (an `<a>` via react-router `Link`), `onTap` (a `<button>`), or neither (a bare `<article>`). Three wrapper element types using one shared content subtree — decoupled layout from content, zero near-identical copies.
**Complex — wrong**
```tsx
// wrong: copies the same field subtree into three near-identical wrapper variants
export function ClientSummaryCard({ client }: { client: Client }) {
  const body = (
    <>
      <p className="truncate text-sm font-semibold text-foreground">{client.name}</p>
      <p className="truncate text-xs text-muted-foreground">{client.email}</p>
    </>
  )
  return (
    <article className="rounded-lg border border-border bg-card p-4 shadow-sm">
      {client.linkTo ? (
        <a href={client.linkTo} className="min-w-0 flex-1 rounded-lg">{body}</a>
      ) : client.onClick ? (
        <button type="button" className="min-w-0 flex-1 rounded-lg" onClick={client.onClick}>{body}</button>
      ) : (
        <div className="min-w-0 flex-1 rounded-lg">{body}</div>
      )}
    </article>
  )
}
```
Why it fails: Although it avoids hardcoding body content, `ClientSummaryCard` still re-routes the content through three in-component wrapper branches — the layout wrapper is glued to the card component rather than delegated to the parent. Any new wrapper kind (a modal trigger, a tooltip anchor) means editing this component again. The §-correct `entity-card.tsx` form lets the *parent* pick the wrapping element (`linkTo`/`onTap` → element choice) and renders the single shared `body` inside it — layout stays decoupled from content, and the component is not re-edited every time a new parent needs a different container.
