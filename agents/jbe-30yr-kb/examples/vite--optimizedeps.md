# jbe-30yr examples — vite.md § optimizeDeps

Reference: `/Users/diogo/.claude/agents/jbe-30yr-kb/vite.md` — "## Deps optimization (optimizeDeps)" (§1–§6).
Project stack: React 19, Vite 8 (Rolldown), TypeScript, Tailwind 4 (`@tailwindcss/vite`), TanStack Query 5, zod 4, react-hook-form, i18next, Radix UI.

### §1 — Rely on automatic discovery for pre-bundling during dev (crawling .html entries, ignoring node_modules/outDir), touching optimizeDeps only when a dependency misbehaves; never hand-maintain a long include list duplicating what the scanner already detects.

**Simple — right**
```ts
// vite.config.ts
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  // No optimizeDeps block. Vite crawls index.html, auto-discovers
  // node_modules deps, and pre-bundles them for you.
});
```

**Simple — wrong** — violates: "never hand-maintain a long include list duplicating what the scanner already detects."
```ts
export default defineConfig({
  plugins: [react()],
  optimizeDeps: {
    include: [
      "react",
      "react-dom",
      "react-router-dom",
      "@tanstack/react-query",
      "zod",
      "react-hook-form",
      "i18next",
      "react-i18next",
    ],
  },
});
```

Why it fails: Every one of those packages lives inside `node_modules`, so the dependency scanner already crawls and pre-bundles them. The hand-rolled `include` is pure duplication: it adds a maintenance burden (every future dependency must be remembered here), and it can actively desync — if you later drop a dependency from `package.json` but forget to remove it from `include`, Vite keeps pre-bundling a package that no source imports. There is no ESM-not-in-node_modules or deep CJS case here to justify touching `optimizeDeps` at all.

**Complex — right**
```ts
// ui/vite.config.ts — Quotery UI. The real config ships no optimizeDeps
// and relies on automatic discovery (see ui/vite.config.ts:6-12 for the
// plugin list; nothing there needs pre-bundle help).
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  define: {
    // react-grid-layout@^2.2.3 reads process.env.NODE_ENV; Vite won't
    // auto-polyfill Node globals. A config-time define, not optimizeDeps.
    "process.env.NODE_ENV": JSON.stringify(process.env.NODE_ENV ?? "development"),
  },
  build: {
    rolldownOptions: { output: { codeSplitting: { groups: [] } } },
  },
});
```

**Complex — wrong**
```ts
// ui/vite.config.ts — imagined
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  optimizeDeps: {
    include: [
      "react",
      "react-dom",
      "react-router",
      "react-router-dom",
      "scheduler",
      "@tanstack/react-query",
      "zod",
      "react-hook-form",
      "@hookform/resolvers",
      "i18next",
      "react-i18next",
      "@radix-ui/react-dialog",
      "lucide-react",
      // ... every node_modules package the app imports
    ],
  },
});
```

Why it fails: The ui package already lists dozens of `node_modules` dependencies (`@tanstack/*`, `react-hook-form`, `zod`, `i18next`, Radix UI, lucide-react — exactly the stack Vite 8 would discover on its own). Re-encoding them all in `optimizeDeps.include` duplicates the scanner and becomes a second, easily-stale source of truth: §1's rule says touch `optimizeDeps` only when a dependency actually misbehaves (e.g. nested-CJS or an unlinked ESM package), which is not the case for plain npm-managed deps.

### §2 — Add ESM deps not linked inside node_modules (or deep-import CJS) to optimizeDeps.include so they pre-bundle too, using `include: ['esm-dep > cjs-dep']` for nested CJS; never exclude a CJS dependency from optimization.

**Simple — right**
```ts
import { defineConfig } from "vite";

export default defineConfig({
  optimizeDeps: {
    include: ["@vendor/esm-only-pkg", "cjs-outer > cjs-inner"],
  },
});
```

**Simple — wrong** — violates: "never exclude a CJS dependency from optimization."
```ts
import { defineConfig } from "vite";

export default defineConfig({
  optimizeDeps: {
    exclude: ["cjs-outer"], // ← the deep-import CJS dep is excluded, not included
  },
});
```

Why it fails: An ESM package that only ships in linked form, or a CJS package reached only through a deep import, is not pre-bundled automatically. `exclude` actively suppresses optimization, so the browser receives the raw, unoptimized (and possibly CJS-interop-broken) module in dev. The rule's remedy is to push it into `include: ['esm-dep > cjs-dep']` so the nested CJS pre-bundles correctly — the exact opposite of `exclude`.

