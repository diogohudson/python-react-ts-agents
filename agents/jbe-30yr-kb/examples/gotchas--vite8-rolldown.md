# jbe-30yr examples — gotchas.md § vite8-rolldown

### §1 — Rename build.rollupOptions to build.rolldownOptions and worker.rollupOptions to worker.rolldownOptions when migrating to Vite 8.
**Simple — right**
```ts
// vite.config.ts
export default defineConfig({
  build: {
    rolldownOptions: {
      output: { entryFileNames: "assets/[name].[hash].js" },
    },
  },
});
```
**Simple — wrong** — violates: "Rename build.rollupOptions to build.rolldownOptions"
```ts
export default defineConfig({
  build: {
    rollupOptions: {
      output: { entryFileNames: "assets/[name].[hash].js" },
    },
  },
});
```
Why it fails: Vite 8 ships Rolldown (not Rollup + esbuild) as the bundler. `build.rollupOptions` is no longer the key Rolldown reads, so your output options are silently ignored or rejected; the build falls back to defaults and the chunking/entry naming you configured never applies. The real Quotery `ui/vite.config.ts` uses `build.rolldownOptions` (`/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/vite.config.ts:17`), while `landing_page/vite.config.ts` still sits on the legacy `build.rollupOptions` at `:37` — the exact rename this rule demands.

**Complex — right**
```ts
// ui is on Vite 8 with Rolldown — build.rolldownOptions + rolldown codeSplitting groups
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/vite.config.ts:17-76
import path from "node:path";
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  build: {
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [
            {
              name: "vendor-react",
              test: /node_modules[\\/](react|react-dom|react-router|scheduler)[\\/]/,
              priority: 50,
            },
            {
              name: "vendor-query",
              test: /node_modules[\\/]@tanstack[\\/]/,
              priority: 45,
            },
            {
              name: "vendor-forms",
              test: /node_modules[\\/](react-hook-form|@hookform|zod)[\\/]/,
              priority: 30,
            },
          ],
        },
      },
    },
  },
});
```
**Complex — wrong**
```ts
// stale Rollup-form config on Vite 8 — silently no-ops chunking
export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  build: {
    rollupOptions: {
      output: {
        manualChunks: {
          "vendor-react": ["react", "react-dom"],
          "vendor-query": ["@tanstack/react-query"],
        },
      },
    },
  },
});
```
Why it fails: `build.rollupOptions` is dead weight on Vite 8. Rolldown reads `build.rolldownOptions`, not `rollupOptions`, so the manual vendor chunk graph here is never produced — the output.manualChunks object form over `build.rollupOptions` (already-removed in Rolldown) is doubly wrong. Swap the key to `rolldownOptions` and replace object `manualChunks` with Rolldown's `codeSplitting.groups` (see §3).

### §2 — Map optimizeDeps.esbuildOptions to optimizeDeps.rolldownOptions and the esbuild transform option to oxc; esbuild keys are only auto-converted and deprecated.
**Simple — right**
```ts
// vite.config.ts
export default defineConfig({
  optimizeDeps: {
    rolldownOptions: {
      jsx: "automatic",
    },
  },
});
```
**Simple — wrong** — violates: "Map optimizeDeps.esbuildOptions to optimizeDeps.rolldownOptions"
```ts
export default defineConfig({
  optimizeDeps: {
    esbuildOptions: {
      target: "es2020",
      jsxInject: `import React from 'react'`,
    },
  },
});
```
Why it fails: on Vite 8 `optimizeDeps.esbuildOptions` (and the `esbuild` transform key) are auto-converted to Rolldown/Oxc equivalents but deprecated — they keep working through a compat shim, so you get neither an error nor the behavior you asked for. `jsxInject` is an esbuild convention that doesn't carry over to Rolldown's dep pre-bundling; the config appears to work until an edge case breaks and you find your "real" options were never parsed. Use `optimizeDeps.rolldownOptions` and the `oxc` transform option instead.

