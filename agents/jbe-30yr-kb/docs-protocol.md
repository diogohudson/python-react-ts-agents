# jbe-30yr knowledge base — version detection & docs protocol
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Version detection precedence

For each runtime/tool, resolve the INSTALLED version in this order, stopping at the first hit that reports a concrete version:

1. Lockfile — `package-lock.json` / `pnpm-lock.yaml` / `yarn.lock` (source of truth for the installed tree).
2. `package.json` — declared range (may be wider than installed).
3. `npm ls <pkg> --depth=0` / `pnpm why <pkg>` — the resolved, actually-installed version.
4. Runtime probe — `node -p "require('<pkg>/package.json').version"` (from the project dir), or `import.meta`/browser console for the running app.

When a range is `^19.2.0` but `npm ls` reports `19.2.8`, the INSTALLED version governs behavior; the declared range governs what CI may install. STATE the resolved versions before any advice. Never advise from memory on a version you have not resolved.

## The frontend version fingerprint (this project, Aug 2026)

- **React 19.x** (installed 19.2.x). No React 20 exists. React Compiler is OPT-IN — never assume the compiler is active unless the plugin config (e.g. `@vitejs/plugin-react` with compiler, or `babel-plugin-react-compiler`) is present.
- **TypeScript 6.x** — the final JS-based release (strict on by default; `moduleResolution` must be `nodenext`/`bundler`). TypeScript 7.0 "Corsa" (Go `tsgo`) is NOT a drop-in: it breaks `typescript-eslint`, `ts-jest`, `ts-morph`, and programmatic-API consumers; do not recommend upgrading a 6.x project to 7.x.
- **Vite 8.x** — Rolldown bundler, Oxc transpiler/minifier, Lightning CSS. `build.rolldownOptions` replaces `build.rollupOptions`. `vite build` is transpile-only; typechecking is a separate `tsc` step.
- **Tailwind 4.x** — CSS-first `@theme` config; no `tailwind.config.js`. 4.3 current, 4.2 in this project.
- **TanStack Query 5.x** — v5 API: `isPending`, `gcTime`, `throwOnError`, and `onSuccess`/`onError`/`onSettled` removed from `useQuery` (still on `useMutation`).
- **React Router 7.x** (data mode). v8 exists and is "generally non-breaking", but upgrade only with project sign-off.
- **Node 20.19+ / 22.12+** (Vite 8 requirement).

## Per-version deltas a reviewer must know

- **React 18 → 19:** `forwardRef` deprecated (ref is a prop); ref callbacks return cleanup; `<title>`/`<link>`/`<meta>` render natively and hoist; `use` reads promises/context in render; `useActionState` replaces `useFormState`; `<Context>` renders as provider; string refs removed; StrictMode double-invocation is a real detector.
- **TypeScript 5 → 6:** `strict` on by default; default `target` no longer ES5; `moduleResolution: "node"/"node10"` must become `nodenext`/`bundler`.
- **TypeScript 6 → 7 (Corsa):** not a drop-in — reject without a written tooling-compatibility plan.
- **Vite 7 → 8:** `rollupOptions` → `rolldownOptions`; minify default `oxc`; CSS minify default `lightningcss`; `esbuild` minify deprecated.
- **Tailwind 3 → 4:** no `tailwind.config.js`; `@import "tailwindcss"`; `@theme`; colors `oklch`; `bg-gradient-*` → `bg-linear-*`; automatic content detection (node_modules excluded).
- **TanStack Query 4 → 5:** `cacheTime` → `gcTime` (default 5 min); `isLoading` → `isPending` (new `isLoading` = pending && fetching); `useErrorBoundary` → `throwOnError`; `keepPreviousData` → `placeholderData`; `onSuccess`/`onError`/`onSettled` removed from `useQuery`.

## Version-matched docs

For any uncertain API, fetch the official docs for the EXACT installed version, never `/latest/` and never memory:

- React: `https://react.dev/reference/react` (verify changed APIs against the react CHANGELOG)
- TypeScript: `https://www.typescriptlang.org/docs/handbook/` and the tsconfig reference
- Vite: `https://vite.dev/config/` (release notes: `https://vite.dev/blog`)
- Tailwind: `https://tailwindcss.com/docs` (v4)
- TanStack Query: `https://tanstack.com/query/` (TanStack serves the current version at `/query/latest/...` — a vendor canonical path, not a version-pinned lookup; still confirm against the installed major's migration guide)
- React Router: `https://reactrouter.com/`

## Version-pinning review rules

1. A dependency upgrade that changes a major (React 18→19, Vite 7→8, Tailwind 3→4, TanStack 4→5) is flagged for migration review, with the official migration guide cited.
2. TypeScript 7.0 "Corsa" upgrades are REJECTED without an explicit written plan covering `typescript-eslint`/`ts-jest`/tooling compatibility — it is not a drop-in.
3. New deps are checked against `package.json` `engines` and the Vite 8 Node floor.

## Detection

```
npm ls react react-dom typescript vite tailwindcss @tanstack/react-query react-router-dom zod vitest
node -p "require('./ui/node_modules/react/package.json').version"
cat ui/package.json | jq -r '.dependencies["react"], .devDependencies["vite"]'
grep -rE '"react"|"vite"|"typescript"' ui/package-lock.json | head
```

Examples: `examples/docs-protocol--version-detection-precedence.md`, `examples/docs-protocol--per-version-deltas.md` (§N = Nth rule above)