**Complex — right**
```ts
// ui/vite.config.ts — Quotery UI (imagined fix for an interop case)
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  optimizeDeps: {
    // Some local build tool emits `local-pkgs > esbuild-bundle` as nested
    // CJS; listing the arrow keeps it pre-bundled together so the CJS half
    // doesn't hit the scanner empty-handed.
    include: ["local-pkgs > esbuild-bundle"],
  },
});
```

**Complex — wrong**
```ts
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  optimizeDeps: {
    // The deep-imported CJS utility is excluded "to be safe", so Vite
    // serves it unoptimized.
    exclude: ["local-pkgs"],
  },
});
```

Why it fails: `local-pkgs` is a deep-imported CJS dependency that needs pre-bundling. Excluding it defeats the whole purpose of §2: the nested CJS never gets the `outer > inner` treatment, leaving an interop hazard and stray CJS in the dev graph. The correct shape is `include: ['local-pkgs > esbuild-bundle']`, not an `exclude` entry.

### §3 — Add linked/monorepo packages to optimizeDeps.include when they live outside node_modules, since they are NOT pre-bundled by default; never expect a workspace-symlinked package to pre-bundle automatically.

**Simple — right**
```ts
import { defineConfig } from "vite";

export default defineConfig({
  optimizeDeps: {
    // Symlinked workspace package outside node_modules — must be listed.
    include: ["@acme/ui-kit"],
  },
});
```

**Simple — wrong** — violates: "never expect a workspace-symlinked package to pre-bundle automatically."
```ts
import { defineConfig } from "vite";

export default defineConfig({});
// <workspace>/packages/ui-kit is symlinked as "@acme/ui-kit" but absent
// from optimizeDeps.include — the scanner skips it because it is not a
// real node_modules entry.
```

Why it fails: `optimizeDeps`' scanner keys off real `node_modules` directories. A monorepo/workspace package linked via `file:`/symlink lives outside `node_modules`, so it is never pre-bundled by default — leaving it unoptimized and subject to per-module transforms on every dev request. The rule says list it in `optimizeDeps.include` explicitly; assuming the symlink "just works" is exactly the false expectation §3 forbids.

**Complex — right**
```ts
// ui/vite.config.ts — Quotery UI (imagined monorepo case)
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  optimizeDeps: {
    // A local shared-package dependency linked from a monorepo, living
    // outside node_modules, so it must be listed to pre-bundle.
    include: ["@quotery/shared-i18n"],
  },
});
```

**Complex — wrong**
```ts
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  // "@quotery/shared-i18n" is a file:-linked workspace package, but the
  // config never lists it — silently trusting the scanner to pick it up.
});
```

Why it fails: `@quotery/shared-i18n` is a workspace-symlinked (non-`node_modules`) package. Because it is not physically inside `node_modules`, Vite's dependency scanner does not pre-bundle it; §3 explicitly forbids expecting a symlinked package to pre-bundle automatically. The dev server will re-transform `@quotery/shared-i18n`'s source on demand instead of serving the single optimized instance — the exact failure `include: ['@quotery/shared-i18n']` would prevent.

### §4 — Force a clean re-optimization with `optimizeDeps.force: true` instead of deleting caches when you change dep versions or optimization config; never trust a stale pre-bundled dep cache after a version change.

**Simple — right**
```ts
// vite.config.ts
export default defineConfig({
  optimizeDeps: {
    force: true, // re-run pre-bundling this dev session
  },
});
```

**Simple — wrong** — violates: "never trust a stale pre-bundled dep cache after a version change."
```ts
// Bumped @tanstack/react-query from 5.0.0 to 5.40.0 in package.json.
// No optimizeDeps.force, no cache clear — the old pre-bundled artifact
// stays and the dev server keeps serving the stale version.
```

Why it fails: After a dependency version bump, Vite's cached pre-bundle (backed by the dep metadata hash) can serve the previous build. §4's remedy — `optimizeDeps.force: true` (or the `--force` dev flag) — is the sanctioned way to force a clean re-optimization without manually hunting and deleting caches; relying on a stale optimized-dep cache after bumping a version is precisely what the rule forbids.

**Complex — right**
```ts
// ui/vite.config.ts — Quotery UI (imagined bump workflow)
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  // After upgrading @tanstack/react-query, force a clean pre-bundle so
  // dev doesn't serve the previously-optimized build.
  optimizeDeps: { force: true },
  build: {
    rolldownOptions: { output: { codeSplitting: { groups: [] } } },
  },
});
```