**Complex — right**
```ts
// Dep pre-bundling via Rolldown options, transform minify handed to oxc
export default defineConfig({
  plugins: [react(), tailwindcss()],
  optimizeDeps: {
    rolldownOptions: {
      target: "es2020",
      jsx: { runtime: "automatic" },
    },
  },
  esbuild: false, // Vite 8 transform is oxc; do not configure esbuild directly
});
```
**Complex — wrong**
```ts
export default defineConfig({
  plugins: [react(), tailwindcss()],
  optimizeDeps: {
    // legacy esbuild keys — auto-converted/deprecated on Vite 8
    esbuildOptions: {
      target: "es2020",
      jsxRuntime: "automatic",
      external: ["react", "react-dom"],
    },
  },
});
```
Why it fails: `esbuildOptions` is the deprecated alias; Vite 8 auto-converts it but keeps it soft-deprecated, so `external` and `jsxRuntime` fight your real deps behavior through a compat shim instead of Rolldown's native `rolldownOptions`. Since Vite 8 converts the `esbuild` transform option to oxc, setting `esbuild:false` (right) or leaving esbuild config in place (wrong) changes whether dep pre-bundling honors the JIT transform. Migrate the keys, don't rely on the auto-conversion — the compat path is not guaranteed across Vite 8 minors.

### §3 — Use function-not-object manualChunks; the object form of build.rolldownOptions output.manualChunks is removed in favor of Rolldown codeSplitting.
**Simple — right**
```ts
// vite.config.ts
export default defineConfig({
  build: {
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [{ name: "vendor-react", test: /react[\\/]/, priority: 50 }],
        },
      },
    },
  },
});
```
**Simple — wrong** — violates: "the object form ... manualChunks is removed in favor of Rolldown codeSplitting"
```ts
export default defineConfig({
  build: {
    rolldownOptions: {
      output: {
        manualChunks: {
          "vendor-react": ["react", "react-dom"],
        },
      },
    },
  },
});
```
Why it fails: Rolldown removed the object form of `output.manualChunks` — a module→chunk map. It is replaced by `codeSplitting.groups` (each group a `{ name, test, priority }` rule). Supplying the object form yields nothing (harmless-looking but your manual chunking is dropped) or a config error depending on Vite 8's strictness. The real Quotery `ui/vite.config.ts:19-73` uses exactly the `codeSplitting.groups` shape with per-vendor-group `test` regexes and `priority` ordering.

**Complex — right**
```ts
// Rolldown codeSplitting groups — split heavyweight vendors by real dep
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/vite.config.ts:19-73
export default defineConfig({
  build: {
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [
            { name: "vendor-react", test: /node_modules[\\/]react[\\/]/, priority: 50 },
            { name: "vendor-query", test: /node_modules[\\/]@tanstack[\\/]/, priority: 45 },
            { name: "vendor-charts", test: /node_modules[\\/](recharts|d3-|victory)[\\/]/, priority: 40 },
            { name: "vendor-ui", test: /node_modules[\\/](@radix-ui|lucide-react|framer-motion|sonner)[\\/]/, priority: 35 },
            { name: "vendor-i18n", test: /node_modules[\\/](i18next|react-i18next)[\\/]/, priority: 30 },
            { name: "vendor-forms", test: /node_modules[\\/](react-hook-form|@hookform|zod)[\\/]/, priority: 30 },
            { name: "app-wall", test: /src[\\/]features[\\/](quotes|warehouse|admin)[\\/]/, priority: 20 },
          ],
        },
      },
    },
  },
});
```
**Complex — wrong**
```ts
// Landing page's legacy function manualChunks is object-free but still Rollup-keyed
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/landing_page/vite.config.ts:37-62
export default defineConfig({
  build: {
    rollupOptions: {
      output: {
        manualChunks(id) {
          if (!id.includes("node_modules")) return;
          if (id.includes("/react/")) return "vendor-react";
          if (id.includes("/framer-motion/")) return "vendor-motion";
          if (id.includes("/three/")) return "vendor-three";
          return "vendor-misc";
        },
      },
    },
  },
});
```
Why it fails: although this `manualChunks(id)` is the *function* form (which §3 allows in shape), it is still read through `build.rollupOptions` — the removed option from §1 — so on Vite 8 Rolldown never calls it. On a true Vite 8 config you must (a) move it under `build.rolldownOptions` and (b) restate it as `codeSplitting.groups` with priority-ordered `test` regexes, as the already-migrated `ui/vite.config.ts` does. Landing is at `rollupOptions`+`manualChunks` today; shipping that as-is on Vite 8 drops the manual chunk graph.

