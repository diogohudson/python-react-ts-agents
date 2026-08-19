# jbe-30yr examples — state-and-data.md § loaders-actions

Section: "Loaders, Actions & Route Data" (rules §1–§6). These rules describe **React Router 7 Data Mode** (loader/action/useLoaderData/useActionData). The quotery.io UI mounts a data router via `createBrowserRouter` in `ui/src/app/router/index.tsx:276` and `ui/src/app/portal/portal-router.tsx`, but its route objects use `element:` + `lazy` + `Suspense` and render zero `loader:`/`action:`/`useLoaderData` — all route data is fetched with TanStack Query inside components. So there is no in-repo loader/action code to lift; the Complex examples below are representative, stack-accurate Data Mode code for this project's React 19 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5 / react-hook-form / i18next / Radix UI stack, showing how loaders and actions would be declared on a route object like the ones already present in the router config.

### §1 — Define a loader per route to read/fetch its data and return it; Read loader data in the component with useLoaderData; never fetch route data inside the component instead of declaring a loader on the route object.
**Simple — right**
<code>
import { createBrowserRouter, RouterProvider, useLoaderData } from "react-router";

// loader declared ON the route object — it owns the fetch
async function quoteLoader({ params }: { params: { id: string } }) {
  const res = await fetch(`/api/quotes/${params.id}`);
  if (!res.ok) throw new Error("quote.load-failed");
  return res.json();
}

export const quoteRoute = {
  path: "/quotes/:id",
  loader: quoteLoader,
  element: <QuoteDetailPage />,
};

export function QuoteDetailPage() {
  const quote = useLoaderData<Awaited<ReturnType<typeof quoteLoader>>>();
  return (
    <section className="space-y-4">
      <h1 className="text-2xl font-semibold">{quote.number}</h1>
      <p className="text-sm text-muted-foreground">{quote.client_name}</p>
    </section>
  );
}
</code>
**Simple — wrong** — violates: "never fetch route data inside the component instead of declaring a loader on the route object"
<code>
export function QuoteDetailPage() {
  const { id } = useParams();
  // fetch drips into the component; the route object has no loader
  const [quote, setQuote] = useState(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    fetch(`/api/quotes/${id}`)
      .then((r) => r.json())
      .then(setQuote)
      .catch(() => setError("quote.load-failed"));
  }, [id]);

  if (error) return <div role="alert">{error}</div>;
  if (!quote) return <div>Loading…</div>;
  return <QuoteDetail quote={quote} />;
}
</code>
Why it fails: the component re-implements loading, error, and re-fetch by hand in `useEffect` instead of letting the router own the read. `useLoaderData` is never used, so the route renders with its own fetch/error/loading state (quote:detail line in the real router config gets no `loader:`), duplicating what a route-level loader + `useLoaderData` already provide and forcing manual gating on `null`.

**Complex — right**
<code>
// route object (would slot into ui/src/app/router/index.tsx's createBrowserRouter array)
const clientDetailRoute = {
  path: "/clients/:id",
  loader: async ({ params, request }: LoaderFunctionArgs) => {
    const { api } = await import("@/shared/api/client"); // lazy chunk just for the loader
    const tenantHeader = request.headers.get("X-Tenant-Id");
    const data = await api.clients.get(params.id!, { headers: { "X-Tenant-Id": tenantHeader ?? "" } });
    return { ok: true, client: data as ClientDTO }; // loader OWN first render read
  },
  errorElement: <RouteError />,
  Component: ClientDetailPage,
};

