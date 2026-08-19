# jbe-30yr examples — vite.md § build-rolldown

### §1 — Set raw Rolldown bundle options under `build.rolldownOptions` (merged with Vite's internal Rolldown options), e.g. `build.rolldownOptions.output.postBanner`; never pass Rolldown-only output options at the top level of `build`, which Vite ignores.

**Simple — right**
```ts
// vite.config.ts
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  build: {
    rolldownOptions: {
      output: {
        // Rolldown-only: injected at the end of every emitted chunk file.
        postBanner: "/* © 2026 Quotery.io — do not ship minified maps */",
      },
    },
  },
});
```

**Simple — wrong** — violates: "never pass Rolldown-only output options at the top level of `build`"
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    // Rolldown-only option is NOT valid on the `build` object.
    postBanner: "/* banner that should land in every chunk */",
  },
});
```
Why it fails: `postBanner` (and everything else from `rolldownOptions.output`) is a Rolldown-internal output option. Vite's public `build` schema has no `postBanner` key, so the option is silently dropped on type-check and at runtime — the banner never reaches any chunk and you get no error to tell you why.

**Complex — right**
```ts
// ui/vite.config.ts (real project) — rolldownOptions.output.codeSplitting ships
// inside build.rolldownOptions, exactly where Rolldown reads it.
import path from "node:path";
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  define: { "process.env.NODE_ENV": JSON.stringify(process.env.NODE_ENV ?? "development") },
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
          ],
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
// Trying to pass the same Rolldown group config one level too high.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    codeSplitting: {
      groups: [
        { name: "vendor-react", test: /node_modules[\\/]react[\\/]/, priority: 50 },
      ],
    },
  },
});
```
Why it fails: `codeSplitting` on `build` is not a Vite option. Rolldown's group-splitting must live under `build.rolldownOptions.output.codeSplitting` (ui/vite.config.ts:17-22). Hoisted to `build`, Vite ignores it silently — no vendor groups are emitted, and the "vendor-react" chunk never appears while you debug a growing entry bundle.

### §2 — For manual chunking in Vite 8 use the FUNCTION form of `build.rolldownOptions.output.manualChunks` — `(moduleId, meta) => 'chunk-name'` — because the Rollup object form is unsupported in Rolldown; never write `{ vendor: ['react', 'react-dom'] }` to it.

**Simple — right**
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    rolldownOptions: {
      output: {
        manualChunks: (moduleId) => {
          if (moduleId.includes("node_modules")) return "vendor";
        },
      },
    },
  },
});
```

**Simple — wrong** — violates: "never write `{ vendor: ['react', 'react-dom'] }` to it"
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    rolldownOptions: {
      output: {
        // Rollup object form — unsupported in Rolldown.
        manualChunks: { vendor: ["react", "react-dom"] },
      },
    },
  },
});
```
Why it fails: Rolldown dropped the Rollup object-form `manualChunks` (a map of chunk name → entry-point/import _ids_). Passing an object makes Rolldown resolve `"react"` / `"react-dom"` as ids to group, not as module filters; the resulting behavior is undefined/unsupported in Vite 8 and the vendor group does not form as intended.

**Complex — right**
```ts
// landing_page/vite.config.ts (real project) — FUNCTION-form manualChunks:
// id ∈ node_modules is mapped to a named vendor chunk.
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