### §4 — Ensure bundled JS still matches your target when dropping esbuild: Oxc handles transforms/minification and build.minify:'esbuild' now requires esbuild as a devDependency.
**Simple — right**
```ts
// vite.config.ts
export default defineConfig({
  build: {
    target: "es2020",
    minify: "oxc", // Vite 8 default transform/minifier is oxc
  },
});
```
**Simple — wrong** — violates: "build.minify:'esbuild' now requires esbuild as a devDependency"
```ts
export default defineConfig({
  build: {
    minify: "esbuild",
  },
});
```
Why it fails: Vite 8 drops esbuild as the built-in transformer/minifier in favor of Oxc. If you still ask for `build.minify:'esbuild'`, esbuild is not bundled — Vite requires you to add it explicitly as a devDependency, otherwise the build fails with a missing-package error. And if `build.target` is left unset, you inherit Vite 8's new defaults (§5) rather than the older browser baseline your bundles were emitted for.

**Complex — right**
```ts
// Vite 8: explicit target + oxc minify; keep esbuild out of devDeps
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    target: "es2020", // deliberate: some warehouse operators on WebView lag the new defaults
    minify: "oxc",
    rolldownOptions: {
      output: { format: "esm", sourcemap: true },
    },
  },
  esbuild: false, // drop esbuild transform entirely; oxc handles it
});
```
**Complex — wrong**
```ts
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    // no target → picks up Vite 8's new Chrome/Edge 111 defaults (§5)
    minify: "esbuild", // requires esbuild as an explicit devDependency now
    rolldownOptions: {
      output: { format: "esm", sourcemap: true },
    },
  },
});
```
Why it fails: two independent failures. (1) `minify:'esbuild'` throws at build time unless `esbuild` is added to devDependencies — Vite 8 no longer ships it. (2) With `build.target` unset you silently emit for the Vite 8 default baseline (Chrome/Edge 111, Firefox 114, Safari 16.4, §5), which may contain syntax (e.g. newer ES features) that breaks on the older mobile WebViews the warehouse's field devices depend on. Pin `target` and pick `minify:'oxc'` so transforms and minification both go through the bundled oxc.

### §5 — Re-verify default browser targets after upgrade (now Chrome/Edge 111, Firefox 114, Safari 16.4) and set build.target explicitly if end users lag behind.
**Simple — right**
```ts
// vite.config.ts
export default defineConfig({
  build: {
    target: "es2020",
  },
});
```
**Simple — wrong** — violates: "set build.target explicitly if end users lag behind"
```ts
export default defineConfig({
  build: {
    // no target — relies on upgraded defaults silently
  },
});
```
Why it fails: after upgrading to Vite 8 the unset `build.target` moves to the new baseline (Chrome/Edge 111, Firefox 114, Safari 16.4). Because you never pin `target`, the minified bundle can now contain newer syntax that older end-user browsers (or embedded WebViews) can't parse — a production regression with no code change and no warning.