// component reads what the loader resolved BEFORE render
function ClientDetailPage() {
  const { client } = useLoaderData<Awaited<ReturnType<typeof clientDetailRoute.loader>>>();
  const [editing, setEditing] = useState(false);
  const { t } = useTranslation();
  const form = useForm<ClientFormValues>({ resolver: zodResolver(clientFormSchema) });

  return (
    <RadixDialog.Root open={editing} onOpenChange={setEditing}>
      <PageHeading title={client.name} subtitle={client.legal_id} />
      <address className="text-sm text-muted-foreground">{client.contacts[0]?.email}</address>
      <DataTable rows={client.quotes.map((q) => ({ ...q, amount: fmtCurrency(q.total_usd, q.currency) }))} />
    </RadixDialog.Root>
  );
}
</code>
**Complex — wrong**
<code>
function ClientDetailPage() {
  const { id } = useParams();
  // route data pulled by hand inside the component — loader never declared
  const [client, setClient] = useState<ClientDTO | null>(null);
  const [status, setStatus] = useState<"pending" | "error" | "success">("pending");

  useEffect(() => {
    let live = true;
    api.clients.get(id!, apiHeaders())
      .then((c) => live && setClient(c))
      .catch(() => live && setStatus("error"))
      .finally(() => live && setStatus("success"));
    return () => { live = false; };
  }, [id]);

  if (status === "error") return <InlineError />;
  if (status === "pending") return <PageSkeleton />;
  return <ClientDetail client={client} />;
}
</code>
Why it fails: `useEffect` runs after mount, so the first frame shows a skeleton while the client fetch is in flight — the router never awaited a loader and the route object has no `loader:` to read client data into router state before the component renders. The `status`/`client` useState trio hand-rolls what a loader + `useLoaderData` give for free and re-fetches on every `id` change with manual cancellation.

### §2 — Read loader arguments (params, request, context) from the single destructured args object; type useLoaderData from the loader's return; never guess at loader params without destructuring the args object or hand-type useLoaderData.
**Simple — right**
<code>
// loader fn receives ONE args object; destructure what you need
async function profileLoader({ params, request }: LoaderFunctionArgs) {
  const cookie = request.headers.get("Cookie");
  return api.profile.get(params.profileId!, { headers: { Cookie: cookie ?? "" } });
}

export function ProfilePage() {
  // typed from the loader's return, NOT hand-guessed
  const profile = useLoaderData<Awaited<ReturnType<typeof profileLoader>>>();
  return <div className="grid gap-4">{profile.name}</div>;
}
</code>
**Simple — wrong** — violates: "never guess at loader params without destructuring the args object or hand-type useLoaderData"
<code>
async function profileLoader(args: { params?: string; request?: Request }) {
  // reading args.params as a string — params is an object, so this is undefined
  const id = args.params;
  return api.profile.get(id, headerless);
}

export function ProfilePage() {
  // hand-typed as a bare string instead of the loader's real return shape
  const profile = useLoaderData<{ name: string }>();
  return <div>{profile.name}</div>;
}
</code>
Why it fails: `params` is an object (`{ profileId: ... }`), not a string, so `args.params` is `undefined` and the fetch 404s. The `useLoaderData<T>` is hand-typed to `{ name }` instead of being derived from the loader's actual return, so TS trusts a shape that may not match what the loader resolves — and a wrong `request`/`context` guess propagates the same way.

**Complex — right**
<code>
async function supplierBillLoader({ params, request }: LoaderFunctionArgs) {
  const { api } = await import("@/features/ap/api");
  const tenancy = resolveTenant(request); // reads X-Tenant-Id header, not a guess
  const [bill, terms] = await Promise.all([
    api.ap.bills.get(params.billId!, { signal: request.signal, tenant: tenancy }),
    api.ap.paymentTerms.catalog({ tenant: tenancy }),
  ]);
  return { bill, terms }; // consistent, single loader return
}

type SupplierBillLoaderData = Awaited<ReturnType<typeof supplierBillLoader>>;

function BillDetailPage() {
  const { bill, terms } = useLoaderData<SupplierBillLoaderData>();
  const { t } = useTranslation();
  const submit = useSubmitBillMutation(); // TanStack Query mutation for the action, optional
  return <BillDetailView bill={bill} terms={terms} onSubmit={submit.mutateAsync} />;
}
</code>
**Complex — wrong**
<code>
const BillDetailPage = () => {
  // guessed param name + no destructuring of the args object
  const id = useParams().supplierId; // route actually declares :billId
  const { t } = useTranslation();
  return <Suspense fallback={<PageSkeleton />}>
    <BillDetailCard billId={id} />
  </Suspense>;
};
</code>
Why it fails: the component guesses route params (`supplierId` when the route declares `:billId`) and reads them via `useParams` instead of a loader destructuring the `args` object — so the id is `undefined` and the detail never resolves. `useLoaderData` is skipped entirely and the return is hand-shaped, dropping the typed loader contract the router enforces.

### §3 — Define an action for mutations (POST/PUT/DELETE), reading form data from request.formData(); never handle writes in a loader, which should only read, or parse form data manually outside the action.
**Simple — right**
<code>
async function reportAction({ request }: ActionFunctionArgs) {
  const fd = await request.formData();
  const { id } = Object.fromEntries(fd);
  await fetch(`/api/reports/${id}/archive`, { method: "POST" });
  return { ok: true }; // loader pages revalidate on their own
}

