# jbe-30yr examples — performance.md § bundle-and-tree-shaking

Rules §1-5 of the "Bundle & tree-shaking (no barrel files)" section. Complex examples use the real Quotery stack (React 19 / Vite 8 / TS 6 / Tailwind 4 / TanStack Query 5) and cite real files under `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui` or `/landing_page` where the rule maps to existing code.

### §1 — Use named imports so bundlers can prune unused exports; never namespace imports that pull in the whole module
**Simple — right**
```ts
// format.ts
export function formatCurrency(v: number): string { /* … */ }
export function formatPercent(v: number): string { /* … */ }

// usage — only formatCurrency is pulled in, formatPercent is tree-shaken
import { formatCurrency } from "./format"
const total = formatCurrency(1299.5)
```
**Simple — wrong**
```ts
import * as utils from "./format"
const total = utils.formatCurrency(1299.5) // formatPercent is also in the bundle
```
Why it fails: by §1, `import * as` binds the entire module namespace, so the bundler must keep every export of `./format` (including `formatPercent`, which is never called) because the consumer code could reference it via `utils.<anything>`. A statically-analyzed named import tells the bundler exactly which export is used, allowing the rest to be pruned. This is the exact anti-pattern in the section: "namespace imports (import * as utils) that pull in the entire module even when only one export is used."
**Complex — right**
Real project code at `ui/src/features/insights/components/ai-sidebar.tsx:11` — the component imports just the one hook from its leaf module via a named import:
```tsx
// ai-sidebar.tsx — React 19 / TS 6
import { useAIConversation, type EditTarget } from "../hooks/use-ai-conversation"
```
Only `useAIConversation` (plus the `EditTarget` type) becomes a hard dependency; Vite prunes the sibling exports of `use-ai-conversation.ts`.
**Complex — wrong**
Real test file at `ui/src/features/insights/components/ai-sidebar.test.tsx:17`:
```tsx
import * as hooks from "../hooks"
```
Why it fails: `import * as hooks` binds the whole `hooks` namespace (`useBoardsQuery`, `useCreateBoard`, `useCreateWidget`, `useExecuteSql`, … roughly 20 functions per `ui/src/features/insights/hooks.ts:43-334`). In a thrown-together test that is harmless, but carried into ship code it forces Vite to retain every exported hook in the module — even the ones the consumer never calls — defeating tree-shaking per §1. Use a named import from the leaf (`import { useBoardsQuery } from "../hooks/hooks.ts"`) so only the single hook ships.

### §2 — Import directly from leaf modules; never through a barrel index that re-exports everything
**Simple — right**
```ts
// ui/ (leaf file) icons/close.ts only exports what it owns
import { Close } from "./icons/close"
```
**Simple — wrong**
```ts
import { Close } from "./icons" // icons/index.ts re-exports every icon
```
Why it fails: by §2, importing from a barrel (`icons/index.ts`) that `export * from` each leaf defeats tree-shaking — the bundler must evaluate the entire barrel to resolve `Close`, pulling every re-exported icon into the graph (whether or not each survives minification is version-dependent; the module is parsed and its reachable side effects retained). A leaf-level named import lets the bundler resolve exactly one module. This is the section's core: "never import from a barrel file (index.ts) that re-exports every module, defeating tree-shaking."
**Complex — right**
Real project code — import the router value from its leaf module (`ui/src/app/router/index.tsx` is the barrel; the equivalent leaf-idiomatic import skips it):
```tsx
// ui/src/app/App.tsx — React 19 / Vite 8
import { RouterProvider } from "react-router-dom"
import { createRouter } from "@/app/router/create-router" // hypothetical leaf; never the barrel
```
When a leaf exists, prefer it. The concrete fix idiom below shows the same rule applied to the hooks barrel.
**Complex — wrong**
Real project code at `ui/src/app/App.tsx:10, router barrel` and `ui/src/features/insights/components/ai-sidebar.tsx:13`:
```tsx
// App.tsx:10 — imports from the router barrel index
import { router } from "@/app/router/index"

// ai-sidebar.tsx:13 — imports hook exports from the module barrel
import { useCreateDataset, useCreateWidget, useAiEditWidget, useExecuteBoard } from "../hooks"
```
Why it fails: both import from a barrel module. `@/app/router/index.tsx` re-exports every route guard (`require-auth`, `require-tenant-active`, `require-can`, `require-feature-flag`, `paths`, …), and `../hooks` (`ui/src/features/insights/hooks.ts:43-334`) re-exports ~20 mutation/query hooks. A single named import forces the bundler to evaluate the entire barrel and carry its full re-export graph into the initial chunk. Per §2 the barrel must be dismantled and `ai-sidebar.tsx` should import `useCreateDataset` etc. from their leaf `hooks.ts` module directly — keeping a barrel alive makes tree-shaking a no-op there.

