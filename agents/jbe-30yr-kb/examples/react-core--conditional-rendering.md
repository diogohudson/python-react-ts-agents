# jbe-30yr examples — react-core.md § conditional-rendering
Read on demand when citing/applying/fixing a rule of this section. §N = Nth enforceable rule bullet of that section.

### §1 — Return different JSX trees with `if`/`return` when the branch swaps the whole root element or early-returns
**Simple — right**
```tsx
function Greeting({ unread }: { unread: number }) {
  if (unread === 0) {
    return <p>All caught up.</p>
  }
  return <p>You have {unread} new messages.</p>
}
```
**Simple — wrong** — violates: "a ternary is not always the right tool for large, unrelated UI trees."
```tsx
function Greeting({ unread }: { unread: number }) {
  return unread === 0 ? (
    <section>
      <h2>Inbox</h2>
      <p>All caught up.</p>
      <footer>Last synced a moment ago.</footer>
    </section>
  ) : (
    <section>
      <h2>Inbox</h2>
      <p>You have {unread} new messages.</p>
      <ul>{/* … item list … */}</ul>
      <footer>Last synced a moment ago.</footer>
    </section>
  )
}
```
Why it fails: the two branches are full, unrelated subtrees with no shared root to keep — the ternary butts two large trees against each other on one line, hurting diff and readability. `if`/`return` returns each tree as its own statement so the branch is the unit of readability, not the expression.
**Complex — right**
```tsx
import { useTranslation } from "react-i18next"
import { QueryState } from "@/shared/components/query-state"
import { useUnreadQuery } from "@/features/inbox/hooks"

// Grounded in quotery.io ui/src/shared/components/query-state.tsx:34-44,
// which gates four whole-subtree states with if/return — one full tree per status.
export function InboxPanel() {
  const { t } = useTranslation()
  const unread = useUnreadQuery()
  return (
    <QueryState
      query={unread}
      skeleton={<InboxSkeleton />}
      isEmpty={(data) => data.unread === 0}
      emptyView={<EmptyState title={t("inbox.empty")} />}
    >
      {(data) => <InboxList items={data.items} />}
    </QueryState>
  )
}
```
**Complex — wrong**
```tsx
export function InboxPanel() {
  const unread = useUnreadQuery()
  const status = unread.status
  return status === "pending" ? (
    <InboxSkeleton />
  ) : status === "error" ? (
    <ErrorState error={unread.error} onRetry={() => void unread.refetch()} />
  ) : unread.data === undefined || unread.data.unread === 0 ? (
    <EmptyState title={t("inbox.empty")} />
  ) : (
    <InboxList items={unread.data.items} />
  )
}
```
Why it fails: a four-way nested ternary grinds three unrelated full trees (skeleton, error, empty) into one expression tree, burying the decision logic. It also re-implements the `QueryState` contract inline instead of using the project's single source of truth, and drops the guard for `undefined` data that `query-state.tsx:41` handles. Use `if`/`return` — one full tree per status, or hand the gate to `<QueryState>`.

### §2 — Render an element conditionally with `condition && <JSX/>` and place a real boolean on the left of `&&`
**Simple — right**
```tsx
function Countdown({ seconds }: { seconds: number }) {
  return (
    <div>
      <p>Deploying in {seconds}s…</p>
      {seconds > 0 && <p>Keep the tab open.</p>}
    </div>
  )
}
```
**Simple — wrong** — violates: "writing `{messageCount && <p>…</p>}` makes React render the literal `0` when the count is zero."
```tsx
function Countdown({ seconds }: { seconds: number }) {
  return (
    <div>
      <p>Deploying in {seconds}s…</p>
      {seconds && <p>Keep the tab open.</p>}
    </div>
  )
}
```
Why it fails: when `seconds` is `0`, the left side of `&&` is falsy and falsy non-booleans are rendered as-is by React, so a literal `0` appears in the DOM instead of nothing. The right operand is valid JSX that must be gated by a real boolean — `seconds > 0`.
**Complex — right**
```tsx
// Grounded in quotery.io ui/src/features/products/pages/list.tsx:800
// where the ImportBanner renders only while a background job is tracked.
{lastJobId && <ImportBanner jobId={lastJobId} />}
```
**Complex — wrong**
```tsx
// Showing the count of finished imports — but `count` is a number.
<ImportStatus>
  {count && <strong>{count} imports done</strong>}
</ImportStatus>
```
Why it fails: `count` is numeric, and when no imports have finished it is `0` — a falsy number React renders literally, leaving a stray "0" beside the label (same bug as `0` message counts from the rule). Gate with a real boolean: `{count > 0 && …}`.