export const reportRoute = {
  path: "/reports/:id",
  loader: reportLoader,
  action: reportAction, // mutation lives HERE, not in the loader
  Component: ReportDetailPage,
};
</code>
**Simple — wrong** — violates: "never handle writes in a loader, which should only read"
<code>
async function reportLoader({ params }: LoaderFunctionArgs) {
  const report = await api.reports.get(params.id!);
  // A WRITE inside the loader: loader is meant to READ route data only
  if (report.status === "draft") {
    await api.reports.send(report.id, {}); // side-effect in a loader
  }
  return report;
}
</code>
Why it fails: the loader fires a POST (`api.reports.send`) as a side effect of the route loading, but loaders run for reads and can re-run on revalidation, focus, and navigation — so the same report gets sent repeatedly, and the mutation is coupled to navigation instead of user intent. Mutations  belong in an `action` that reads `request.formData()`.

**Complex — right**
<code>
const billRejectRoute = {
  path: paths.ap.billDetailTemplate, // "/ap/bills/:id"
  loader: billDetailLoader,
  errorElement: <RouteError />,
  action: async ({ request }: ActionFunctionArgs) => {
    const fd = await request.formData();
    const billId = String(fd.get("billId") ?? "");
    const reason = String(fd.get("reason") ?? "");
    const { result } = await useClient().post(`/api/ap/bills/${billId}/reject`, { reason });
    return { ok: true, billId, nextStatus: result.status };
  },
  Component: BillDetailPage,
};

function BillDetailPage() {
  const { bill } = useLoaderData<Awaited<ReturnType<typeof billDetailLoader>>>();
  const [t] = useTranslation();
  const { Form } = useFetcher(); // submits WITHOUT navigation (in-place)
  return (
    <fetcher.Form method="post">
      <input type="hidden" name="billId" value={bill.id} />
      <Textarea name="reason" aria-label={t("ap.reject.reason")} />
      <Button type="submit" variant="destructive">Reject</Button>
    </fetcher.Form>
  );
}
</code>
**Complex — wrong**
<code>
// write handled inside the loader again, but bigger
async function billDetailLoader({ params }: LoaderFunctionArgs) {
  const res = await fetch(`/api/ap/bills/${params.id}`);
  const bill = await res.json();
  if (bill.status === "pending_approval") {
    // loader writes: approval mutate happens on the READ path
    await fetch(`/api/ap/bills/${bill.id}/approve`, { method: "POST" });
    bill.status = "approved"; // and the cached write is only local
  }
  return bill;
}
</code>
Why it fails: an approval (a POST) runs inside the loader every time the route's data is read or revalidated, approving the bill once per load — and the resulting `bill.status` change never instructs the server list to refetch, leaving the AP list out of sync. The write should be an `action` (read via `request.formData()`), with the router revalidating page loaders after it completes.

### §4 — Read the action's returned value with useActionData; it is undefined until an action has submitted — never access useActionData on first render expecting prior submission data.
**Simple — right**
<code>
async function sendLoader() { return api.quotes.draftList(); }

async function sendAction({ request }: ActionFunctionArgs) {
  const fd = await request.formData();
  await api.quotes.submit(String(fd.get("quoteId") ?? ""));
  return { ok: true, submittedId: fd.get("quoteId") };
}

function QuoteListPage() {
  const quotes = useLoaderData<...>();
  const actionData = useActionData<typeof sendAction>(); // undefined until submit
  return (
    <div>
      {/* only render AFTER an action ran — do NOT read on first render */}
      {actionData?.ok && <SuccessToast quoteId={actionData.submittedId} />}
      <DoSubmitRoute />
    </div>
  );
}
</code>
**Simple — wrong** — violates: "never access useActionData on first render expecting prior submission data"
<code>
function QuoteListPage() {
  const actionData = useActionData<typeof sendAction>();
  // reading actionData.quoteId unconditionally on first render
  return <SuccessToast quoteId={actionData?.submittedId} />;
}
</code>
Why it fails: `useActionData` is `undefined` until an action has actually submitted, so the first render reads `actionData?.submittedId` as `undefined` and a required `quoteId` prop is missing — the toast can't render a submitted id that never happened. It must be guarded by a prior-submission check like `actionData?.ok`.

