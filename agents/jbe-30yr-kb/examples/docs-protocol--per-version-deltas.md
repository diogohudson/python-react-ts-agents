# jbe-30yr examples — docs-protocol.md § Per-version deltas a reviewer must know

### §1 — Know the React 18→19 delta before reviewing: `forwardRef` is deprecated (ref is a prop), ref callbacks return cleanup, `<title>`/`<link>`/`<meta>` render natively and hoist, `use` reads promises/context in render, `useActionState` replaces `useFormState`, `<Context>` renders as provider, string refs are removed, and StrictMode double-invocation is a real detector.

**Simple — right**
```tsx
// React 19 — ref is a normal prop; no forwardRef.
function MyInput({ ref, ...props }: { ref?: React.Ref<HTMLInputElement> } & ComponentProps<"input">) {
  return <input ref={ref} {...props} />;
}
```

**Simple — wrong** — violates: "forwardRef is deprecated (ref is a prop)"
```tsx
import { forwardRef } from "react";

const MyInput = forwardRef<HTMLInputElement, …>((props, ref) => (
  <input ref={ref} {...props} />
));
```
Why it fails: React 19 marks `forwardRef` deprecated and makes `ref` a plain prop. The deprecated wrapper still works today but is the 18-style API; on a 19 codebase a reviewer should flag it and suggest the plain `function MyInput({ ref })` form. Advising "keep forwardRef" on a 19 project is the kind of version-blind delta miss this rule kills.

**Complex — right**
```tsx
// React 19 — title renders natively and hoists into <head>.
function Page() {
  return (
    <>
      <title>Edit quote #{id}</title> {/* native, hoisted — no react-helmet */}
      <QuickQuoteSection />
    </>
  );
}
```

**Complex — wrong**
```tsx
// Pulling react-helmet-async in "because react manages <head>" on a 19 project.
import { Helmet } from "react-helmet-async";

function Page() {
  return (
    <Helmet>
      <title>Edit quote #{id}</title>
    </Helmet>
  );
}
```
Why it fails: React 19 renders `<title>`/`<link>`/`<meta>` natively and hoists them, so the extra helmet dependency and its async wrapper are unnecessary on 19. Writing 18-era `<Helmet>` guidance and missing the native-19 path is a delta miss; the reviewer should drop the wrapper and let React hoist.

### §2 — Know the TypeScript 5→6 delta: `strict` is on by default and the default `target` is no longer ES5; `moduleResolution: "node"/"node10"` must become `nodenext`/`bundler`.

**Simple — right**
```jsonc
// tsconfig.json (TS 6) — no need to opt into strict; nodenext for ESM-style resolution.
{
  "compilerOptions": {
    "strict": true,            // still explicit, but 6 defaults it on
    "moduleResolution": "bundler",
    "target": "es2022"
  }
}
```

**Simple — wrong** — violates: "moduleResolution: "node"/"node10" must become nodenext/bundler"
```jsonc
{
  "compilerOptions": {
    "moduleResolution": "node"
  }
}
```
Why it fails: TS 6 drops support for the old `node`/`node10` resolution as a modern-module option — it must become `bundler` (Vite/Rolebundler) or `nodenext` (Node ESM). Leaving `"node"` breaks resolution of package `exports` and ESM packages; a TS 6 review must reject it and name the replacement.

**Complex — right**
```jsonc
// TS 5→6 port: `strict` no longer needs explicit opt-in; target no longer ES5.
{
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "bundler",
    "target": "esnext",
    "jsx": "react-jsx"
  }
}
```

**Complex — wrong**
```jsonc
// Carrying a TS 5 config verbatim into a 6.x upgrade.
{
  "compilerOptions": {
    "target": "es5",                 // still legal? TS 6 default dropped it
    "moduleResolution": "node",      // must be nodenext/bundler
    "strict": false                  // working against the new default
  }
}
```
Why it fails: A reviewer on the TS 5→6 delta should catch (a) default `target` is no longer ES5 (so classes/optional-chaining compile down unnecessarily, or worse, old assumptions about polyfills), (b) `moduleResolution: "node"` must become `nodenext`/`bundler`, and (c) explicitly turning `strict` back off fights the 6 default. Reading these lines and not flagging them is a delta miss you only notice if you know 6.

### §3 — Reject TypeScript 7.0 "Corsa" (Go `tsgo`) upgrades without a written plan covering `typescript-eslint`/`ts-jest`/`ts-morph`/programmatic-API compatibility — it is NOT a drop-in.

**Simple — right**
```md
TypeScript 7.0 "Corsa" — REJECT without a written tooling-compat plan covering:
- typescript-eslint (TS 7 breaks it)
- ts-jest / ts-morph
- programmatic-API consumers
```
Advice: stay on 6.x; do not recommend the 7.0 upgrade for this 6.x project.

