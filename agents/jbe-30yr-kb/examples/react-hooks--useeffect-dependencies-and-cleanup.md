# jbe-30yr examples — react-hooks.md § useeffect-dependencies-and-cleanup

Examples for the "useEffect Semantics: Dependencies, Cleanup, and StrictMode" section of react-hooks.md. Every numbered rule (§1–§7) is covered. Complex examples mirror the Quotery ui stack: React 19, Vite 8, TypeScript, Tailwind 4, TanStack Query 5, react-hook-form, zod, i18next, Radix UI.

---

### §1 — List every reactive value — props, state, and body-declared variables/functions — that your Effect reads in its dependency array
**Simple — right**
```tsx
useEffect(() => {
  document.title = `${fileName} — Quotery`;
}, [fileName]); // fileName is the only reactive value the body reads
```
**Simple — wrong** — violates: "Choosing a smaller dependency array than the code reads, or suppressing the linter to omit deps, causes stale reads and missed synchronization"
```tsx
useEffect(() => {
  document.title = `${fileName} — Quotery`;
}, []); // fileName is read but absent from deps
```
Why it fails: `fileName` is read in the body but missing from `[]`. The Effect captures the first render's `fileName`, so the document title never updates when `fileName` changes — a stale read that only the dependency array can fix. The `exhaustive-deps` rule flags it.
**Complex — right**
```tsx
import { useQuery } from "@tanstack/react-query";
import type { PortalBranding } from "@/features/client-portal/types";

interface BrandCardProps {
  tenantSlug: string | null;
}

export function BrandCard({ tenantSlug }: BrandCardProps) {
  const { data: branding } = useQuery({
    queryKey: ["portal-branding", tenantSlug],
    queryFn: ({ queryKey }) => portalApi.get<PortalBranding>(`/api/portal/branding/${queryKey[1]}/`),
    enabled: !!tenantSlug,
  });

  useEffect(() => {
    if (!branding?.accent_color) return;
    document.documentElement.style.setProperty("--primary", branding.accent_color);
    return () => document.documentElement.style.removeProperty("--primary");
  }, [branding?.accent_color]); // every reactive value read (branding.accent_color) is listed
}
```
**Complex — wrong**
```tsx
export function BrandCard({ tenantSlug }: BrandCardProps) {
  const { data: branding } = useQuery({ /* ... */ });

  useEffect(() => {
    if (!branding?.accent_color) return;
    document.documentElement.style.setProperty("--primary", branding.accent_color);
  }, []); // branding.accent_color read, but deps omitted (or eslint-disable'd)
}
```
Why it fails: the body reads `branding?.accent_color`, yet the dependency array is `[]` (or suppresses the linter). The CSS variable is set only from the initial render's snapshot; a branding that loads after mount — or resolves later — is never applied, leaving the portal on the default accent. The array must mirror `branding?.accent_color`.