const matchAny = (id: string, needles: string[]) => needles.some((n) => id.includes(n));

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  appType: "spa",
  build: {
    rolldownOptions: {
      output: {
        manualChunks(id) {
          if (!id.includes("node_modules")) return;
          if (matchAny(id, ["/react/", "/react-dom/", "/react-router/"])) return "vendor-react";
          if (matchAny(id, ["/clsx/", "/tailwind-merge/"])) return "vendor-utils";
          if (matchAny(id, ["/three/", "/@react-three/fiber/", "/@react-three/drei/"])) {
            return "vendor-three";
          }
          return "vendor-misc";
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
// Replacing the working function form with the Rollup object form.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  appType: "spa",
  build: {
    rolldownOptions: {
      output: {
        manualChunks: {
          vendor: ["react", "react-dom"],
        },
      },
    },
  },
});
```
Why it fails: The real landing_page build keys its split on a `(id) => ...` function over the resolved module path (landing_page/vite.config.ts manualChunks). Porting that to the object form breaks under Rolldown: the object form is unsupported, so the three vendor chunk names (`vendor-react`, `vendor-utils`, `vendor-three`) vanish and everything collapses into the entry chunk, inflating the initial SEO payload.

### §3 — Prefer `build.rolldownOptions.output.codeSplitting` groups over manualChunks going forward, since Rolldown marks manualChunks for migration-era use and ignores it whenever codeSplitting is also present; never specify both.

**Simple — right**
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [
            { name: "vendor-react", test: /node_modules[\\/](react|react-dom)[\\/]/, priority: 50 },
          ],
        },
      },
    },
  },
});
```

**Simple — wrong** — violates: "ignores [manualChunks] whenever codeSplitting is also present; never specify both"
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    rolldownOptions: {
      output: {
        manualChunks: (id) => (id.includes("react") ? "vendor-react" : undefined),
        codeSplitting: {
          groups: [{ name: "vendor-query", test: /node_modules[\\/]@tanstack[\\/]/, priority: 45 }],
        },
      },
    },
  },
});
```
Why it fails: When `codeSplitting` is present, Rolldown **ignores `manualChunks` entirely** — it is flagged for migration-era use only. Declaring both is not additive: your carefully-tuned `manualChunks` vendor-react split silently disappears and only the codeSplitting groups take effect, so chunks you expect to coexist never show up.

**Complex — right**
```ts
// ui/vite.config.ts (real project) — adopted codeSplitting groups: this is the
// Vite 8 forward-leaning form; no manualChunks in the same output block.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [
            { name: "vendor-react", test: /node_modules[\\/](react|react-dom|react-router|scheduler)[\\/]/, priority: 50 },
            { name: "vendor-query", test: /node_modules[\\/]@tanstack[\\/]/, priority: 45 },
            { name: "vendor-charts", test: /node_modules[\\/](recharts|d3-|victory|@visx)[\\/]/, priority: 40 },
            { name: "vendor-ui", test: /node_modules[\\/](@radix-ui|lucide-react|framer-motion|cmdk|sonner)[\\/]/, priority: 35 },
            { name: "app-quotes", test: /src[\\/]features[\\/]quotes[\\/]/, priority: 20 },
          ],
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
// Landing page keeps manualChunks (function form) and someone "helps" by adding
// a codeSplitting group for the same react packages.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  appType: "spa",
  build: {
    rolldownOptions: {
      output: {
        manualChunks(id) {
          if (!id.includes("node_modules")) return;
          if (id.includes("/react/")) return "vendor-react";
          return "vendor-misc";
        },
        codeSplitting: {
          groups: [{ name: "vendor-react", test: /node_modules[\\/]react[\\/]/, priority: 50 }],
        },
      },
    },
  },
});
```
Why it fails: The ui config (ui/vite.config.ts:17-84) is the reference for the codeSplitting form and it contains **no** manualChunks — the section rule forbids mixing. In this wrong snippet the presence of codeSplitting makes Rolldown drop the manualChunks pass, so the hand-listed `vendor-misc` fallback never runs; only the react group materializes, and the `three`/`utils` vendors from the original landing config are silently lost from the bundle plan.

### §4 — Leave `build.minify` at its default 'oxc' for speedy client builds; never select the deprecated 'esbuild' minifier and lose the ~30-90x faster Oxc minification.

**Simple — right**
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    // minify left at default 'oxc' — fastest client builds.
  },
});
```