### §3 — Choose between two elements with the ternary `condition ? a : b`, wrapping branched JSX in parentheses for readability
**Simple — right**
```tsx
function RoleLabel({ isAdmin }: { isAdmin: boolean }) {
  return <span>{isAdmin ? "Administrator" : "Member"}</span>
}
```
**Simple — wrong** — violates: "do not nest ternaries several levels deep inside JSX."
```tsx
function PlanLabel({ plan }: { plan: "free" | "pro" | "enterprise" }) {
  return (
    <span>
      {plan === "free"
        ? "Free"
        : plan === "pro"
          ? "Pro"
          : plan === "enterprise"
            ? "Enterprise"
            : "Unknown"}
    </span>
  )
}
```
Why it fails: three ternaries stacked inside one JSX expression are hard to read, indent wrongly, and merge the data decision with the markup. A two-branch ternary is the tool when there are exactly two small branches; for 3+ states prefer a lookup map (§8) or an `if`-assigned `let` (§5).
**Complex — right**
```tsx
import { useTranslation } from "react-i18next"
import { useNavigate } from "react-router"
import { useCan } from "@/shared/auth/can"
import { Button } from "@/shared/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/shared/ui/tooltip"
import { paths } from "@/app/router/paths"

export function ImportButton() {
  const { t } = useTranslation()
  const navigate = useNavigate()
  // can(permission) returns a boolean — exactly the two-branch ternary case.
  return can("products", "import") ? (
    <Button onClick={() => void navigate(paths.productsImport())}>
      <Upload className="size-4" />
      {t("products.import")}
    </Button>
  ) : (
    <Tooltip>
      <TooltipTrigger asChild>
        <Button disabled>{t("products.import")}</Button>
      </TooltipTrigger>
      <TooltipContent>{t("permissions.denied")}</TooltipContent>
    </Tooltip>
  )
}
```
**Complex — wrong**
```tsx
export function ImportArea({ role }: { role: "admin" | "manager" | "viewer" }) {
  return (
    <div>
      {role === "viewer" ? (
        <Tooltip>
          <TooltipTrigger asChild>
            <Button disabled>{t("products.import")}</Button>
          </TooltipTrigger>
        </Tooltip>
      ) : role === "manager" ? (
        <Button onClick={() => void navigate(paths.productsImport())}>
          <Upload className="size-4" />
          {t("products.import")}
        </Button>
      ) : (
        role === "admin" && (
          <Button onClick={() => void navigate(paths.productsImport())}>
            <Upload className="size-4" />
            {t("products.import")}
          </Button>
        )
      )}
    </div>
  )
}
```
Why it fails: the ternary branches three depths, mixes `? a : b` with a trailing `&&`, and the two action branches are identical code — a classic sign the branching is over data (three roles) that a lookup map or `if` branches (or dropping to the boolean `can()`) would express once. The nesting makes the render stack deep and the permission decision opaque.

### §4 — Return `null` only to render nothing, and prefer including/excluding the element from the parent instead of `null` for every hidden case
**Simple — right**
```tsx
function Page({ showBanner }: { showBanner: boolean }) {
  return (
    <main>
      {showBanner && <PromoBanner />}
      <Article />
    </main>
  )
}
```
**Simple — wrong** — violates: "prefer conditionally including or excluding the element from the parent instead of returning `null` for every hidden case."
```tsx
function Page({ showBanner }: { showBanner: boolean }) {
  return (
    <main>
      <PromoBanner />
      <Article />
    </main>
  )
}
// PromoBanner internally:  return showBanner ? null : <Content />
```
Why it fails: hiding the banner by returning `null` from inside it forces the child to reach into parent state and spreads the "is it visible?" decision across two files. Gate at the parent with `{showBanner && <PromoBanner />}` so the presence or absence of the element is visible at the call site, and `null` is reserved for genuinely rendering nothing.
**Complex — right**
```tsx
import { useSearchParams } from "react-router"
import { ProductFilters } from "@/features/products/components/product-filters"

export function ProductsPage() {
  const [params] = useSearchParams()
  const activeCategories = params.get("category")?.split(",").filter(Boolean) ?? []
  return (
    <div>
      <ProductFilters />
      {activeCategories.length > 0 && (
        <ActiveCategoryChips categories={activeCategories} />
      )}
      <ProductsTable />
    </div>
  )
}
```
**Complex — wrong**
```tsx
export function ProductsPage() {
  const [params] = useSearchParams()
  const activeCategories = params.get("category")?.split(",").filter(Boolean) ?? []
  return (
    <div>
      <ProductFilters />
      <ActiveCategoryChips categories={activeCategories} />
      <ProductsTable />
    </div>
  )
}
// ActiveCategoryChips internally: {categories.length ? <div className="flex gap-2">…</div> : null}
```
Why it fails: the chips div always mounts and then decides inside to render `null`, so reading the parent's JSX you cannot tell under which data conditions the chips appear. Hoisting the condition to the parent — `{activeCategories.length > 0 && <ActiveCategoryChips … />}` — makes the empty case an exclusion at the call site rather than a hidden `null` return inside the child.