**Simple — wrong** — violates: "it is NOT a drop-in"
```md
"TypeScript 7 is out, let's upgrade the package.json to ^7 and run npm install."
```
Why it fails: Recommending a bare `^7.0` bump treats Corsa as a drop-in major. TS 7 (Go `tsgo`) breaks `typescript-eslint`, `ts-jest`, `ts-morph`, and any programmatic-API consumer; a naive upgrade silently kills lint and Jest typing transforms. The rule demands a written tooling-compatibility plan be *rejected* without one, so a root-cause reviewer flags the missing plan before any version bump.

**Complex — right**
```md
TS7-Corsa review outcome:
- Root cause: ts-jest + typescript-eslint consume the TS programmatic API; TS 7's Go
  binary does not expose it the same way.
- Verdict: REJECT upgrade until a plan covers ts-jest@ts7 / typescript-eslint@ts7
  compatibility + a migration of programmatic introspec\tion call-sites.
```

**Complex — wrong**
```ts
// A dependency that shells out to the TS programmatic API, bumped to TS 7.
import ts from "typescript";
const program = ts.createProgram(configFileNames, opts); // breaks under tsgo
```
Why it fails: `ts.createProgram` (the programmatic API) is exactly what TS 7's Go port does not surface compatibly. Bumping the dep to TS 7 without a written migration of these `ts.*` call-sites is the forbidden bare upgrade — the reviewer must reject it and demand the compatibility plan §3 names (`typescript-eslint`/`ts-jest`/`ts-morph`/programmatic API).

### §4 — Know the Vite 7→8 delta: `rollupOptions` → `rolldownOptions`; minify default `oxc`; CSS minify default `lightningcss`; `esbuild` minify deprecated.

**Simple — right**
```ts
// vite.config.ts (Vite 8) — build block spells rolldownOptions, no minify override.
export default defineConfig({
  plugins: [react()],
  build: {
    rolldownOptions: {
      output: { codeSplitting: { groups: [
        { name: "vendor-react", test: /node_modules[\\/]react[\\/]/, priority: 50 },
      ] } },
    },
  },
});
```

**Simple — wrong** — violates: "`rollupOptions` → `rolldownOptions`"
```ts
// Porting a Vite 7 config — still spelling the old Rollup key.
export default defineConfig({
  plugins: [react()],
  build: {
    rollupOptions: { output: { manualChunks: (id) => id.includes("react") && "vendor" } },
  },
});
```
Why it fails: Vite 8 dropped `build.rollupOptions`; the Rolldown key is `build.rolldownOptions`. Copying a Vite 7 `rollupOptions` block verbatim is silently ignored (or errors), so splitting does nothing — a reviewer who does not know the §4 key rename cannot see why the chunking stopped.

**Complex — right**
```ts
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    // No minify override → oxc (Vite 8) minifies client JS.
    // No cssMinify override → lightningcss.
    rolldownOptions: { output: { manualChunks(id) {
      if (!id.includes("node_modules")) return;
      if (id.includes("/three/")) return "vendor-three";
      return "vendor-misc";
    } } },
  },
});
```

**Complex — wrong**
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    minify: "esbuild",            // deprecated in Vite 8
    cssMinify: "esbuild",         // not the default anymore
    rollupOptions: { … },         // stale Vite 7 key
  },
});
```
Why it fails: All three misses of the §4 delta at once — the `rollupOptions` key, the deprecated `esbuild` minifier, and the CSS minify default. Vite 8's defaults are `oxc` (JS) and `lightningcss` (CSS); pinning them to esbuild and keeping the Vite 7 key means slower builds and (for rollupOptions) no-op split config. The reviewer must flag each against the stored delta.

### §5 — Know the Tailwind 3→4 delta: no `tailwind.config.js`; `@import "tailwindcss"`; `@theme`; colors are `oklch`; `bg-gradient-*` → `bg-linear-*`; content detection is automatic (node_modules excluded).

**Simple — right**
```css
/* app.css (Tailwind 4) — CSS-first, no JS config, @theme tokens. */
@import "tailwindcss";
@theme {
  --color-brand: oklch(0.52 0.20 262);
}
```

**Simple — wrong** — violates: "no `tailwind.config.js`"
```js
// tailwind.config.js — the whole Tailwind 3 config file Tailwind 4 does not read.
module.exports = {
  content: ["./index.html", "./src/**/*.{ts,tsx}"],
  theme: { extend: { colors: { brand: "#4f46e5" } } },
};
```
Why it fails: Tailwind 4 is CSS-first — there is no `tailwind.config.js`; the `@theme` block in CSS replaces the JS `theme.extend`. Leaving the config file (and advising its content array) does nothing, and hard-coded `#4f46e5` hex colors also ignore 4's `oklch` color model. The reviewer must point to `@import "tailwindcss"` + `@theme`.

