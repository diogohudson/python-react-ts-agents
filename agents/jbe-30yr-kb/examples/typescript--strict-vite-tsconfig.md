# jbe-30yr examples — typescript.md § strict-vite-tsconfig

### §1 — Set `strict: true` for all Vite app configs so the entire strict family (strictNullChecks, noImplicitAny, strictFunctionTypes, ...) is on by default.

**Simple — right**
```jsonc
// tsconfig.app.json
{
  "compilerOptions": {
    "strict": true,
    "target": "es2023",
    "module": "esnext"
  }
}
```

**Simple — wrong** — violates: "Set `strict: true` ... so the entire strict family is on by default"
```jsonc
{
  "compilerOptions": {
    "strictNullChecks": true,
    "noImplicitAny": true
  }
}
```
Why it fails: Opting into only two members of the strict family silently leaves the rest off — strictFunctionTypes, strictBindCallApply, noImplicitThis, etc. are not enabled, so the compiler accepts code the strict preset rejects. Referencing `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/tsconfig.app.json`, the real Vite app config sets `strict: true`, which turns the whole family on in one line.

**Complex — right**
```tsx
// features/clients/components/delivery-address-form.tsx (shape)
type AddressFormValues = { city: string; zip: string };
export function useDeliveryAddressForm() {
  const firstName = maybeUndefined; // : string | undefined from a source field
  //    strictNullChecks forces you to admit undefined can reach `.length`:
  const len: number = firstName?.length ?? 0; // handle absence before use
  return { len };
}
```
Because `strict: true` is on in `tsconfig.app.json`, `firstName` cannot silently flow into a `string` parameter — the compiler flags it and you narrow with `??` / optional chaining.

**Complex — wrong**
```tsx
function renderArea(a: Area) {
  // a.height is `number` at runtime only when the caller guarantees it
  logUnits(a.height * a.width); // a.height could be undefined
}
```
Why it fails: With `strict: true` in the Vite app tsconfig, the parameters to `renderArea` carry full null/undefined info and are checked for FunctionTypes too. The moment a caller can pass something where `a.height` is `number | undefined`, `strict` (via strictNullChecks) flags the multiplication — a non-strict config would compile it silently and crash at runtime.

---

### §2 — Enable `moduleResolution: 'bundler'` with `module: 'esnext'` for Vite so imports resolve with bundler semantics for TS/TSX extensions.

**Simple — right**
```jsonc
{
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "bundler",
    "jsx": "react-jsx",
    "allowImportingTsExtensions": true
  }
}
```

**Simple — wrong** — violates: "Enable `moduleResolution: 'bundler'` with `module: 'esnext'` ... so imports resolve with bundler semantics"
```jsonc
{
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "node"
  }
}
```
Why it fails: `moduleResolution: "node"` resolves modules with legacy CommonJS/Node semantics, which cannot resolve extensionless or `.ts`/`.tsx` imports the way Vite's bundler does. Vite resolves imports like a bundler (allowing extensionless and `@/` alias paths), so `node` resolution produces "cannot find module" errors the bundled build would otherwise allow. `tsconfig.app.json` in the ui sets `moduleResolution: "bundler"` + `module: "esnext"`.

**Complex — right**
```tsx
import { useQuery } from "@tanstack/react-query";
import { FeeBreakdown } from "@/features/tenant-settings/types/fees";
import type { PortalMe } from "@/features/client-portal/types";
// Extensionless "./types/fees" and "@/" alias resolve under bundler resolution,
// exactly as Vite's resolver does at build time.
```

**Complex — wrong**
```tsx
import QuoteRow from "./types/quote-row.tsx";
```
Why it fails: Under `node` resolution this `.tsx` path is not canonical for the importer package, and even under `bundler` you must not collide with `allowImportingTsExtensions` misuse. In the real project the fix is the opposite direction: keep extensionless imports and let bundler semantics (the actual `moduleResolution: "bundler"` in Vite) do the resolving — writing explicit `.tsx` extensions fights both Vite and the tsconfig's `allowImportingTsExtensions` intent.

---

### §3 — Turn on `noEmit: true` in the app tsconfig because Vite only transpiles and type checking is a separate `tsc` step.

**Simple — right**
```jsonc
{
  "compilerOptions": {
    "noEmit": true,
    "jsx": "react-jsx"
  }
}
```

**Simple — wrong** — violates: "Turn on `noEmit: true` in the app tsconfig because Vite only transpiles"
```jsonc
{
  "compilerOptions": {
    "outDir": "dist",
    "jsx": "react-jsx"
  }
}
```
Why it fails: Telling tsc to emit (`outDir`) makes it write JS alongside Vite's own build output, producing stale/duplicate artifacts. Vite emits the bundle; tsc's only job here is type checking, so `noEmit: true` prevents tsc from touching disk. Both `ui/tsconfig.app.json` and `landing_page/tsconfig.app.json` set `noEmit: true`.

