# jbe-30yr examples — vite.md § typescript-transpile-tsc

### §1 — Treat the Vite build as transpile-only (Oxc transformer) and run a separate type-check step — set the build script to `tsc -b && vite build` so type errors fail the build before bundling; never assume `vite build` catches type errors.

**Simple — right**

```jsonc
// package.json
{
  "scripts": {
    "build": "tsc -b && vite build"
  }
}
```

**Simple — wrong** — violates: "never assume `vite build` catches type errors"

```jsonc
// package.json
{
  "scripts": {
    "build": "vite build"
  }
}
```

Why it fails: Vite's build pipeline uses the Oxc transformer, which strips types per file with no cross-file typechecking. A `vite build` that only bundles will happily emit broken JS from a `.tsx` file that would fail `tsc` — the type error passes silently into `dist/`. §1 requires `tsc -b && vite build` so a type error aborts the build (non-zero exit) *before* the bundler ever runs.

**Complex — right**

```jsonc
// ui/package.json — see "build" + "build:types" scripts in the live ui/package.json
{
  "scripts": {
    "dev": "vite",
    "build:types": "tsc -b",
    "build:vite": "NODE_OPTIONS='--max-old-space-size=4096' vite build",
    "build": "export VITE_BUILD_ID=$(date -u +%Y%m%d%H%M%S) && npm run build:types && npm run build:vite",
    "preview": "vite preview"
  }
}
```

**Complex — wrong**

```jsonc
// ui/package.json — type-check stripped from the build chain
{
  "scripts": {
    "dev": "vite",
    "build:vite": "NODE_OPTIONS='--max-old-space-size=4096' vite build",
    "build": "export VITE_BUILD_ID=$(date -u +%Y%m%d%H%M%S) && npm run build:vite"
  }
}
```