**Simple — wrong** — violates: "never select the deprecated 'esbuild' minifier"
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    minify: "esbuild", // deprecated slow path
  },
});
```
Why it fails: Vite 8 ships Oxc as the default minifier, which is roughly 30-90x faster than esbuild for the same output. Explicitly setting `minify: "esbuild"` opts out of that speed for no output gain, lengthening every CI build for nothing.

**Complex — right**
```ts
// ui/vite.config.ts (real project) — build block with NO minify override: the
// default 'oxc' is used, and codeSplitting does the perf work instead.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [
            { name: "vendor-react", test: /node_modules[\\/](react|react-dom|react-router|scheduler)[\\/]/, priority: 50 },
            { name: "vendor-forms", test: /node_modules[\\/](react-hook-form|@hookform|zod)[\\/]/, priority: 30 },
          ],
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
// A "performance tuning" pass that pins the minifier to esbuild while also
// splitting vendors — self-defeating, since minification dominates build time.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    minify: "esbuild",
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [{ name: "vendor-ui", test: /node_modules[\\/](@radix-ui|lucide-react)[\\/]/, priority: 35 }],
        },
      },
    },
  },
});
```
Why it fails: The real ui build spells no `minify` (ui/vite.config.ts:16-84) and lets Oxc minify the split chunks at default speed. Adding `minify: "esbuild"` regresses every one of those vendor chunks to the deprecated ~30-90x-slower minifier — the codeSplitting still works, but the build time benefit that motivated leaving the default is thrown away.

### §5 — Enable `build.sourcemap` only as needed — `true` for separate .map files, `'inline'` for data-URI maps, `'hidden'` for maps that suppress source-map comments; never ship source maps to production by default and expose original source.

**Simple — right**
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    // Dev/prod debugging only; separate .map files next to the bundle.
    sourcemap: true,
  },
});
```

**Simple — wrong** — violates: "never ship source maps to production by default"
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    // Fine for prod debugging, but the comment leaves source-map comments on,
    // exposing original source filenames/contents to anyone who reads them.
    sourcemap: "hidden",
    ...
  },
});
```
Why it fails: `sourcemap: true` in a production config emits `.map` files and, unless served gated, exposes original TSX source at guessing distance. The rule says enable only as needed and pick the narrowest form: `'hidden'` keeps the map (for tools that know the filename) while suppressing the `//# sourceMappingURL` comment so casual browsers do not auto-follow it; shipping any map type on default prod builds leaks original source.

**Complex — right**
```ts
// ui/vite.config.ts (real project equivalent) — prod build omits sourcemap
// (server root has no .map gating), relying on mapped dev debugging only.
export default defineConfig({
  define: { "process.env.NODE_ENV": JSON.stringify(process.env.NODE_ENV ?? "development") },
  plugins: [react(), tailwindcss()],
  build: {
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [{ name: "vendor-react", test: /node_modules[\\/](react|react-dom|react-router|scheduler)[\\/]/, priority: 50 }],
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
// Omitting minify but shipping sourcemaps unconditionally into the prod bundle.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    sourcemap: true, // prod build will emit .map next to dist/assets/*
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [{ name: "vendor-query", test: /node_modules[\\/]@tanstack[\\/]/, priority: 45 }],
        },
      },
    },
  },
});
```
Why it fails: The reference ui build ships **no** sourcemap (ui/vite.config.ts:16-84) so original src/ is never exposed in production. `sourcemap: true` here emits a `.map` per split chunk; once the CDN serves those `.map` files, the full original React + feature TSX source is reconstructible from the public bundle — the exact leak §5 forbids.

### §6 — Raise `build.chunkSizeWarningLimit` (default 500 kB) only to silence legitimate large vendors you intentionally split, never to hide an accidental megabyte import; never bump it past default to mask an oversized chunk instead of code-splitting.

**Simple — right**
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    // Intentional: you split a known-heavy vendor and want it out of the 500 kB whine.
    chunkSizeWarningLimit: 800,
  },
});
```

**Simple — wrong** — violates: "never bump it past default to mask an oversized chunk instead of code-splitting"
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    // Raises the bar so a single accidental 2 MB import stops warning.
    chunkSizeWarningLimit: 4000,
  },
});
```
Why it fails: Raising the limit silences the warning globally. A 4 MB threshold is not solving "my vendor is legitimately big", it is hiding that a single import (say an un-split feature module pulling in a full chart lib) is balloning one chunk — the fix §6 wants is code-splitting, not a louder bar.