### §2 — Return a cleanup function that symmetrically undoes whatever your setup did
**Simple — right**
```tsx
useEffect(() => {
  const id = setInterval(() => refreshToken(), 60_000);
  return () => clearInterval(id); // undoes the timer
}, []);
```
**Simple — wrong** — violates: "Omitting the cleanup logic that stops subscriptions, timers, sockets, or observers leaves resources live after the Effect is torn down"
```tsx
useEffect(() => {
  const id = setInterval(() => refreshToken(), 60_000);
}, []); // no cleanup returned — interval keeps firing forever
```
Why it fails: `setInterval` is the setup but no `clearInterval` is returned. The timer survives both unmount and the next run of this Effect, so stale `refreshToken` calls continue indefinitely — a leak that doubles under StrictMode's double-invocation.
**Complex — right**
```tsx
import { useEffect } from "react";

export function useLiveRebuild({ branch, onRebuild }: { branch: string; onRebuild: () => void }) {
  useEffect(() => {
    const ws = new WebSocket(`wss://api.quotery.io/ws/release/${branch}`);
    ws.addEventListener("message", () => onRebuild());
    return () => {
      ws.removeEventListener("message", () => onRebuild()); // symmetric undo
      ws.close();
    };
  }, [branch, onRebuild]);
}
```
**Complex — wrong**
```tsx
export function useLiveRebuild({ branch, onRebuild }: { branch: string; onRebuild: () => void }) {
  useEffect(() => {
    const ws = new WebSocket(`wss://api.quotery.io/ws/release/${branch}`);
    ws.addEventListener("message", () => onRebuild());
    // eslint-disable-next-line no-return-assign — no cleanup returned
  }, [branch]); // WS listener leaks
}
```
Why it fails: the WebSocket and its listener are opened but never torn down. Every time `branch` changes or the component unmounts, a live connection and a `message` listener are orphaned — accumulating sockets that keep delivering `onRebuild` after teardown. The cleanup must `removeEventListener` and `close()`.

### §3 — Write Effects idempotent to a development-only setup→cleanup→setup cycle so StrictMode's double-invocation produces no visible difference
**Simple — right**
```tsx
useEffect(() => {
  const log = () => analytics.track("view", { page });
  log();
  return () => analytics.untrack(log); // undoes the setup, idempotent
}, [page]);
```
**Simple — wrong** — violates: "Logging, subscribing, or mutating on setup with no corresponding undo in cleanup surfaces duplicate behavior in dev"
```tsx
useEffect(() => {
  analytics.track("view", { page }); // fire-and-forget, no undo in cleanup
}, [page]);
```
Why it fails: `track` fires on setup with no matching untrack in the cleanup. Under StrictMode the Effect runs setup→cleanup→setup, so `track` fires twice in dev — duplicate analytics events and a double subscription you'll never reproduce in prod but that makes your local tests and dashboards noisy.
**Complex — right**
```tsx
import { useEffect, useState } from "react";

export function ResetProgressBanner({ onReset }: { onReset: () => Promise<void> }) {
  const [progress, setProgress] = useState(0);

  useEffect(() => {
    const timer = setInterval(() => setProgress((p) => Math.min(p + 5, 100)), 200);
    return () => clearInterval(timer); // reset the interval on teardown => StrictMode-safe
  }, []);

  return <ProgressBar value={progress} aria-label="Reset progress" />;
}
```
**Complex — wrong**
```tsx
export function ResetProgressBanner({ onReset }: { onReset: () => Promise<void> }) {
  const [progress, setProgress] = useState(0);

  useEffect(() => {
    const timer = setInterval(() => setProgress((p) => Math.min(p + 5, 100)), 200);
    // no cleanup -> two intervals in dev under StrictMode
  }, []);

  return <ProgressBar value={progress} aria-label="Reset progress" />;
}
```
Why it fails: the interval is started on setup and never cleared. StrictMode mounts the component, runs setup, tears down, and runs setup again — two `setInterval`s both ticking `setProgress`, so the bar jumps twice as fast in dev. Returning `clearInterval(timer)` makes setup→cleanup→setup produce exactly one live interval.

### §4 — Use an empty `[]` dependency array only when the setup reads no reactive values
**Simple — right**
```tsx
const BASE_URL = "https://api.quotery.io"; // declared outside the component — non-reactive

useEffect(() => {
  void preload(BASE_URL);
}, []); // reads only the module-level constant, so [] is correct
```
**Simple — wrong** — violates: "Passing `[]` while the Effect body reads props or state is a silent stale-read bug and a linter violation"
```tsx
function QuoteHeader({ tenantId }: { tenantId: string }) {
  useEffect(() => {
    void preload(`/preview?tenant=${tenantId}`); // reads tenantId prop
  }, []); // tenantId is reactive state — [] is wrong
}
```
Why it fails: the body reads the `tenantId` prop, which is reactive, but the array is `[]`. The preload URL bakes in the first render's `tenantId` and never re-runs on change — a silent stale read the `exhaustive-deps` linter also rejects.
**Complex — right**
```tsx
import { useEffect } from "react";
import { useTranslation } from "react-i18next";

const SUPPORT_EMAIL = "support@quotery.io"; // module constant — non-reactive