**Complex — right**
<code>
type PayActionData = { ok: boolean; reference: string } | undefined;

async function invoicePayAction({ request }: ActionFunctionArgs): Promise<PayActionData> {
  const fd = await request.formData();
  const { reference } = await api.ar.payments.create({
    invoiceId: String(fd.get("invoiceId") ?? ""),
    method: String(fd.get("method") ?? "pix"),
    amount: Number(fd.get("amount")),
  });
  return { ok: true, reference };
}

function InvoiceDetailPage() {
  const actionData = useActionData<PayActionData>();
  const { t } = useTranslation();
  return (
    <Card className="w-full max-w-md">
      {/* submission-or-nothing: show state only when an action just returned */}
      {actionData ? (
        actionData.ok
          ? <Badge variant="success">{t("ar.pay.confirmed", { ref: actionData.reference })}</Badge>
          : <Badge variant="destructive">{t("ar.pay.failed")}</Badge>
      ) : (
        <PayForm invoiceId={useParams().id} />
      )}
    </Card>
  );
}
</code>
**Complex — wrong**
<code>
function InvoiceDetailPage() {
  const actionData = useActionData<PayActionData>();
  // assumes prior submission data exists on the very first render
  const reference = actionData?.reference ?? "NO-REF";
  return <Badge variant="success">{t("ar.pay.confirmed", { ref: reference })}</Badge>;
}
</code>
Why it fails: on first mount `actionData` is `undefined`, so the "confirmed" badge always renders with the fake `"NO-REF"` before any payment was submitted — the page lies about a successful payment on a fresh navigation. `useActionData` must only be read when an action has returned (the `actionData ? … : …` branch), not assumed present.

### §5 — Let the router auto-revalidate page loaders after an action completes instead of manually refetching; never manually re-fetch after each action and race the router's own revalidation.
**Simple — right**
<code>
// action posts; the router re-runs ALL page loaders automatically afterwards
async function archiveAction({ request }: ActionFunctionArgs) {
  const fd = await request.formData();
  await api.quotes.archive(String(fd.get("quoteId") ?? ""));
  return { ok: true }; // nothing else needed — loaders revalidate
}

function QuoteListPage() {
  const quotes = useLoaderData<...>();
  return <ArchiveButtons quotes={quotes} />; // after submit, list refetches itself
}
</code>
**Simple — wrong** — violates: "never manually re-fetch after each action and race the router's own revalidation"
<code>
async function archiveAction({ request }: ActionFunctionArgs) {
  const fd = await request.formData();
  await api.quotes.archive(String(fd.get("quoteId") ?? ""));
  return { ok: true };
}

function QuoteListPage() {
  const quotes = useLoaderData<...>();
  const [manual, setManual] = useState<typeof quotes>(quotes);

  const handleArchive = async (id: string) => {
    await submitArchive(id);        // triggers the action
    const fresh = await api.quotes.draftList(); // MANUAL re-fetch
    setManual(fresh);               // races the router's own revalidation
  };

  return <List rows={manual ?? quotes} onArchive={handleArchive} />;
}
</code>
Why it fails: the component fires its own `api.quotes.draftList()` immediately after the action and stores it in `manual`, but the router is ALSO revalidating the page loader in the background — two fetches race, and whichever resolves last wins, so the list can briefly show conflicting rows. The router already revalidates the loader after the action; manually re-fetching is redundant and racy.

**Complex — right**
<code>
// AP list route: one loader owns the list, mutation revalidates it
const apBillsRoute = {
  path: paths.ap.bills,
  loader: async ({ request }: LoaderFunctionArgs) => {
    const { list } = await api.ap.bills.list(resolveTenant(request));
    return { bills: list };
  },
  action: async ({ request }: ActionFunctionArgs) => {
    const fd = await request.formData();
    await api.ap.bills.pay({
      billId: String(fd.get("billId") ?? ""),
      amount: Number(fd.get("amount")),
    });
    return { ok: true }; // router re-runs the loader → bills list refetches
  },
  Component: BillsPage,
};