Why it fails: the `build:types` (this project's alias for `tsc -b`) step that the live `ui/package.json` runs before `build:vite` is dropped, so the `&&` chain never executes a typecheck. A type error in `src/` now travels straight through the Rolldown/Oxc bundler into the emitted `dist/` bundle, and the CI build reports green — the exact "vite build assumed typechecking" failure §1 forbids. Keeping `build:types && build:vite` (or `tsc -b && vite build`) is what makes type errors fail the build before bundling.

### §2 — Run `tsc --noEmit` (optionally --watch) in a second process during development to surface type errors without blocking the fast dev server; never rely on the dev server alone to report type errors.

**Simple — right**

```bash
# terminal A — Vite dev server (fast HMR, no type checking)
npm run dev
# terminal B — watcher that surfaces type errors without blocking dev
npx tsc --noEmit --watch
```

**Simple — wrong** — violates: "never rely on the dev server alone to report type errors"

```bash
# terminal A — only Vite dev server running, no separate tsc watcher
npm run dev
```

Why it fails: Vite's dev server transpiles with the Oxc transformer and does not run a typechecker — it will serve a file that fails to satisfy the types as long as it is syntactically valid JS/TSX. With no `tsc --noEmit --watch` process, type errors surface only at `npm run build` (§1) or never, silently, during development. §2 requires a second `tsc --noEmit` process so type errors surface continuously without slowing the HMR server.

**Complex — right**

```bash
# ui/ — run the live `npm run dev` in one terminal (Vite server for fast HMR),
# and a separate `tsc --noEmit` watcher in another so type errors surface live.
npm run dev            # terminal A: vite, no type checking
npx tsc -b --watch     # terminal B: composite typecheck watcher against the tsconfig project references
```

**Complex — wrong**

```bash
# ui/ — only the Vite dev server running; no tsc watcher in a second process
npm run dev
```

Why it fails: this mirrors the project's real setup on dev (`ui/package.json` `dev: "vite"`) but omits the companion `tsc --noEmit`/`tsc -b --watch` process that would typecheck `src/` while the dev server runs. Without it, the `// @ts-expect-error`-less mis-typed query hook, form schema, or action functions get hot-reloaded and rendered fine (Oxc strips types) while the type errors sit invisible until `npm run build`. §2's separate watcher is the only way type errors "surface without blocking the fast dev server."

### §3 — Turn on `isolatedModules: true` so the per-file Oxc transformer never chokes on features like const enum or implicit type-only imports; never leave it off and write const-enum/implicit type imports.

**Simple — right**

```jsonc
// tsconfig.json
{
  "compilerOptions": {
    "isolatedModules": true
  }
}
```

**Simple — wrong** — violates: "never leave it off and write const-enum/implicit type imports"

```jsonc
// tsconfig.json
{
  "compilerOptions": {
    "isolatedModules": false
  }
}
```

```ts
// const-enum — only safe when isolatedModules is off, since a single-file
// transform must inline its values but cross-file references can't be resolved
const enum Status {
  DRAFT = "DRAFT",
  ACCEPTED = "ACCEPTED",
}
```

Why it fails: with `isolatedModules: false` the code can use a `const enum`, which the per-file Oxc transformer cannot inline (the transform only sees one file at a time, and const-enum members must be inlined at use sites). At build/dev the transformer either errors or leaves a dangling reference. §3 mandates `isolatedModules: true`, which forces the compiler to reject const-enum and implicit type-only imports up front so the per-file transform never trips on them.

**Complex — right**

```jsonc
// ui/tsconfig.app.json — isolatedModules is on (see ui/tsconfig.app.json; "erasableSyntaxOnly": true at line 24 reinforces no erasable-only-violating syntax)
{
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "bundler",
    "isolatedModules": true,
    "erasableSyntaxOnly": true,
    "verbatimModuleSyntax": true,
    "jsx": "react-jsx",
    "noEmit": true
  },
  "include": ["src"]
}
```

```ts
// /ui/src/features/quotes/types.ts — plain const object, safe under isolatedModules
export const QuoteStatus = {
  DRAFT: "DRAFT",
  ACCEPTED: "ACCEPTED",
} as const
export type QuoteStatus = (typeof QuoteStatus)[keyof typeof QuoteStatus]
```

**Complex — wrong**

```jsonc
// ui/tsconfig.app.json — isolatedModules disabled, letting const-enum slip in
{
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "bundler",
    "isolatedModules": false,
    "jsx": "react-jsx",
    "noEmit": true
  },
  "include": ["src"]
}
```

```ts
// /ui/src/features/payments/enums.ts — const enum, safe only under isolatedModules:false
const enum PaymentStatus {
  PENDING = "PENDING",
  SETTLED = "SETTLED",
}
export const statusLabel = (s: PaymentStatus): string => s === PaymentStatus.SETTLED ? "Paid" : "Pending"
```

Why it fails: dropping `isolatedModules: true` (an on-by-default-erasable lever already present in the live `ui/tsconfig.app.json` alongside `erasableSyntaxOnly: true`) permits the `const enum` above. Because the Oxc transformer processes one module at a time, it cannot resolve `PaymentStatus.SETTLED` used in a different file's call site — the member is not inlinable across the file boundary, so the build errors or emits a non-resolving runtime reference. §3 wants `isolatedModules: true` kept on so the per-file transform only ever sees fully-self-contained, erasable syntax.

### §4 — Set `verbatimModuleSyntax: true` and import types with `import type { … }` to keep type-only syntax explicit; never import a type without the `type` keyword so the bundler treats it as a runtime export.

**Simple — right**

```ts
import type { User } from "./models"
import { fetchUser } from "./api"

export async function load(id: string): Promise<User> {
  return fetchUser(id)
}
```

**Simple — wrong** — violates: "never import a type without the `type` keyword so the bundler treats it as a runtime export"

```ts
import { User } from "./models" // no `type` keyword — User is a pure type
import { fetchUser } from "./api"

export async function load(id: string): Promise<User> {
  return fetchUser(id)
}
```

Why it fails: `User` is a pure type, but without the `type` keyword the compiler cannot drop it as type-only. Under `verbatimModuleSyntax: true` the import keeps its `User` binding as a runtime import, and the bundler emits a runtime `require`/`import` for `./models` chasing a binding that has no runtime value — TS1361 "cannot be imported using this construct" or an unresolved runtime export. §4 requires `import type` so type-only imports are explicit and erased.

**Complex — right**

```ts
// /ui/src/features/quotes/hooks/use-quotes.ts — type-only imports are explicit
import { useQuery, type UseQueryResult } from "@tanstack/react-query"
import type { QuoteListFilters, QuoteSummary } from "../types"
import { listQuotes } from "../api/list-quotes"

export function useQuotes(filters: QuoteListFilters): UseQueryResult<QuoteSummary[]> {
  return useQuery({
    queryKey: ["quotes", filters],
    queryFn: () => listQuotes(filters),
  })
}
```

**Complex — wrong**

```ts
// /ui/src/features/quotes/hooks/use-quotes.ts — types imported without the `type` keyword
import { useQuery, UseQueryResult } from "@tanstack/react-query"
import { QuoteListFilters, QuoteSummary, listQuotes } from "../api/list-quotes"
```

Why it fails: `UseQueryResult`, `QuoteListFilters`, and `QuoteSummary` are interfaces/type aliases, but they are pulled into the runtime import specifiers (no `type` modifier). Under `verbatimModuleSyntax: true` (on in the live `ui/tsconfig.app.json:16`) the compiler keeps those bindings as runtime imports and errors that they are values used as types, and the bundler later chases them as real exports that never exist at runtime. The live file style — `import { useQuery, type UseQueryResult } from "@tanstack/react-query"` and a separate `import type` for the feature's aliases — is exactly the explicit `type`-keyword discipline §4 enforces.

### §5 — Include `types: ["vite/client"]` in the app tsconfig (or a `/// <reference types="vite/client" />`) so asset imports, import.meta.env, and the HMR API are typed, and keep skipLibCheck: true per the starter template; never leave Vite globals untyped so tsc errors on import.meta.env / .css / .svg.

**Simple — right**

```jsonc
// tsconfig.app.json
{
  "compilerOptions": {
    "types": ["vite/client"],
    "skipLibCheck": true
  },
  "include": ["src"]
}
```

**Simple — wrong** — violates: "never leave Vite globals untyped so tsc errors on import.meta.env / .css / .svg"

```jsonc
// tsconfig.app.json — no vite/client types
{
  "compilerOptions": {},
  "include": ["src"]
}
```

```ts
// importing an asset without vite/client types → tsc cannot type the .svg default export
import logo from "./assets/logo.svg"
const apiBase = import.meta.env.VITE_API_URL
```

Why it fails: `vite/client` pulls in ambient declarations for `import.meta.env`, the HMR API, and asset modules (`.css`, `.svg`, `.png`, etc.). Without it, `import logo from "./assets/logo.svg"` is TS2307 "Cannot find module" and `import.meta.env.VITE_API_URL` is an unknown property, so `tsc -b` fails even though the app runs. §5 requires `types: ["vite/client"]` so these globals are typed, and `skipLibCheck: true` so bundled `node_modules` `.d.ts` files do not drag the check.

**Complex — right**

```jsonc
// ui/tsconfig.app.json — mirrors the live file: "types": ["vite/client"] at line 10 and "skipLibCheck": true at line 11
{
  "compilerOptions": {
    "target": "es2023",
    "lib": ["ES2023", "DOM", "DOM.Iterable"],
    "module": "esnext",
    "types": ["vite/client"],
    "skipLibCheck": true,
    "moduleResolution": "bundler",
    "jsx": "react-jsx",
    "noEmit": true
  },
  "include": ["src"],
  "exclude": ["src/**/*.test.ts", "src/**/*.test.tsx", "src/**/__tests__/**"]
}
```

```ts
// /ui/src/lib/env.ts — typed via vite/client; no TS2307 or unknown-property errors
import.meta.env.VITE_API_URL satisfies string | undefined
export const apiUrl = import.meta.env.VITE_API_URL ?? "/api"
```

**Complex — wrong**

```jsonc
// ui/tsconfig.app.json — vite/client types stripped
{
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "bundler",
    "jsx": "react-jsx",
    "noEmit": true
  },
  "include": ["src"]
}
```

```ts
// /ui/src/lib/env.ts — asset/env references now untyped
import logo from "@/assets/logo.svg"
export const apiUrl = import.meta.env.VITE_API_URL ?? "/api"
```

Why it fails: without the `"types": ["vite/client"]` entry that the live `ui/tsconfig.app.json:10` carries, every `import.meta.env` access is TS2339 (property does not exist on ImportMetaEnv/ImportMeta) and every `@/assets/logo.svg` import is TS2307. The composite `tsc -b` build now fails on ambient Vite globals that §5 wants typed, and those errors fire even though the app bundles correctly — the exact "vite/client missing" failure mode. Keeping `"types": ["vite/client"]` (plus `skipLibCheck: true`) is the fix.

### §6 — Split configs via project references — a root tsconfig.json with `files: []` and references to tsconfig.app.json (src) and tsconfig.node.json (vite.config.ts), then drive both with `tsc -b`; never collapse app sources and vite.config.ts into one tsconfig so node vs DOM libs conflict.

**Simple — right**

```jsonc
// tsconfig.json
{
  "files": [],
  "references": [
    { "path": "./tsconfig.app.json" },
    { "path": "./tsconfig.node.json" }
  ]
}
```

**Simple — wrong** — violates: "never collapse app sources and vite.config.ts into one tsconfig so node vs DOM libs conflict"

```jsonc
// tsconfig.json — single, monolithic; app sources + vite.config.ts share one lib set
{
  "compilerOptions": {
    "lib": ["ES2023", "DOM", "DOM.Iterable"],
    "types": ["vite/client", "node"]
  },
  "include": ["src", "vite.config.ts"]
}
```

Why it fails: `vite.config.ts` imports Node packages (`node:path`, `node:url`, `process`) and runs under the `node` types, while `src/` needs `DOM`/`DOM.Iterable`. Collapsing both into one tsconfig forces a single `lib` + `types` set on code that needs opposite environments, producing a "cannot find name 'process'" vs "cannot find name 'document'" tug-of-war and muddying every check. §6 wants a root with `files: []` and references so each config checks only its own world.

**Complex — right**

```jsonc
// ui/tsconfig.json — exactly the live file: files:[] + references to app and node (ui/tsconfig.json:1-7)
{
  "files": [],
  "references": [
    { "path": "./tsconfig.app.json" },
    { "path": "./tsconfig.node.json" }
  ]
}
```

```jsonc
// ui/tsconfig.app.json — src/ checked against DOM + vite/client (live file: lib DOM/ES2023, types vite/client)
{
  "compilerOptions": {
    "lib": ["ES2023", "DOM", "DOM.Iterable"],
    "module": "esnext",
    "moduleResolution": "bundler",
    "types": ["vite/client"],
    "jsx": "react-jsx",
    "noEmit": true
  },
  "include": ["src"]
}
```

```jsonc
// ui/tsconfig.node.json — vite.config.ts checked against Node only (live file: types ["node"], include vite.config.ts)
{
  "compilerOptions": {
    "lib": ["ES2023"],
    "module": "esnext",
    "moduleResolution": "bundler",
    "types": ["node"],
    "noEmit": true
  },
  "include": ["vite.config.ts"]
}
```

**Complex — wrong**

```jsonc
// ui/tsconfig.json — app and node configs collapsed into a single tsconfig
{
  "compilerOptions": {
    "lib": ["ES2023", "DOM", "DOM.Iterable"],
    "module": "esnext",
    "moduleResolution": "bundler",
    "types": ["vite/client", "node"],
    "jsx": "react-jsx",
    "noEmit": true
  },
  "include": ["src", "vite.config.ts"]
}
```

Why it fails: the project's actual layout is the three-file split — `ui/tsconfig.json` with `files: []` and references (lines 1-7), `ui/tsconfig.app.json` for `src/` typed against `DOM`+`vite/client`, and `ui/tsconfig.node.json` for `vite.config.ts` typed against `Node` only. Folding those into one tsconfig `include: ["src", "vite.config.ts"]` forces the DOM lib onto `vite.config.ts` (which uses `node:path`/`process`) and the node types onto `src` DOM code — `tsc -b` then produces conflicting "cannot find name" errors for the same identifiers across the two worlds. §6's project references keep the node config and app config cleanly separated so each checks the right built-ins.

### §7 — Give tsconfig.node.json `module: 'nodenext'`, `types: ['node']`, and include only vite.config.ts so the config file checks under Node resolution separate from DOM app code; never use browser/DOM globals or bundler resolution inside vite.config.ts's own tsconfig.

**Simple — right**

```jsonc
// tsconfig.node.json
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "types": ["node"]
  },
  "include": ["vite.config.ts"]
}
```

**Simple — wrong** — violates: "never use browser/DOM globals or bundler resolution inside vite.config.ts's own tsconfig"

```jsonc
// tsconfig.node.json — browser resolution + no node types in the config's own tsconfig
{
  "compilerOptions": {
    "lib": ["ES2023", "DOM", "DOM.Iterable"],
    "module": "esnext",
    "moduleResolution": "bundler"
  },
  "include": ["vite.config.ts", "src"] // drags DOM code into the node config
}
```

Why it fails: `vite.config.ts` calls `__dirname`, `process`, `node:path` — identifiers that exist only under the `node` types and Node-style module resolution. With `DOM` libs and `bundler` resolution in its own tsconfig, `__dirname`/`process`/`node:path` are "cannot find name" errors, and dragging `src` in makes DOM code leak into the Node config. §7 requires `module: 'nodenext'`-family resolution + `types: ['node']` + an `include` limited to `vite.config.ts`.

**Complex — right**

```jsonc
// ui/tsconfig.node.json — mirrors the live file: types ["node"] (line 7) and include ["vite.config.ts"] (line 23)
{
  "compilerOptions": {
    "tsBuildInfoFile": "./node_modules/.tmp/tsconfig.node.tsbuildinfo",
    "target": "es2023",
    "lib": ["ES2023"],
    "module": "esnext",
    "types": ["node"],
    "skipLibCheck": true,
    "moduleResolution": "bundler",
    "verbatimModuleSyntax": true,
    "moduleDetection": "force",
    "noEmit": true
  },
  "include": ["vite.config.ts"]
}
```

```ts
// ui/vite.config.ts — Node APIs only; the app DOM code stays out (see ui/tsconfig.node.json include)
import path from "node:path"
import { defineConfig } from "vitest/config"
import react from "@vitejs/plugin-react"
import tailwindcss from "@tailwindcss/vite"

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: {
    alias: { "@": path.resolve(__dirname, "./src") },
  },
  // ...
})
```

**Complex — wrong**

```jsonc
// ui/tsconfig.node.json — node types dropped, bundler resolution + DOM lib, src included
{
  "compilerOptions": {
    "lib": ["ES2023", "DOM", "DOM.Iterable"],
    "module": "esnext",
    "moduleResolution": "bundler",
    "types": ["vite/client"]
  },
  "include": ["vite.config.ts", "src"]
}
```

Why it fails: the live `ui/tsconfig.node.json` ships `"types": ["node"]` and `"include": ["vite.config.ts"]` so the config file alone checks under Node resolution, cleanly apart from `src/` (which `ui/tsconfig.app.json` checks against DOM + `vite/client`). Swapping in DOM libs, `bundler` resolution, and `include: ["vite.config.ts", "src"]` makes `__dirname`/`process`/`node:path` resolve as errors in `vite.config.ts` and drags the whole React app into the Node config — one tsconfig trying to satisfy two incompatible environments. §7 keeps the node tsconfig Node-only, including exactly `vite.config.ts`.