export function SupportLink() {
  const { t } = useTranslation();
  useEffect(() => {
    void preloadContact(SUPPORT_EMAIL); // reads only the constant
  }, []); // correct: nothing reactive is read
}
```
**Complex — wrong**
```tsx
export function SupportLink({ tenantId }: { tenantId: string }) {
  useEffect(() => {
    void preloadContact(SUPPORT_EMAIL, tenantId); // reads tenantId
  }, []); // lint violation + stale tenantId forever
}
```
Why it fails: `tenantId` is a changing prop read inside the body, so `[]` is lazy-mistaken. The effect pings the support endpoint with a hard-captured first `tenantId`; when the user switches tenants the preloaded context stays stale. It must list `tenantId` as a dependency (or read it in an Effect Event if you only want the freshest value, per the race-guard section).

### §5 — Create objects and functions inside the Effect instead of depending on render-created ones that churn every render
**Simple — right**
```tsx
useEffect(() => {
  const headers = { Authorization: `Bearer ${token}` }; // created inside the effect
  void sync(headers);
}, [token]); // only the scalar token is a dependency
```
**Simple — wrong** — violates: "Depending on a fresh object/function literal that reconstitutes each render makes the Effect over-run on every render"
```tsx
const headers = { Authorization: `Bearer ${token}` }; // recreated on every render

useEffect(() => {
  void sync(headers);
}, [headers]); // new object reference each render => Effect reruns every render
```
Why it fails: `headers` is a fresh object literal every render, so its reference always differs from the previous render. Putting that identity-stable-but-content-identical object in the dep array makes the Effect run on every single render, not just when `token` changes — an infinite sync loop masquerading as "correct deps."
**Complex — right**
```tsx
import { useEffect } from "react";
import type { UseFormReturn } from "react-hook-form";
import { z } from "zod";

const schema = z.object({ email: z.string().email(), discount: z.number().min(0).max(100) });

export function QuoteFormEstimate({ form }: { form: UseFormReturn<z.infer<typeof schema>> }) {
  useEffect(() => {
    const subtotal = form.getValues("basePrice") ?? 0; // derived inside the effect
    const estimate = { subtotal, taxRate: 0.2, currency: "USD" };
    void persistDraft(estimate);
  }, [form]); // form is stable across renders; the ephemeral object stays inside
}
```
**Complex — wrong**
```tsx
export function QuoteFormEstimate({ form }: { form: UseFormReturn<z.infer<typeof schema>> }) {
  const estimate = { subtotal: form.getValues("basePrice") ?? 0, taxRate: 0.2 }; // new each render

  useEffect(() => {
    void persistDraft(estimate);
  }, [estimate]); // fresh object reference every render => persist runs every render
}
```
Why it fails: `estimate` is rebuilt on every render, so its reference never equals the previous one and the Effect's dep comparison always differs. The draft is persisted on every keystroke/render instead of only when the form actually changes. Construct the ephemeral object inside the Effect so the only dependency is the stable `form` handle.

### §6 — Only use an Effect to synchronize with an external system; move everything else into an event handler or derived computation
**Simple — right**
```tsx
// Derived UI — no Effect needed
const hasDiscount = lineItems.some((l) => l.discount > 0);

// External side effect — Effect is appropriate
useEffect(() => () => api.disconnect(), []);
```
**Simple — wrong** — violates: "Using useEffect as a catch-all to compute derived UI, or to run a fetch on mount that a handler would handle, adds re-runs and delay for no synchronization benefit"
```tsx
const [hasDiscount, setHasDiscount] = useState(false);

useEffect(() => {
  setHasDiscount(lineItems.some((l) => l.discount > 0)); // deriving UI synchronously in an Effect
}, [lineItems]);
```
Why it fails: `hasDiscount` is pure derived state from `lineItems`, so it should be computed during render, not set in an Effect. The Effect adds an extra render pass (setState → re-render), runs after paint, and can briefly flash the wrong value — all delay and churn for zero synchronization benefit.
**Complex — right**
```tsx
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";