function BillsPage() {
  const { bills } = useLoaderData<Awaited<ReturnType<typeof apBillsRoute.loader>>>();
  const { t } = useTranslation();
  return (
    <DataTable rows={bills.map((b) => ({ ...b, due: fmtDate(b.due_date) }))}
      action={<BillPayForm billId={bills[0]?.id} />} />
  );
}
</code>
**Complex — wrong**
<code>
function BillsPage() {
  const { bills } = useLoaderData<Awaited<ReturnType<typeof apBillsRoute.loader>>>();
  const [local, setLocal] = useState(bills);

  const handlePay = async (billId: string) => {
    await api.ap.bills.pay({ billId, amount: amt }); // NO route action used
    const newer = await api.ap.bills.list(tenant());  // manual re-fetch
    setLocal(newer);                                   // races router revalidation
  };
  return <DataTable rows={local} onPay={handlePay} />;
}
</code>
Why it fails: the write never goes through a route `action`, so the router has no submission to revalidate from — and the manual `api.ap.bills.list()` re-fetch in the component races anything else and leaves two sources of truth (`local` vs the loader-owned `bills`). Routing the mutation through `action` lets the router revalidate the page loader in one, non-racy pass.

### §6 — Submit declaratively with <Form method=...> (adds history entry) or imperatively with useSubmit; useFetcher submits without navigation — never use <Form> for in-place updates when fetcher.Form would avoid adding a history entry.
**Simple — right**
<code>
import { Form } from "react-router";

// <Form method="post"> for a full route action → a NEW history entry (a "page change")
function NewOrderForm() {
  return (
    <Form method="post">
      <input name="qty" type="number" />
      <Button type="submit">Create order</Button>
    </Form>
  );
}

// useFetcher().Form for an in-place update — NO history entry, no navigation
function ApprovedToggle() {
  const fetcher = useFetcher();
  return (
    <fetcher.Form method="post" action="/reports">
      <input type="hidden" name="toggle" value="approve" />
      <Button type="submit">{fetcher.state}`}</Button>
    </fetcher.Form>
  );
}
</code>
**Simple — wrong** — violates: "never use <Form> for in-place updates when fetcher.Form would avoid adding a history entry"
<code>
// In-place status toggle using full <Form> → each click pushes a history entry
function ApproveToggle({ id }: { id: string }) {
  return (
    <Form method="post" action="/reports">
      <input type="hidden" name="toggle" value={id} />
      <Button type="submit">Approve</Button>
    </Form>
  );
}
</code>
Why it fails: `<Form method="post">` performs a normal submission that adds a browser history entry for every approve click, letting the user's Back button walk through a stack of "approve" commits. An in-place update like a toggle doesn't deserve a history entry — `useFetcher().Form` submits without navigation or history churn.

**Complex — right**
<code>
import { useFetcher, useSubmit } from "react-router";

// inline row "mark paid" on the AP list: useFetcher → stays on the list, no nav
function PaidCell({ bill }: { bill: BillRow }) {
  const fetcher = useFetcher();
  const { t } = useTranslation();
  return (
    <fetcher.Form method="post" action={paths.ap.bills}>
      <input type="hidden" name="billId" value={bill.id} />
      <input type="hidden" name="amount" value={bill.total_due} />
      <Button type="submit" size="sm" disabled={fetcher.state !== "idle"}>
        {fetcher.state === "submitting" ? t("common.saving") : t("ap.mark-paid")}
      </Button>
    </fetcher.Form>
  );
}

// one-shot imperatively from a controlled react-hook-form submit → useSubmit
function PayWithRadix(rhf: UseFormReturn<PayValues>) {
  const submit = useSubmit();
  const onSubmit = (v: PayValues) =>
    submit({ method: "post", action: paths.ap.bills }, { navigate: false });
  return <form onSubmit={rhf.handleSubmit(onSubmit)}>`</form>;
}
</code>
**Complex — wrong**
<code>
// per-row "mark paid" done with full <Form>, polluting history on every click
function PaidCell({ bill }: { bill: BillRow }) {
  const { t } = useTranslation();
  return (
    <Form method="post" action={`${paths.ap.bills}?sheet=paid`}>
      <input type="hidden" name="billId" value={bill.id} />
      <Button type="submit">{t("ap.mark-paid")}</Button>
    </Form>
  );
}
</code>
Why it fails: a cell-level status change routed through full `<Form>` adds a history entry and triggers a navigation for each row click, bloating the back-stack and re-rendering the whole list for a tiny in-place mutation. `useFetcher().Form` submits without navigation and leaves the row in place — the correct tool for per-row writes.