### §5 — Factor complex conditionals into a `let` variable assigned with `if` so the JSX reads as plain output
**Simple — right**
```tsx
function OrderSummary({ total }: { total: number }) {
  let heading
  if (total > 1000) heading = "Bulk order"
  else if (total > 100) heading = "Standard order"
  else heading = "Small order"
  return <h2>{heading}</h2>
}
```
**Simple — wrong** — violates: "so the JSX reads as plain output rather than burying multi-step logic inline in JSX expressions."
```tsx
function OrderSummary({ total }: { total: number }) {
  return (
    <h2>
      {total > 1000
        ? "Bulk order"
        : total > 100
          ? "Standard order"
          : "Small order"}
    </h2>
  )
}
```
Why it fails: the three-level title decision is buried in one JSX expression, interleaving logic and markup and wrecking readability and diff lines. Assign a `let` with `if` branches so the JSX tail is plain output like `<h2>{heading}</h2>`.
**Complex — right**
```tsx
import type { ReactNode } from "react"
import { useTranslation } from "react-i18next"
import { formatMoney } from "@/shared/lib/money"
import { Card, CardContent, CardHeader, CardTitle } from "@/shared/ui/card"
import { Money } from "@/shared/components/money"

export function PaymentDue({ quote }: { quote: Quote }) {
  const { t } = useTranslation()
  // Multi-step: only billed, positive-balance quotes show a due line, and
  // the label changes by how much is outstanding. Computed outside JSX.
  let dueLine: ReactNode = null
  if (quote.status === "billed" && quote.balanceDue > 0) {
    dueLine = <p className="text-sm text-muted-foreground">{t("payments.due", { amount: formatMoney(quote.balanceDue) })}</p>
  } else if (quote.status === "paid") {
    dueLine = <p className="text-sm text-emerald-600">{t("payments.all_settled")}</p>
  }
  return (
    <Card>
      <CardHeader><CardTitle>{t("quote.total")}</CardTitle></CardHeader>
      <CardContent>
        <Money value={quote.total} />
        {dueLine}
      </CardContent>
    </Card>
  )
}
```
**Complex — wrong**
```tsx
import type { ReactNode } from "react"
import { useTranslation } from "react-i18next"

export function PaymentDue({ quote }: { quote: Quote }) {
  const { t } = useTranslation()
  return (
    <Card>
      <CardHeader><CardTitle>{t("quote.total")}</CardTitle></CardHeader>
      <CardContent>
        <Money value={quote.total} />
        {quote.status === "billed" && quote.balanceDue > 0
          ? <p className="text-sm text-muted-foreground">{t("payments.due", { amount: formatMoney(quote.balanceDue) })}</p>
          : quote.status === "paid"
            ? <p className="text-sm text-emerald-600">{t("payments.all_settled")}</p>
            : null}
      </CardContent>
    </Card>
  )
}
```
Why it fails: a two-condition compound guard plus a fallback is nested inside the JSX, so reading `<CardContent>` means parsing an expression with an embedded ternary chain that returns `null`. Factoring it into `let dueLine` assigned with `if` moves the decision out of the markup and lets the JSX finish with plain `{dueLine}`, reading as output rather than logic.

