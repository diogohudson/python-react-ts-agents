# jbe-30yr examples — vite.md § resolve-alias

### §1 — Alias to file-system paths with ABSOLUTE paths, e.g. `resolve.alias: { '@': fileURLToPath(new URL('./src', import.meta.url)) }`, since relative alias values are used verbatim and never resolved against the project root; never use a relative string like `'@': './src'`.

**Simple — right**

```ts
import { fileURLToPath, URL } from "node:url"
import { defineConfig } from "vite"

export default defineConfig({
  resolve: {
    alias: {
      // Absolute, computed per config-file — survives being run from any cwd.
      "@": fileURLToPath(new URL("./src", import.meta.url)),
    },
  },
})
```

**Simple — wrong** — violates: "never use a relative string like `'@': './src'`"

```ts
import { defineConfig } from "vite"

export default defineConfig({
  resolve: {
    alias: {
      "@": "./src", // relative string — used verbatim, not resolved against project root
    },
  },
})
```

Why it fails: `"./src"` is a relative string and Vite uses it verbatim as the replacement — it is never resolved against the project root. If the config is consumed from a different working directory, or the entry lands elsewhere, `@/components/Button` resolves against an unexpected base and the import misses. §1 requires an absolute target (`fileURLToPath(new URL('./src', import.meta.url))`) so the alias is root-anchored regardless of cwd.

**Complex — right**

```ts
// vite.config.ts (ui/) — see ui/vite.config.ts:13-15
import path from "node:path"
import { defineConfig } from "vitest/config"
import react from "@vitejs/plugin-react"
import tailwindcss from "@tailwindcss/vite"

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: {
    alias: {
      // Absolute path via path.resolve(__dirname, ...) — matches live ui/vite.config.ts:14
      "@": path.resolve(__dirname, "./src"),
    },
  },
  test: {
    exclude: ["tests/e2e/**", "tests/permissions/**", "node_modules/**"],
  },
})
```

**Complex — wrong**

```ts
// vite.config.ts (ui/) — would-be relative alias
import { defineConfig } from "vitest/config"
import react from "@vitejs/plugin-react"

export default defineConfig({
  plugins: [react()],
  resolve: {
    alias: {
      "@": "./src", // relative replacement — used verbatim, never root-anchored
    },
  },
})
```

Why it fails: dropping the `path.resolve(__dirname, "./src")` of the live `ui/vite.config.ts:14` for a bare `"./src"` makes the alias a relative string. Every `@/…` import in the React/TS app — e.g. `@/features/quotes` or `@/lib/utils` — would then resolve against Vite's current working directory instead of the project root, breaking module resolution the moment the dev server or build runs from anywhere but the exact expected cwd. The right version keeps the replacement absolute, exactly as the shipped config does.

### §2 — When both object and array alias forms could match, remember resolve.alias is first-rule-wins — order your rules so the most specific find is declared first; never let a broad alias shadow a more specific import path.

**Simple — right**

```ts
import { fileURLToPath, URL } from "node:url"
import { defineConfig } from "vite"

export default defineConfig({
  resolve: {
    alias: [
      // Most specific first — declared before the broad catch-all.
      { find: /^@\/legacy\/v1-pages/, replacement: fileURLToPath(new URL("./src/legacy", import.meta.url)) },
      { find: /^@\//, replacement: fileURLToPath(new URL("./src", import.meta.url)) },
    ],
  },
})
```

**Simple — wrong** — violates: "never let a broad alias shadow a more specific import path"

```ts
import { fileURLToPath, URL } from "node:url"
import { defineConfig } from "vite"

export default defineConfig({
  resolve: {
    alias: [
      // Broad catch-all first — it wins and swallows the specific rule.
      { find: /^@\//, replacement: fileURLToPath(new URL("./src", import.meta.url)) },
      { find: /^@\/legacy\/v1-pages/, replacement: fileURLToPath(new URL("./src/legacy", import.meta.url)) },
    ],
  },
})
```

Why it fails: resolve.alias is first-rule-wins and the broad `/^@\//` is declared first, so `@/legacy/v1-pages/…` matches before the specific `/^@\/legacy\/v1-pages/` rule is ever consulted. The intended legacy re-mapping is dead code and those imports resolve through the generic `./src` replacement, hitting the wrong files — precisely the shadowing §2 forbids. The specific find must be declared first.