export function PaymentTab({ clientId }: { clientId: string }) {
  const [draft, setDraft] = useState("");
  const { data: payments } = useQuery({
    queryKey: ["payments", clientId],
    queryFn: () => paymentsApi.list(clientId),
  });

  // derived value, computed during render — not in an Effect
  const totals = useMemo(() => payments?.reduce((a, p) => a + p.amount, 0) ?? 0, [payments]);

  // external sync only here — the real Effect
  useEffect(() => () => analytics.untrack(payments), [payments]);

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        void recordPayment(clientId, draft); // event handler, not an Effect
      }}
    >
      <Input value={draft} onChange={setDraft} />
      <Button type="submit">Charge {formatCurrency(totals)}</Button>
    </form>
  );
}
```
**Complex — wrong**
```tsx
export function PaymentTab({ clientId }: { clientId: string }) {
  const [userId, setUserId] = useState<string | null>(null);
  const [payments, setPayments] = useState<Payment[]>([]);

  // fetch-on-mount + derived state all forced through Effects
  useEffect(() => {
    let cancelled = false;
    paymentsApi.list(clientId).then((res) => { if (!cancelled) setPayments(res.data); });
    return () => { cancelled = true; };
  }, [clientId]);

  useEffect(() => {
    setUserId(session.user.id); // copying from a store/context into state — pure derivation
  }, [session]);
}
```
Why it fails: both Effects should not exist. The first handwritten fetch should be TanStack Query's `useQuery` (server-state ownership); the second copies `session.user.id` into state when it is a stable derived value readable directly from `session`. Both add re-render passes and latency — "fetch on mount" and "derive in Effect" are the exact catch-alls §6 forbids when a Query hook or a derived expression already covers it.

### §7 — Treat Effects as client-only and never rely on them to run during server rendering
**Simple — right**
```tsx
// Server-critical init lives outside the Effect (module-load or a server position)
import { authCookies } from "@/shared/auth-cookies";

export const SESSION_COOKIE = authCookies.read(); // safe on server + client

// Effects only handle client-only concerns
useEffect(() => void hydrateSession(SESSION_COOKIE), []);
```
**Simple — wrong** — violates: "do not write server-critical logic inside useEffect"
```tsx
let SESSION_COOKIE: string | null = null;
useEffect(() => {
  SESSION_COOKIE = authCookies.read(); // never runs on the server
}, []);
```
Why it fails: `useEffect` does not run during server rendering, so `SESSION_COOKIE` stays `null` on the server while the HTML is generated. Any server-rendered markup that reads `SESSION_COOKIE` — cookies in a header, a tenant-scoped meta tag — silently sees nothing. Critical initialization that must execute server-side has to live outside the Effect.
**Complex — right**
```tsx
import { useQuery } from "@tanstack/react-query";
import { useTranslation } from "react-i18next";

// module-load read: runs wherever the module executes (SSR-safe)
const PUBLIC_BRANDING = portalApi.publicBrandingFromHost();

export function PortalAwaitingAuth() {
  const { t } = useTranslation();
  // query-enabled SSR path uses the same data without an Effect dependency
  const { data: branding } = useQuery({
    queryKey: ["branding", PUBLIC_BRANDING.slug],
    enabled: !!PUBLIC_BRANDING.slug,
  });

  // Effects here are only for client-only hydration of non-server concerns
  useEffect(() => {
    void portalApi.recordVisit(); // post-render analytics — safe to leave client-only
  }, []);
}
```
**Complex — wrong**
```tsx
export function PortalAwaitingAuth() {
  const [opengraph, setOpengraph] = useState(true);

  useEffect(() => {
    // server-critical: the OG tag must be present in the SSR HTML, not injected post-render
    document.head.appendChild(buildMetaTag({ brand: PUBLIC_BRANDING.slug }));
  }, []);

  return <Meta og={opengraph} />; // server renders this from stale/cloned state
}
```
Why it fails: appending the OpenGraph `<meta>` inside `useEffect` never executes on the server, so the SSR HTML ships without the tenant OG tag — which is exactly why link previews (WhatsApp, Slack) show a generic fallback rather than the tenant logo. Effect-time DOM injection cannot satisfy a server-render requirement; the OG data must be produced during server render (or a Query-driven route), with the Effect reserved strictly for client-only behavior.

---

Covers §1–§7 of "useEffect Semantics: Dependencies, Cleanup, and StrictMode". Detection commands in the section's KB block (grep for `[]` deps reading props/state, setup-without-cleanup, `setInterval|subscribe` without teardown) will flag every "wrong" example above.