**Complex — right**
```ts
// Field devices/embedded WebViews — explicitly pin a conservative target
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    target: ["es2020", "chrome100", "safari16.4", "firefox110"],
    rolldownOptions: { output: { codeSplitting: { groups: [{ name: "vendor-react", test: /react[\\/]/, priority: 50 }] } } },
  },
});
```
**Complex — wrong**
```ts
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    // believed to target older browsers — but unset, so Vite 8 defaults apply
    rolldownOptions: { output: { codeSplitting: { groups: [{ name: "vendor-react", test: /react[\\/]/, priority: 50 }] } } },
  },
});
```
Why it fails: the config *looks* conservative but `target` is unset, so Rolldown emits for the upgraded Chrome/Edge 111, Firefox 114, Safari 16.4 default baseline (§5). Any modern syntax in that range lands in the shipped ESM and can SyntaxError on a lagging Safari 16.3 or an embedded WebView. The right complex config pins an explicit target list so the transform step down-levels the output; the wrong one stays silent and inherits the new defaults.

### §6 — Switch CSS minification concerns to Lightning CSS (the new default) or opt back to build.cssMinify:'esbuild' with esbuild added as a devDependency.
**Simple — right**
```ts
// vite.config.ts
export default defineConfig({
  css: {
    transformer: "lightningcss", // Vite 8 default CSS pipeline + minifier
  },
});
```
**Simple — wrong** — violates: "opt back to build.cssMinify:'esbuild' with esbuild added as a devDependency"
```ts
export default defineConfig({
  build: {
    cssMinify: "esbuild",
  },
});
```
Why it fails: Vite 8's default CSS minifier is now Lightning CSS. Choosing `build.cssMinify:'esbuild'` reverts to esbuild for the CSS step, which is no longer bundled — without `esbuild` in devDependencies the build errors, and even with it you've opted out of the Lightning CSS improvements (modern syntax, better minification) the upgrade was meant to deliver.

**Complex — right**
```ts
// Lightning CSS, Vite 8 default — no esbuild devDep needed for CSS
export default defineConfig({
  plugins: [react(), tailwindcss()],
  css: {
    transformer: "lightningcss",
    lightningcss: { targets: { safari: (16 << 16) | (4 << 8) } },
  },
});
```
**Complex — wrong**
```ts
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    cssMinify: "esbuild",
    cssCodeSplit: true,
  },
});
```
Why it fails: `cssMinify:'esbuild'` on Vite 8 requires esbuild as an explicit devDependency (Vite 8 no longer bundles it) and discards the default Lightning CSS pipeline. Meanwhile the Tailwind 4 stylesheet processed by `@tailwindcss/vite` gains little from esbuild minification and, combined with oxc-only JS, you now hold three separate transform/minify backends (oxc for JS, esbuild for CSS, esbuild for minify) just to recreate what Lightning CSS does by default. Prefer Lightning CSS; reserve `cssMinify:'esbuild'` only when a specific CSS feature forces it, and add esbuild to devDependencies.

### §7 — Retain explicit moduleType:'js' in plugin load/transform hooks that return JavaScript, since Vite 8 no longer guesses the module format the same way.
**Simple — right**
```ts
// vite/plugin-rewrite-module.js
export function quPlugin() {
  return {
    name: "qu-rewrite",
    transform(_code, _id) {
      return { code: `export const rewritten = true;`, moduleType: "js" };
    },
  };
}
```
**Simple — wrong** — violates: "Retain explicit moduleType:'js' in plugin load/transform hooks that return JavaScript"
```ts
export function quPlugin() {
  return {
    name: "qu-rewrite",
    transform(_code, _id) {
      return `export const rewritten = true;`; // no moduleType
    },
  };
}
```
Why it fails: Vite 8 (Rolldown) no longer sniffs/handles the module format the same way it did in the Rollup/esbuild era. When a load/transform hook returns JavaScript without an explicit `moduleType`, the result may be mis-classified (treated as a non-JS module or as ESM when CJS was intended), producing wrong build output or a rollup warning. Naming `moduleType:'js'` pins the format so Rolldown parses it as JavaScript regardless of the heuristic.