### §6 — Choose the conditional pattern by data: `if`/`return` for root trees, ternary for two small branches, `&&` for show-or-nothing
**Simple — right**
```tsx
function UserCard({ me }: { me: boolean }) {
  if (me) return <ProfileCard />            // different whole root → if/return
  return <GuestCard />                       // different whole root → if/return
}
// Show-or-nothing → &&
{stock > 0 && <span className="text-emerald-600">In stock</span>}
// Two small literal branches → ternary
<span>{stock > 0 ? "In stock" : "Out of stock"}</span>
```
**Simple — wrong** — violates: "do not apply one style regardless of whether a branch renders different trees or nothing."
```tsx
// Every decision forced into &&, even when both branches render a full subtree:
{stock > 0 ? <InventoryTable rows={soldOutRows} /> : <EmptyState title="Sold out" />}
```
Why it fails: two unrelated whole trees are squeezed through a two-branch ternary, exactly the case §1 reserves for `if`/`return`. The three patterns (§1 if/return, §3 ternary, §2 `&&`) each fit a different shape — different root trees, two small branches, show-or-nothing — and forcing one shape onto the wrong data makes the branch hard to read.
**Complex — right**
```tsx
import { QueryState } from "@/shared/components/query-state"

// A whole-list gate swapped by status → if/return (delegated to the shared gate).
export function ClientsView() {
  const clients = useClientsQuery()
  return (
    <QueryState
      query={clients}
      skeleton={<ClientsListSkeleton />}
      isEmpty={(data) => data.results.length === 0}
      emptyView={<EmptyState title={t("clients.empty")} />}
    >
      {(data) => <ClientsTable rows={data.results} />}
    </QueryState>
  )
}
// Show-or-nothing within a row → && with a real boolean.
{selectedCustomer?.isVip && (
  <Badge variant="warning">{t("customers.vip")}</Badge>
)}
```
**Complex — wrong**
```tsx
export function ClientsView() {
  const clients = useClientsQuery()
  // One style for everything: &&-only, so a whole loading tree is shoehorned
  // onto the left of `&&`, and an empty-data truthy check replaces the empty gate.
  return (
    <div>
      {clients.isPending && <ClientsListSkeleton />}
      {clients.isError && <ErrorInline message={clients.error.message} />}
      {clients.data && clients.data.results.length === 0 && (
        <EmptyState title={t("clients.empty")} />
      )}
      {clients.data && clients.data.results.length > 0 && (
        <ClientsTable rows={clients.data.results} />
      )}
    </div>
  )
}
```
Why it fails: four unrelated whole-tree states are forced through one `&&` style, inlining the four-state machine that `query-state.tsx` centralizes and losing its `undefined`-data guard at `query-state.tsx:41`. Different shapes need different tools: whole trees → if/return (or `<QueryState>`), and `&&` is reserved for show-or-nothing within a row.

### §7 — Extract a child component when a ternary or conditional expression becomes too nested, keeping JSX shallow
**Simple — right**
```tsx
function ActionCell({ status }: { status: "draft" | "sent" }) {
  return <SentAction status={status} />   // shallow JSX; the tree lives in the child
}

function SentAction({ status }: { status: "draft" | "sent" }) {
  if (status === "sent") return <Link href="/confirm">Confirm</Link>
  return <Button onClick={send}>Send</Button>
}
```
**Simple — wrong** — violates: "Extract a child component when a ternary or conditional expression becomes too nested, keeping JSX shallow."
```tsx
function Row({ status }: { status: "draft" | "sent" }) {
  return (
    <tr>
      <td>{status === "sent"
        ? <><Check size={4} /> Confirmed</>
        : status === "draft"
          ? <><Clock size={4} /> Awaiting</>
          : <><X size={4} /> Rejected</>}</td>
      <td>{/* … more nested actions … */}</td>
    </tr>
  )
}
```
Why it fails: the decision tree plus icons is buried two state levels deep inside a table cell, and it will only get deeper as states accrue. Extracting the cell into its own component yields shallow JSX at each level and a self-contained child.
**Complex — right**
```tsx
import { cn } from "@/shared/lib/utils"

// Grounded in quotery.io ui/src/features/products/components/import/field-diff.tsx,
// where per-state rendering is lifted into a dedicated component instead of nested ternaries.
export function ImportRow({ row }: { row: ImportRow }) {
  return (
    <tbody>
      {row.fields.map((field) => (
        // Shallow per-field cell — the branching lives in <FieldDiffCell>.
        <FieldDiffCell key={field.name} field={field} />
      ))}
    </tbody>
  )
}

function FieldDiffCell({ field }: { field: FieldDiff }) {
  let diff: ReactNode = <span className="text-muted-foreground">{field.value ?? "—"}</span>
  if (field.status === "added") diff = <span className="text-emerald-600">{field.value}</span>
  else if (field.status === "changed") diff = <span className="text-amber-600">{field.value}</span>
  else if (field.status === "removed") diff = <span className="text-rose-600 line-through">{field.value}</span>
  return <td className={cn("px-3 py-2")}>{diff}</td>
}
```
**Complex — wrong**
```tsx
export function ImportRow({ row }: { row: ImportRow }) {
  return (
    <tbody>
      {row.fields.map((field) => (
        <tr key={field.name}>
          <td>{field.name}</td>
          <td className="px-3 py-2">
            {field.status === "added" ? (
              <span className="text-emerald-600">{field.value}</span>
            ) : field.status === "changed" ? (
              <span className="text-amber-600">{field.value}</span>
            ) : field.status === "removed" ? (
              <span className="text-rose-600 line-through">{field.value}</span>
            ) : (
              <span className="text-muted-foreground">{field.value ?? "—"}</span>
            )}
          </td>
        </tr>
      ))}
    </tbody>
  )
}
```
Why it fails: the four-way status ternary is nested inside both `map()` and the `<td>`, so the cell's rendering is three indent levels deep and grows with every new import status. Extracting `<FieldDiffCell>` keeps the list JSX at one level and gives each status branch its own readable `if` in a dedicated component.