**Complex — right**
```jsx
// Tailwind 4 — bg-linear-* replaces bg-gradient-*.
<div className="bg-linear-to-r from-brand to-accent">…</div>
```

**Complex — wrong**
```jsx
// Stale Tailwind 3 syntax on a 4.x project.
<div className="bg-gradient-to-r from-brand to-accent">…</div>
```
Why it fails: Tailwind 4 renamed `bg-gradient-*` → `bg-linear-*`; on a 4.x install `bg-gradient-to-r` no longer produces the gradient (the class silently does nothing or unresolved). A reviewer applying 3-era gradient guidance misses the rename, and the content array habit born in 3 is moot because 4 detects content automatically (node_modules excluded).

### §6 — Know the TanStack Query 4→5 delta: `cacheTime` → `gcTime` (default 5 min); `isLoading` → `isPending` (new `isLoading` = pending && fetching); `useErrorBoundary` → `throwOnError`; `keepPreviousData` → `placeholderData`; `onSuccess`/`onError`/`onSettled` removed from `useQuery`.

**Simple — right**
```ts
// TanStack Query v5 — v5 API.
useQuery({
  queryKey: ["quote", id],
  queryFn: fetchQuote,
  staleTime: 60_000,
  gcTime: 5 * 60_000,        // was cacheTime
  throwOnError: true,        // was useErrorBoundary
});
```

**Simple — wrong** — violates: "`onSuccess`/`onError`/`onSettled` removed from `useQuery`"
```ts
useQuery({
  queryKey: ["quote", id],
  queryFn: fetchQuote,
  onSuccess: (d) => log(d),   // removed from useQuery in v5
});
```
Why it fails: v5 removed `onSuccess`/`onError`/`onSettled` from `useQuery` (they still exist on `useMutation`). Writing them on a v5 `useQuery` is dead code / a type error; a reviewer should suggest `useEffect` on `data` or a mutation observer, and otherwise know the rename.

**Complex — right**
```tsx
// v5: isLoading true ONLY while pending && fetching; isPending while no data.
const { isPending, isFetching, data } = useQuery({
  queryKey: ["quotes"],
  queryFn: listQuotes,
  placeholderData: keepPreviousData, // was keepPreviousData option
});
if (isPending && isFetching) return <Spinner />; // genuinely first load
```

**Complex — wrong**
```tsx
// v4 habit on v5: isLoading to mean "first load", keepPreviousData option form.
const { isLoading } = useQuery({
  queryKey: ["quotes"],
  queryFn: listQuotes,
  keepPreviousData: true,   // v4 option; v5 uses placeholderData
});
if (isLoading) return <Spinner />;
```
Why it fails: In v5 `isLoading` = `isPending && isFetching` (it is false during a background refetch with cached data), so guarding `<Spinner/>` on `isLoading` incorrectly skips the spinner on true first-load-while-refreshing and shows it in cases you did not intend; the intended "no data yet" test is `isPending`. And `keepPreviousData` as an option is the v4 name — v5 moves it into `placeholderData`. Knowing the 5 delta prevents both.

### §7 — For any uncertain API, fetch the OFFICIAL docs for the EXACT installed version (never `/latest/`, never memory), and confirm changed APIs against the version CHANGELOG / migration guide before advising.

**Simple — right**
```
Installed: React 19.2.8
Docs consulted: https://react.dev/reference/react  (react CHANGELOG for 19.x changed APIs)
```
STATED (with source): advice grounded in the exact installed version's docs, not `/latest/`.

**Simple — wrong** — violates: "never /latest/ and never memory"
```
"Per the TanStack docs at https://tanstack.com/query/latest/..., onSuccess is supported on useQuery."
```
Why it fails: `/latest/` answers the *latest* major — if the installed major is 5 and `/latest/` now points at a newer major (or the guide shows the 5 API only by luck), the advice can silently describe the wrong version. The rule wants the docs for the EXACT installed version (here v5's migration guide), so `/latest/` alone is insufficient evidence and must be pinned before quoting.

**Complex — right**
```
Installed: TanStack Query 5.79.0
Docs: https://tanstack.com/query/docs/reference/useQuery  (v5)
Changed APIs confirmed against the 4→5 migration guide: onSuccess removed from
useQuery; gcTime default 5 min. → advice: use isPending + useEffect.
```

**Complex — wrong**
```
# No doc fetch. Advising from memory:
"onSuccess still works on useQuery in v5 — remember the v4 signature."
```
Why it fails: The v5 migration guide explicitly lists `onSuccess`/`onError`/`onSettled` as REMOVED from `useQuery`. Advising from memory that they still work contradicts the installed version's guide and would silently ship broken callback wiring. The rule's contract is: fetch the docs for the exact installed version and the relevant migration guide, then cite the changed APIs — never quote memory over the guide you have not read.