**Complex — right**

```ts
// vite.config.ts (ui/) — alias rules ordered specific → broad
import path from "node:path"
import { defineConfig } from "vitest/config"
import react from "@vitejs/plugin-react"
import tailwindcss from "@tailwindcss/vite"

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: {
    alias: [
      // Feature dir aliases are more specific; declare them before the generic '@' below.
      { find: /^@\/features\/quotes/, replacement: path.resolve(__dirname, "./src/features/quotes") },
      { find: /^@\/lib/, replacement: path.resolve(__dirname, "./src/lib") },
      { find: /^@/, replacement: path.resolve(__dirname, "./src") },
    ],
  },
})
```

**Complex — wrong**

```ts
// vite.config.ts (ui/) — broad '@' first shadows the specific feature/lib rules
import path from "node:path"
import { defineConfig } from "vitest/config"
import react from "@vitejs/plugin-react"

export default defineConfig({
  plugins: [react()],
  resolve: {
    alias: [
      { find: /^@/, replacement: path.resolve(__dirname, "./src") }, // first = wins
      { find: /^@\/features\/quotes/, replacement: path.resolve(__dirname, "./src/features/quotes") },
      { find: /^@\/lib/, replacement: path.resolve(__dirname, "./src/lib") },
    ],
  },
})
```

Why it fails: the generic `/^@/` is the first entry, so first-rule-wins short-circuits every later, more specific `@/features/quotes` and `@/lib` rules — a `@/lib/currency` import resolves through the broad `./src` replacement instead of the intended `./src/lib` mapping. The dedicated rules silently never fire, and aliased imports land in the wrong directories. §2 requires the narrowest finds first so no broad alias shadows a specific one.

### §3 — For pattern aliases use the array form with RegExp finds, e.g. `{ find: /^(.*)\.js$/, replacement: '$1.alias' }`, where regex captures become $1-style replacement tokens; never try to capture path segments in the object/string form, which has no regex replacement support.

**Simple — right**

```ts
import { defineConfig } from "vite"

export default defineConfig({
  resolve: {
    alias: [
      // Array form with RegExp find; the capture group feeds the $1 replacement token.
      { find: /^(.*)\.js$/, replacement: "$1.mjs" },
    ],
  },
})
```

**Simple — wrong** — violates: "never try to capture path segments in the object/string form, which has no regex replacement support"

```ts
import { defineConfig } from "vite"

export default defineConfig({
  resolve: {
    alias: {
      "^(.*)\\.js$": "$1.mjs", // regex-looking key in the object form — treated as a literal string
    },
  },
})
```

Why it fails: the object/string form treats the key as a literal string prefix and has no regex replacement support — `"$1"` in the value is not expanded to a captured segment, it is emitted verbatim. `import x from "any/dir/foo.js"` never matches the literal key `^(.*)\.js$`, so the pattern is inert and imports stay unresolved against the intended target. Only the array form with a RegExp `find` performs capture-token replacement, which is why §3 requires it for pattern aliases.

**Complex — right**

```ts
// vite.config.ts (ui/) — array alias form rewrites a legacy .js to the real module
import path from "node:path"
import { defineConfig } from "vitest/config"
import react from "@vitejs/plugin-react"
import tailwindcss from "@tailwindcss/vite"

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: {
    alias: [
      // Regex find with a $1 token spits a per-file absolute replacement.
      { find: /^@\/utils\/(.+)\.tsx$/, replacement: path.resolve(__dirname, "./src/utils/$1.ts") },
      { find: /^@\//, replacement: path.resolve(__dirname, "./src/") },
    ],
  },
})
```

**Complex — wrong**

```ts
// vite.config.ts (ui/) — trying to regex-capture in the object form
import { defineConfig } from "vitest/config"
import react from "@vitejs/plugin-react"

export default defineConfig({
  plugins: [react()],
  resolve: {
    alias: {
      "@": path.resolve(__dirname, "./src"),
      "^@/utils/(.+)\\.tsx$": path.resolve(__dirname, "./src/utils/$1.ts"), // literal key, no $1 expansion
    },
  },
})
```