**Complex — right**
```jsonc
// ui/tsconfig.app.json (combined with references in tsconfig.json)
{
  "compilerOptions": {
    "noEmit": true,
    "moduleResolution": "bundler",
    "verbatimModuleSyntax": true
  },
  "include": ["src"]
}
```
Type checking is run as its own step (e.g. `npx tsc -p tsconfig.app.json --noEmit`) separate from `vite build`, so Vite transpiles and tsc only validates.

**Complex — wrong**
```jsonc
{
  "compilerOptions": {
    "noEmit": false,
    "declaration": true,
    "outDir": "dist-ts"
  }
}
```
Why it fails: With `noEmit: false` and `declaration`, tsc starts emitting `.js` + `.d.ts` files. In a Vite app nothing consumes those — Vite already produced the real `dist`, and the stray emit dir only drifts from what ships. `noEmit: true` keeps tsc purely a type-checker, matching how the project runs `tsc` as a separate CI/branch-gate step.

---

### §4 — Enable `noUncheckedIndexedAccess: true` so array and index-signature reads include `undefined`, forcing you to handle possible absence.

**Simple — right**
```ts
const first: string | undefined = rows[0];
if (first === undefined) return;
saveName(first); // narrows to string after the guard
```

**Simple — wrong** — violates: "Enable `noUncheckedIndexedAccess: true` so array and index-signature reads include `undefined`"
```ts
const row = rows[0];
saveName(row); // row is `string | undefined`, saveName wants string
```
Why it fails: Without `noUncheckedIndexedAccess`, `rows[0]` is typed `string` and this compiles, but an empty array crashes at runtime. With the flag on, `rows[0]` is `string | undefined` and the compiler forces the guard before the call. The ui turns this flag on, and real code narrows accordingly.

**Complex — right**
```tsx
// features/insights/components/ai-preview-renderer.tsx (lines 43-50)
function buildPreview(rows: string[][], columns: string[]) {
  return rows.map((row, i) => {
    const cellValue: string | undefined = row[i];
    const value = cellValue ?? "";
    return { value: rows[0]?.[0] ?? "—", label: columns[i] ?? "" };
  });
}
```
Here `row[i]`, `rows[0][0]`, and `columns[i]` are each typed to include `undefined`; the `?? ""` / optional chaining is what makes the reads safe, which is exactly what `noUncheckedIndexedAccess` demands.

**Complex — wrong**
```tsx
const firstBoardName = result.data[0].name; // data could be [] or undefined
setName(firstBoardName); // raw index read with no undefined handling
```
Why it fails: This skips the missing-absence guard. Under `noUncheckedIndexedAccess`, `result.data[0]` is `Board | undefined` (and `data` itself can be `undefined` from a query), so `.name` is a type error — the compiler refuses the blind index. The fix is the inline test or `?? ""` guard shown above, still relying on the flag to catch it.

---

### §5 — Enable `exactOptionalPropertyTypes: true` so optional props reject explicit `undefined` and are truly optional.

**Simple — right**
```tsx
type ProfileCardProps = {
  name: string;
  badge?: string; // truly optional: the prop key is absent, not present-with-undefined
};
export function ProfileCard({ name, badge }: ProfileCardProps) {
  return badge ? <Badge>{badge}</Badge> : null;
}
<ProfileCard name="Diogo" />   // ok: badge key entirely absent
<ProfileCard name="Diogo" badge="Owner" /> // ok
```

**Simple — wrong** — violates: "Enable `exactOptionalPropertyTypes: true` so optional props reject explicit `undefined`"
```tsx
<ProfileCard name="Diogo" badge={maybeBadge} /> // maybeBadge: string | undefined
```
Why it fails: Under `exactOptionalPropertyTypes`, an optional prop is only satisfied if the key is present with a value of its exact type, or absent. Passing `badge={string | undefined}` is rejected because the prop is then present with type `undefined`, which the declared `badge?: string` does not allow. Drop the flag or narrow `maybeBadge` to `string` first.

**Complex — right**
```tsx
// features/quotes + TanStack Query 5 style
type LineEditorProps = {
  index: number;
  item: QuoteLineItem;
  onRemove?: LineItemId; // optional — omit the key entirely when not removable
};
export function LineEditor({ index, item, onRemove }: LineEditorProps) {
  return (
    <Row>
      <Quantity value={item.qty} />
      {onRemove !== undefined && <RemoveButton id={onRemove} onClick={remove} />}
    </Row>
  );
}
<LineEditor index={0} item={line} />; // no onRemove key: exactOptionalPropertyTypes happy
```