**Complex — right**
```ts
// Inline SVG → JS module import for a UI landmark (moduleType explicit)
import type { Plugin } from "vite";

export function svgSprite(): Plugin {
  return {
    name: "qu-svg-sprite",
    transform(code, id) {
      if (!/\.landmark\.svg$/.test(id)) return;
      const viewBox = (code.match(/viewBox="([^"]+)"/) ?? [])[1] ?? "0 0 24 24";
      return {
        code: `export default ${JSON.stringify({ viewBox })};`,
        moduleType: "js", // Vite 8 — no format guessing
      };
    },
  };
}
```
**Complex — wrong**
```ts
import type { Plugin } from "vite";

export function svgSprite(): Plugin {
  return {
    name: "qu-svg-sprite",
    transform(code, id) {
      if (!/\.landmark\.svg$/.test(id)) return;
      const viewBox = (code.match(/viewBox="([^"]+)"/) ?? [])[1] ?? "0 0 24 24";
      return `export default ${JSON.stringify({ viewBox })};`; // no moduleType
    },
  };
}
```
Why it fails: the hook rewrites an SVG asset into a JS module but returns a bare string, so Vite 8 guesses the module type instead of being told it is JS. The `JSON.stringify(code)` return is ambiguous — Rolldown may treat it as plain text or try the format-sniffing heuristic (see §8) and pick the wrong module wrapper. The explicit `moduleType:'js'` both disambiguates the format and keeps the plugin contract stable across Vite 8 minors, where the guessing behavior has been known to shift.

### §8 — Do not rely on the old CJS default-import interop or the /module/id format-sniffing heuristic; opt in via legacy.inconsistentCjsInterop and resolve.mainFields order if you need parity.
**Simple — right**
```ts
// vite.config.ts — opt in deliberately, not by accident
export default defineConfig({
  legacy: {
    inconsistentCjsInterop: true,
  },
  resolve: {
    mainFields: ["browser", "module", "jsnext:main", "jsnext"],
  },
});
```
**Simple — wrong** — violates: "Do not rely on the old CJS default-import interop or the /module/id format-sniffing heuristic"
```ts
import someCjs from "legacy-cjs-pkg";
export default someCjs; // trust the old default-import interop implicitly
```
Why it fails: Vite 8 (Rolldown) no longer applies the old CJS↔ESM default-import interop or the `/module/id`-style format sniffing automatically. The `import someCjs from 'legacy-cjs-pkg'` binding that used to work can now become `undefined` or a `.default`-less module object because the interop was never explicitly enabled.

**Complex — right**
```ts
// Opt in via legacy.inconsistentCjsInterop + mainFields for parity with rollup-era deps
export default defineConfig({
  plugins: [react(), tailwindcss()],
  legacy: {
    inconsistentCjsInterop: true, // restore default-import interop for legacy CJS deps
  },
  resolve: {
    // Vite 8 default order changed; pin an order if a pkg's entry resolution depends on it
    mainFields: ["browser", "module", "jsnext:main", "jsnext"],
  },
  optimizeDeps: {
    rolldownOptions: { target: "es2020", jsx: { runtime: "automatic" } },
  },
});
```
**Complex — wrong**
```ts
import jwt from "legacy-jwt-cjs";       // relies on old default-import interop
import legacyI18n from "legacy-i18n-esm-cjs";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": "/src" } },   // mainFields left at Vite 8 defaults
  // no legacy.inconsistentCjsInterop
  optimizeDeps: { rolldownOptions: { target: "es2020" } },
});
```
Why it fails: the wrong complex config keeps `import jwt from 'legacy-jwt-cjs'` and `import legacyI18n ...` while never enabling `legacy.inconsistentCjsInterop` and leaving `resolve.mainFields` at the changed Vite 8 default order. Rolldown therefore resolves those packages' entries differently and applies stricter CJS interop, so `jwt` may be `undefined` (or a module namespace) and `legacyI18n` may bind to the wrong entry. Parity with the old build is only guaranteed by explicitly opting in via `legacy.inconsistentCjsInterop` and by pinning the `mainFields` order — the "right" config shows exactly those two switches.