Why it fails: the `^@/utils/(.+)\\.tsx$` entry is a key in the object/string form, which does literal string matching with zero regex capture support — the `$1` in the replacement is never substituted, and the regex anchors `^…$` never match an import path. `@/utils/format.tsx` falls through to the broad `@` alias and resolves to `./src/utils/format.tsx` as a plain file under `src/`, not through the intended `.tsx → .ts` rewrite. §3's array+RegExp form is the only way captures produce `$1` tokens.

### §4 — Keep alias keys stable and registered in a single place so both Vite (resolve.alias) and your tsconfig paths consume the same '@' convention during build and typecheck; never define '@' in resolve.alias while forgetting the matching tsconfig paths, which breaks `tsc -b` and IDE jumps.

**Simple — right**

```ts
import { fileURLToPath, URL } from "node:url"
import { defineConfig } from "vite"

export default defineConfig({
  resolve: {
    alias: {
      "@": fileURLToPath(new URL("./src", import.meta.url)),
    },
  },
})
```

```jsonc
// tsconfig.json — mirrors the '@' convention in "paths"
{
  "compilerOptions": {
    "baseUrl": ".",
    "paths": { "@/*": ["./src/*"] }
  }
}
```

**Simple — wrong** — violates: "never define '@' in resolve.alias while forgetting the matching tsconfig paths, which breaks `tsc -b` and IDE jumps"

```ts
import { fileURLToPath, URL } from "node:url"
import { defineConfig } from "vite"

export default defineConfig({
  resolve: {
    alias: { "@": fileURLToPath(new URL("./src", import.meta.url)) },
  },
})
```

```jsonc
// tsconfig.json — no "paths"; '@' exists only in Vite, not in type-land
{
  "compilerOptions": {
    "baseUrl": "."
  }
}
```

Why it fails: `resolve.alias` teaches Vite what `@` means at bundle time, but TypeScript has its own resolver — `tsc -b` and the IDE resolve imports from `tsconfig` `"paths"`, not from `vite.config.ts`. With `"@/*"` absent from `paths`, every `@/component` import is an unresolved module: `tsc -b` errors with TS2307 "Cannot find module", and Ctrl+click/IDE Jump-to-Definition dead-ends. §4 requires the same `@` convention registered in both places so build and typecheck agree.

**Complex — right**

```ts
// vite.config.ts (ui/) — alias matches ui/vite.config.ts:14, the '@' → ./src convention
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

```jsonc
// ui/tsconfig.app.json — matching "paths" so tsc -b and the IDE see the same '@'
{
  "compilerOptions": {
    "baseUrl": ".",
    "paths": { "@/*": ["./src/*"] }, // line 7 in the live ui/tsconfig.app.json
    "module": "esnext",
    "moduleResolution": "bundler",
    "jsx": "react-jsx",
    "types": ["vite/client"],
    "skipLibCheck": true
  },
  "include": ["src"]
}
```

**Complex — wrong**

```ts
// vite.config.ts (ui/) — alias declared, but tsconfig paths forgotten
import path from "node:path"
import { defineConfig } from "vitest/config"
import react from "@vitejs/plugin-react"

export default defineConfig({
  plugins: [react()],
  resolve: {
    alias: { "@": path.resolve(__dirname, "./src") },
  },
})
```

```jsonc
// ui/tsconfig.app.json — 'paths' block omitted
{
  "compilerOptions": {
    "baseUrl": ".",
    "module": "esnext",
    "moduleResolution": "bundler",
    "jsx": "react-jsx"
  },
  "include": ["src"]
}
```

Why it fails: keeping the `@` absolute alias in `vite.config.ts` (mirroring `ui/vite.config.ts:14`) but dropping the `"paths": { "@/*": ["./src/*"] }` from `ui/tsconfig.app.json` (present at line 7 in the live file) splits the convention across two unrelated systems. Vite bundles `@/…` fine, but the composite `tsc -b` typecheck and every IDE jump now fail TS2307 on the same `@/…` imports because TS only consults `tsconfig` `paths`. The right pair keeps both registered so build and typecheck resolve `@` identically — the core of §4.