**Complex — wrong**
```tsx
<LineEditor index={0} item={line} onRemove={removeable ? id : undefined} />
```
Why it fails: The ternary produces `LineItemId | undefined` for the `onRemove` key. With `exactOptionalPropertyTypes: true`, passing the key set to `undefined` is invalid even though `undefined` is the "absence" value — the optional prop must either be omitted or hold a real `LineItemId`. This is the exact class of bug the flag catches that `strict` alone does not.

---

### §6 — Enable `verbatimModuleSyntax: true` and use `import type` for types-only imports so syntax is preserved for isolated modules and tree-shaking.

**Simple — right**
```ts
import { useQuery } from "@tanstack/react-query"; // value import
import type { QuoteResponse } from "@/api/types"; // type-only import
export function fetchQuote(id: string): Promise<QuoteResponse> {
  return api.quote.byId(id).then((r) => r.data);
}
```

**Simple — wrong** — violates: "Enable `verbatimModuleSyntax: true` and use `import type` for types-only imports"
```ts
import { QuoteResponse, fetchQuote } from "@/api/types";
//                 ^^^^^^^^^^^^  this name is a type, not a runtime value
```
Why it fails: `QuoteResponse` is an interface — a type — but it is imported through the value import. Under `verbatimModuleSyntax`, tsc keeps the import verbatim; the emitted JS would try to `import { QuoteResponse }`, which does not exist at runtime, breaking the build. Every type must come through `import type` (as seen throughout `ui/src`, e.g. `PortalAuthProvider.tsx:4` uses `import type { PortalMe }`).

**Complex — right**
```tsx
// app/layout/recollection-banner.tsx (pattern)
import { useQuery } from "@tanstack/react-query";
import type { RecollectionBanner } from "@/features/billing/types";
import type { AuthUser } from "@/features/auth/types"; // path shown in ui/tests
export function RecollectionBanner() {
  const { data } = useQuery({ queryKey: ["banner"], queryFn: () => api.get() as Promise<RecollectionBanner> });
  return data ? <Banner text={data.text} /> : null;
}
```
All type-only names use `import type`, so verbatim emit produces a clean value import of only `useQuery` — nothing spurious reaches the bundle.

**Complex — wrong**
```tsx
import { useQuery, type UseQueryResult } from "@tanstack/react-query";
// mixing value + inline `type` is fine, BUT the pattern breaks when:
import { RecollectionBanner } from "@/features/billing/types";
const text: RecollectionBanner = ...; // type fetched through a value import
```
Why it fails: When a project declares `verbatimModuleSyntax: true`, importing a type without `import type` leaves the name in the emitted module specifier. The bundler/tree-shaker sees a named export that does not exist and errors, so the `RecollectionBanner` type import must be `import type { RecollectionBanner }`. The tail blend `type UseQueryResult` is legal; the separately-imported bare type is the violation.

---

### §7 — Keep `skipLibCheck: true` and `noEmit: true`, and run `tsc --noEmit` (or `tsc -b`) as a separate build/CI step alongside the Vite build.

**Simple — right**
```bash
npx tsc -b       # type-check only (respects noEmit), separate from vite build
npx vite build   # emit
```

**Simple — wrong** — violates: "Keep `skipLibCheck: true` and `noEmit: true`, and run `tsc --noEmit` ... alongside the Vite build"
```bash
vite build  # build and ship, never running tsc in CI
```
Why it fails: Vite transpiles individual files with esbuild and performs no type checking. Skipping the `tsc` step means type errors ship silently to production. CI must run `tsc` as a separate gate. Both ui and landing_page tsconfigs keep `skipLibCheck: true` and `noEmit: true` so `tsc` stays fast and emit-free.

**Complex — right**
```jsonc
// ui/tsconfig.json (project references pattern)
{
  "files": [],
  "references": [{ "path": "./tsconfig.app.json" }]
}
```
```bash
# CI / pre-push gate — the two steps stay separate:
npx tsc -p tsconfig.app.json --noEmit
npm run build   # vite build emits the bundle
```
Running `tsc` by project reference (`tsc -b`) type-checks `src` under `noEmit`, then Vite builds — two clean stages that never emit the same files.

**Complex — wrong**
```bash
npm run build   # vite build only
```
Why it fails: Without the separate `tsc --noEmit` step, a `TypeError`-at-runtime class of bug (a missing field on a zod-inferred type, an optional prop set to undefined, an out-of-range index) sails through the Vite build because esbuild discards types before checking them. The strict family settings are only useful when the `tsc` step that enforces them actually runs as a gate.