**Complex — wrong**
```ts
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  // @tanstack/react-query bumped from 5.x to the new major, but nothing
  // here signals a re-optimization — the stale pre-bundled cache wins.
});
```

Why it fails: The config carries no `optimizeDeps.force` signal after the `@tanstack/react-query` version change, so dev keeps serving the previous pre-bundled artifact. §4 states the correct move is `force: true` to trigger a clean re-optimization rather than trusting a now-stale cache — leaving the config unchanged is exactly "trusting a stale pre-bundled dep cache after a version change."

### §5 — Set `optimizeDeps.noDiscovery: true` with a fully specified include when you want ONLY the listed deps optimized; never combine noDiscovery: true with an empty include.

**Simple — right**
```ts
export default defineConfig({
  optimizeDeps: {
    noDiscovery: true,
    include: ["react", "react-dom", "zod"], // fully specified — only these are optimized
  },
});
```

**Simple — wrong** — violates: "never combine noDiscovery: true with an empty include."
```ts
export default defineConfig({
  optimizeDeps: {
    noDiscovery: true, // ← with no include (or include: [])
  },
});
```

Why it fails: `noDiscovery: true` turns off the scanner entirely, so the only deps that get optimized are the ones you list in `include`. With `include` empty, Vite pre-bundles nothing — every imported dependency is left for transform-time handling, running the optimizer idle and dropping the pre-bundling benefit for the whole graph. The rule requires pairing `noDiscovery` with a fully-specified `include`, never an empty one.

**Complex — right**
```ts
// ui/vite.config.ts — Quotery UI (imagined strict-optimization case)
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  optimizeDeps: {
    noDiscovery: true,
    // Explicit whitelist: these four are the ONLY pre-bundled deps.
    include: ["react", "react-dom", "zod", "@tanstack/react-query"],
  },
});
```

**Complex — wrong**
```ts
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  optimizeDeps: {
    noDiscovery: true,
    // include missing/empty — scanner is off and there's nothing whitelisted.
  },
});
```

Why it fails: `noDiscovery: true` disables the scanner, and with no `include` there is nothing for the optimizer to pre-bundle — none of `react`, `react-dom`, `zod`, or `@tanstack/react-query` is optimized. §5's rule is explicit: `noDiscovery: true` is only valid paired with a fully-specified `include`; the empty/included-only-nothing variant is the forbidden combination.

### §6 — Remember dep pre-bundling during BUILD was removed in Vite 5.1+ — optimizeDeps config now affects the dev server only; never tune it expecting a change to the production bundle.

**Simple — right**
```ts
export default defineConfig({
  optimizeDeps: { force: true }, // dev-server only — fine for a dev workflow
});
```

**Simple — wrong** — violates: "never tune it expecting a change to the production bundle."
```ts
// Falsely "fixes" a huge production entry by pre-bundling in config —
// build ignores optimizeDeps entirely.
export default defineConfig({
  optimizeDeps: { include: ["react", "react-dom", "@tanstack/react-query"] },
  // and expecting vite build to split/optimize ... /
});
```

Why it fails: Since Vite 5.1+ dep pre-bundling does not run during `vite build` — `optimizeDeps` is a dev-server concern. A production bundling or chunking problem cannot be solved by tuning `optimizeDeps.include`/`force`; those options are simply ignored by the build, so any effort put there has zero effect on the shipped output. Production chunking must go through `build.rolldownOptions` (e.g. `codeSplitting` groups), not `optimizeDeps`.

**Complex — right**
```ts
// ui/vite.config.ts — Quotery UI (imagined: correct production split)
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  // Dev pre-bundling belongs here but does NOT shape the build:
  optimizeDeps: { force: true },
  // Production chunking goes through Rolldown output options:
  build: {
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [{ name: "vendor-react", test: /node_modules[\\/](react|react-dom)/, priority: 50 }],
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  // Trying to shrink the production bundle via pre-bundling config.
  optimizeDeps: { include: ["react", "react-dom", "zod", "@tanstack/react-query"] },
  // ...no rolldownOptions at all.
});
```

Why it fails: This config attempts to influence the production bundle through `optimizeDeps`, which Vite 5.1+ ignores during build — the `include` list has no effect on the shipped output, so the oversized production chunks remain. §6 is explicit that `optimizeDeps` affects the dev server only; any real production chunking must be expressed through `build.rolldownOptions` (the way the real Quotery ui config already does with `codeSplitting.groups` at ui/vite.config.ts:16-85).