**Complex — right**
```ts
// landing_page/vite.config.ts (real project) — limit lowered to 400 kB to make
// bundle creep *Louder* (inverse of the anti-pattern): a tighter budget, not a
// raised one.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  appType: "spa",
  build: {
    chunkSizeWarningLimit: 400, // surfaces creep EARLIER than the 500 kB default
    rolldownOptions: {
      output: {
        manualChunks(id) {
          if (!id.includes("node_modules")) return;
          if (id.includes("/three/")) return "vendor-three";
          return "vendor-misc";
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
// A feature PR hides a huge react-markdown pull by raising the limit to 2 MB.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  appType: "spa",
  build: {
    chunkSizeWarningLimit: 2000, // masks the oversized entry instead of splitting it
    rolldownOptions: {
      output: {
        manualChunks(id) {
          if (!id.includes("node_modules")) return;
          return "vendor-misc"; // one giant vendor-misc for everything
        },
      },
    },
  },
});
```
Why it fails: The landing config's intent is a **tighter** 400 kB threshold (landing_page/vite.config.ts:36), so creep warns earlier. The wrong snippet raises it to 2000 kB while funneling every node_module into a single `vendor-misc` chunk — the entry stays multi-MB, no warning fires, and the oversized chunk is masked rather than split, exactly what §6 says never to do.

### §7 — Keep `build.assetsInlineLimit` at its 4096-byte default (0 disables inlining) so small assets inline as base64 and larger ones stay as files, using the callback to force specific assets in or out; never set a huge limit that embeds every logo/image base64 into JS.

**Simple — right**
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    // Default 4096: <4 kB assets inline as base64, larger ones emitted as files.
    assetsInlineLimit: 4096,
  },
});
```

**Simple — wrong** — violates: "never set a huge limit that embeds every logo/image base64 into JS"
```ts
export default defineConfig({
  plugins: [react()],
  build: {
    // 4 MB — every logo/image under 4 MB becomes base64 inside the bundle.
    assetsInlineLimit: 4194304,
  },
});
```
Why it fails: A multi-MB inline limit base64-encodes ~all assets (4 MB ≈ everything short of hero photos). Those images then live inside JS chunks instead of cacheable files — bloating bundle bytes by ~33% base64 overhead and destroying asset caching. §7 wants the 4096 default with a targeted callback, not a blanket huge threshold.

**Complex — right**
```ts
// ui/vite.config.ts (real project equivalent) — default 4096 keeps small SVGs
// inlined while heavy feature assets stay external; the build block focuses on
// codeSplitting, never on a raised inline limit.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [
            { name: "vendor-maps-scanner", test: /node_modules[\\/](leaflet|react-leaflet|leaflet\.markercluster|html5-qrcode)[\\/]/, priority: 30 },
            { name: "app-warehouse", test: /src[\\/]features[\\/]warehouse[\\/]/, priority: 20 },
          ],
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
// Raising the limit to 1 MB so every @radix-ui icon + brand PNG inlines base64.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  build: {
    assetsInlineLimit: 1048576, // 1 MB — embeds most icons/logos as base64 in JS
    rolldownOptions: {
      output: {
        codeSplitting: {
          groups: [{ name: "vendor-ui", test: /node_modules[\\/](@radix-ui|lucide-react)[\\/]/, priority: 35 }],
        },
      },
    },
  },
});
```
Why it fails: Even clean codeSplitting groups the vendor JS fine, but a 1 MB inline limit turns every SVG icon and <1 MB brand PNG in those UI chunks into inline base64 — inflating the already-split chunks and hurting cache (each rebuild re-ships the same icons inside JS). §7's fix is to leave the default and use the callback to force only the handful of truly-critical small assets inline.