### §8 — Prefer data-driven rendering — lookup objects or arrays — over chains of conditionals or `switch` when branching over data
**Simple — right**
```tsx
const TOAST_STYLE: Record<ToastLevel, string> = {
  info: "border-sky-300",
  success: "border-emerald-300",
  warn: "border-amber-300",
  error: "border-rose-300",
}

function ToastFrame({ level }: { level: ToastLevel }) {
  return <div className={TOAST_STYLE[level]}>{/* … */}</div>
}
```
**Simple — wrong** — violates: "do not … use `switch` statements when logic is branching over data."
```tsx
function ToastFrame({ level }: { level: ToastLevel }) {
  let cls: string
  switch (level) {
    case "info": cls = "border-sky-300"; break
    case "success": cls = "border-emerald-300"; break
    case "warn": cls = "border-amber-300"; break
    case "error": cls = "border-rose-300"; break
    default: cls = "border-gray-300"
  }
  return <div className={cls}>{/* … */}</div>
}
```
Why it fails: a `switch` over data is more tokens and more decision paths than a lookup keyed by the same data, and it cannot be `Object.keys`-iterated, tested as a whole, or easily reused. When logic branches over data (a status, a level, a name), an object/array keyed by that data is shorter, total, and trivially extensible.
**Complex — right**
```tsx
// Grounded in quotery.io ui/src/features/products/components/import/field-diff.tsx:5
// (FIELD_LABEL_KEYS: Record<string, string>) and import.tsx:126
// (importErrorLabels: Record<string, string>) — data keyed by name drives the render.
const STATUS_BADGE: Record<ImportStatus, { label: string; variant: "neutral" | "success" | "warning" | "danger" }> = {
  pending: { label: "pending", variant: "warning" },
  in_progress: { label: "in_progress", variant: "warning" },
  completed: { label: "completed", variant: "success" },
  failed: { label: "failed", variant: "danger" },
}

export function ImportStatusBadge({ status }: { status: ImportStatus }) {
  const cfg = STATUS_BADGE[status] ?? STATUS_BADGE.failed
  return <Badge variant={cfg.variant}>{t(`import.status.${cfg.label}`)}</Badge>
}
```
**Complex — wrong**
```tsx
export function ImportStatusBadge({ status }: { status: ImportStatus }) {
  if (status === "pending") return <Badge variant="warning">{t("import.status.pending")}</Badge>
  if (status === "in_progress") return <Badge variant="warning">{t("import.status.in_progress")}</Badge>
  if (status === "completed") return <Badge variant="success">{t("import.status.completed")}</Badge>
  return <Badge variant="danger">{t("import.status.failed")}</Badge>
}
```
Why it fails: four near-identical `if` branches each re-declare a `Badge`, a `variant`, and a translation key — the `Badge` wrapper is copied four times and any change to its shape (a class, an icon) touches four sites. Keying a single `Record` by status (the import.tsx approach) keeps one `Badge`, centralizes the label + variant pair, and collapses the whole decision to a lookup — and the `?? STATUS_BADGE.failed` fallback gives a total function without a `default`.