### §3 — Keep ES module syntax through the toolchain so bundlers can statically prune; never Babel-transpile to CommonJS
**Simple — right**
```ts
// vite.config.ts — leave modules as ESM; do not set modules:"cjs"
export default defineConfig({ build: { target: "esnext" } })
```
**Simple — wrong**
```js
// .babelrc — preset-env converts ESM → CJS
{ "presets": [["@babel/preset-env", { "modules": "cjs" }]] }
```
Why it fails: by §3, converting `import/export` to CommonJS `require()` destroys the static export graph. `require()` is a runtime call — the bundler can no longer see statically which exports a module consumes, so it must retain entire modules rather than pruning unused exports. ESM's static `import`/`export` statements are what give webpack/Vite the information to tree-shake; CJS has none.
**Complex — right**
Real project config — the Quotery UI is ESM-first and does **not** transpile to CJS:
```ts
// ui/vite.config.ts — React 19 / Vite 8 / TS 6
import { defineConfig } from "vite"
import react from "@vitejs/plugin-react"

export default defineConfig({
  plugins: [react()], // @vitejs/plugin-react leaves ESM imports intact for Rollup to prune
  build: { target: "esnext", modulePreload: true },
})
```
This matches `ui/package.json:5` (`"type": "module"`); no `@babel/preset-env` `modules:"cjs"` step exists in the build, so Rollup keeps the static import graph and can tree-shake the app's own exports.
**Complex — wrong**
A barrel + namespace pattern (see §1) that only functions when ESM is intact; the moment a `babel.config.js` with `modules: "cjs"` is added ahead of the bundler, this import stops being statically prunable:
```ts
// .babelrc (would sit at ui/ repo root — DO NOT ADD)
{ "presets": [["@babel/preset-env", { "targets": "defaults", "modules": "cjs" }]] }

// ui/src/features/insights/hooks.ts consumer — CJS now forces the whole module to load
import * as hooks from "../hooks"
```
Why it fails: with `modules:"cjs"`, the `import * as hooks from "../hooks"` file becomes a `const hooks = require("../hooks")` statement. CommonJS has no static export metadata, so Rollup/webpack cannot prove which `hooks.*` fields are used and must ship the entire module + its require tree. This directly violates §3: "let Babel transpile modules to CommonJS so the bundler cannot statically prune unused exports." The Quotery project correctly omits such a config, but the moment one is introduced the §1/§2 barriers stop tree-shaking.

### §4 — Declare sideEffects:false (or a precise list) so pure modules can be dropped; never leave it to guesswork
**Simple — right**
```json
{ "name": "my-pkg", "sideEffects": false }
```
**Simple — wrong**
```json
{ "name": "my-pkg", "version": "1.0.0" } // no "sideEffects" field
```
Why it fails: by §4, without `sideEffects: false` the bundler assumes each module may have side effects and keeps unused modules it could otherwise drop. Marking the package `sideEffects: false` signals every module is pure (no top-level `fetch`, `window` mutation, etc.), letting webpack/Rollup prune entire unused files, not just exports. Leaving it unset is the section's "let the bundler guess about side effects."
**Complex — right**
Real project code — the Quotery app `ui/package.json` omits `sideEffects`, so this is the fix to apply (framework packages the app depends on already declare it, e.g. TanStack Query 5 ships `"sideEffects": false` in its `package.json`), plus an explicit `sideEffects` field when the array form is warranted:
```json
// ui/package.json (React 19 / Vite 8 / TS 6 app) — add
{
  "sideEffects": ["**/*.css", "**/*.test.tsx"]
}
```
The precise list keeps Tailwind 4's CSS side-effectful (it must load) while letting Rollup drop pure TS modules (most of `ui/src/features/*/hooks.ts`, pure type/value modules) that are not referenced.
**Complex — wrong**
Real project code (`ui/package.json:5` sets only `"type": "module"`) plus a blanket assumption:
```json
// ui/package.json — configuration file, line 5 (no "sideEffects" anywhere)
{
  "type": "module",
  // ❌ no "sideEffects" field declared
}
```
Why it fails: with no `sideEffects` declared, the module author leaves tree-shaking to fragile heuristics. For a package consumed elsewhere (or vendored into a monorepo), the bundler cannot be sure a given `node_modules`/in-repo module has no top-level side effect, so it imports it eagerly. Per §4 this is exactly "leave the bundler to guess about side effects, forcing it to keep unused modules." Setting `"sideEffects": false` (or the precise CSS-aware list) is the required, explicit declaration.

### §5 — Verify tree-shaking results with bundle analysis tools; never track unused code manually at scale
**Simple — right**
```bash
npx vite-bundle-visualizer --config vite.config.ts   # Vite 8: visualize emitted chunks
# or
npx source-map-explorer dist/assets/*.js
```
**Simple — wrong**
```bash
# "trust me, I removed the unused exports by hand"
grep -rn "formatPercent" src --include=*.tsx
```
Why it fails: by §5, `grep` cannot see the *emitted* bundle — tree-shaking failures come from the bundler graph (barrels, `import *`, CJS, side-effects), not from a single source string. Manually tracking every symbol at scale misses the case where a module survives because a barrel re-exports it, or where minification leaves an empty module shell. A bundle analyzer shows the actual per-chunk size and which modules landed, grounding the decision in emitted evidence.
**Complex — right**
Real project stack — run Rollup/bundle-visualizer after changing `vite.config.ts` / adding an import, and watch the insight-board route chunk:
```bash
# ui/ — Vite 8 + React 19
npx vite-bundle-visualizer
# opens a graph; confirm ui-chunk-insights-board.js stays small after importing useBoardsQuery
```
Grounds the §1-§3 decisions: after switching `ai-sidebar.tsx:13` from the `../hooks` barrel to leaf imports and setting `sideEffects`, re-run the analyzer and verify the hooks module no longer appears as a parent of unrelated route chunks.
**Complex — wrong**
Claiming an optimization worked without inspecting the emitted bundle — Real project code `ui/src/features/insights/components/ai-sidebar.tsx:13` still imports from the `../hooks` barrel, verified only by source grep:
```bash
grep -rn "useCreateDataset" ui/src --include='*.tsx'   # passes, source-level
# ❌ never runs a bundle analyzer, so the retained hooks barrel is invisible
```
Why it fails: the symbol exists in source and the `import { useCreateDataset … } from "../hooks"` barrel (see §2) still drags the entire `hooks.ts` module into the graph. A source `grep` gives false confidence; by §5 the only proof of tree-shaking is the emitted bundle — run `vite-bundle-visualizer` and confirm `hooks.ts` is not retained as an ancestor of unrelated chunks. No analyzer run means the §2 barrel regression goes undetected.
