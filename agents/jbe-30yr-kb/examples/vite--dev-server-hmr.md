# jbe-30yr examples — vite.md § dev-server-hmr

### §1 — Keep the dev server on native ESM so HMR can push per-module updates (React Fast Refresh, Vue SFCs) without a full page reload, often reflecting in under 50ms; never bundle dev output into monolithic chunks that forfeit per-module HMR.

**Simple — right**

```jsonc
// package.json — dev runs source as ESM through Vite's dev server
{
  "scripts": {
    "dev": "vite", // serves per-module ESM, never a monolithic bundle
    "build": "tsc -b && vite build"
  }
}
```

**Simple — wrong** — violates: "never bundle dev output into monolithic chunks that forfeit per-module HMR"

```jsonc
// package.json — dev pipelined through a bundler that emits one big blob
{
  "scripts": {
    "dev": "esbuild src/index.tsx --bundle --outfile=dist/app.js --servedir=dist",
    "build": "tsc -b && vite build"
  }
}
```

Why it fails: running `esbuild --bundle` for dev concats every module into one flat `dist/app.js` blob and serves that. The dev server no longer serves per-module ESM graphs, so Vite's HMR (which tracks the module graph and hot-swaps just the edited module) has nothing to patch — a single-file bundle is invalidated as a whole, forcing a full page reload on every edit and losing the sub-50ms targeted update §1 promises. Native ESM source through `vite` is what gives per-module HMR.

**Complex — right**

```ts
// vite.config.ts (ui/) — dev serves native ESM; the real bundle config is reserved for build
import path from "node:path";
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  define: {
    "process.env.NODE_ENV": JSON.stringify(process.env.NODE_ENV ?? "development"),
  },
  plugins: [react(), tailwindcss()], // react() wires React Fast Refresh per-module HMR
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: { host: "0.0.0.0", port: 5173, strictPort: true },
  // build.rolldownOptions is production-only; `vite dev` never touches it,
  // so nothing bundles the dev graph — see ui/vite.config.ts:16-85
  build: {
    rolldownOptions: {
      output: { codeSplitting: { groups: [ /* ... */ ] } },
    },
  },
});
```

**Complex — wrong**

```ts
// dev server pointing at a pre-built single-fragment bundle loses HMR
import path from "node:path";
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: {
    host: "0.0.0.0",
    // serving a flat bundle instead of the ESM module graph
    middlewareMode: true,
  },
  // pretend the rolldown codeSplitting of ui/vite.config.ts matters during dev
  build: {
    minify: "oxc",
    rolldownOptions: { output: { inlineDynamicImports: true } },
  },
});
```

Why it fails: `inlineDynamicImports: true` plus serving a pre-bundled artifact collapses the app into a single blob even during `vite dev`. Vite's HMR is built around the ESM module graph — with the graph flattened, a change to one source file can't be diffed and hot-applied as a fresh module; the whole page reloads and React Fast Refresh state (form input, scroll, an opened modal) is thrown away. The live `ui/vite.config.ts` keeps the ESM source graph in dev and only runs `rolldownOptions.codeSplitting` at build time, which is exactly the separation §1 demands.

### §2 — Edit only when HMR cannot reuse state — Vite applies HMR and reloads only when a changed module cannot be hot-updated; never rely on a full page reload to see every edit, losing app state a targeted HMR update would preserve.

**Simple — right**

```tsx
// src/components/Counter.tsx — a component change hot-updates, preserving app state
export function Counter() {
  return <span>Count: 0</span>;
}
```

```tsx
// src/main.tsx — component tree mounted once, NOT re-mounted on every edit
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
```

**Simple — wrong** — violates: "never rely on a full page reload to see every edit"

```tsx
// src/main.tsx — swallowing the HMR signal forces a reload instead of Fast Refresh
import { createRoot } from "react-dom/client";

createRoot(document.getElementById("root")!).render(<App />);

// accepts every update as if it were a full tree replacement → drops component state
if (import.meta.hot) {
  import.meta.hot.accept(() => {
    createRoot(document.getElementById("root")!).render(<App />);
  });
}
```

Why it fails: self-managing `import.meta.hot.accept` that re-renders the whole root treats every edit as a full replacement, discarding React Fast Refresh's granular per-component hot update. Any state held in child components — form fields, a TanStack Query cache, a hovered row — is destroyed on each keystroke. §2 says to let Vite decide: it hot-applies only the changed component and resets to a reload only when the module genuinely can't be hot-updated, so you don't hand-roll a reload that loses state.

**Complex — right**

```tsx
// ui/src/features/quotes/pages/quote-detail.tsx — Fast Refresh preserves editor + query state
import { useParams } from "react-router";
import { useQuery } from "@tanstack/react-query";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";

const schema = z.object({ note: z.string().max(500) });
type FormValues = z.infer<typeof schema>;

export function QuoteDetailPage() {
  const { id } = useParams();
  const { data } = useQuery({ queryKey: ["quote", id], queryFn: fetchQuote });
  const form = useForm<FormValues>({ resolver: zodResolver(schema) });

  // While you restyle {form.getValues().note}, HMR hot-updates only this module;
  // the axios/TanStack-loaded data and the in-progress draft survive the edit.
  return <QuoteForm form={form} quote={data} />;
}
```

**Complex — wrong**

```tsx
// ui/src/app/main.tsx — a manual HMR-accept that re-mounts the whole tree on each edit
import { createRoot } from "react-dom/client";
import { App } from "./app/index";

createRoot(document.getElementById("root")!).render(<App />);

if (import.meta.hot) {
  // re-creates the root on EVERY edit: drops dwh queries, forms, open toasts
  import.meta.hot.accept("./app/index.tsx", async (mod) => {
    const root = createRoot(document.getElementById("root")!);
    root.render(<mod.App />);
  });
}
```

Why it fails: eagerly calling `import.meta.hot.accept` on the app entry and re-creating a fresh `createRoot` on each edit defeats Fast Refresh. React Fast Refresh already diffs the module graph and re-renders only the exported component that changed; overriding it here re-runs the entire app mount, wiping the TanStack Query cache, the react-hook-form state of whatever page is open, and any i18next language selection. §2 requires trusting Vite's granular HMR (edit only what can't be hot-updated) instead of forcing a root-level reload that destroys state.

### §3 — Point `server.port` (default 5173) knowing Vite auto-selects the next free port when 5173 is taken; never assume the configured port is the real listening port and wire clients to it unconditionally.

**Simple — right**

```bash
# .env / README — read the ACTUAL port, which Vite may have bumped to 5174
# when 5173 was busy — never hard-coded assumptions
export VITE_DEV_URL="http://localhost:5173"   # fallback, but verify: vite prints "Local:" with the real port
```

**Simple — wrong** — violates: "never assume the configured port is the real listening port and wire clients to it unconditionally"

```bash
# A client script that WIRES to 5173 unconditionally — breaks when Vite picks 5174
open "http://localhost:5173"   # silently wrong if vite chose 5174
curl -sf http://localhost:5173/api/health || echo "dev server not on 5173"
```

Why it fails: Vite only honors `server.port` when the port is free; otherwise it logs the actual port and auto-binds the next free one. Anything that wires to the configured port unconditionally — a `curl`, a hard-coded redirect, an open-tab script — misses the server entirely when 5173 is taken. §3 says to read the port Vite actually reports (the "Local:" line, or a watcher on the returned address) rather than assume the configured value is the live one.

**Complex — right**

```ts
// vite.config.ts (ui/) — a dev helper driven by the RELATIVE '/api' proxy, not an absolute port
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: {
    host: "0.0.0.0",
    port: 5173,                 // preferred — ui/vite.config.ts:88
    strictPort: true,           // FAIL instead of silently bumping — ui/vite.config.ts:89
    allowedHosts: [".trycloudflare.com"],
    proxy: {                    // '/api' origin-relative — survives any port Vite binds
      "/api": { target: "http://api:8000", changeOrigin: true },
    },
  },
});
```

```ts
// ui/src/features/insights/api.ts — fetch() hits a relative URL, never a hard-coded host
const API_BASE = import.meta.env.VITE_API_BASE_URL ?? ""; // dev default ''
 fetch(`${API_BASE}/api/...`); // resolves against the SAME port the page loaded on
```

**Complex — wrong**

```ts
// ui/src/features/.../api.ts — absolute 'localhost:5173' baked into fetch is wrong
const API_BASE = "http://localhost:5173"; // dead when Vite binds 5174 or a tunnel host

export async function loadQuotes() {
  const res = await fetch(`${API_BASE}/api/quotes`); // hard-coded port
  return res.json();
}
```

Why it fails: hard-coding `http://localhost:5173` into the fetch base mirrors the hubris §3 forbids — it assumes the configured port is the real one. Quotery runs dev with `allowedHosts: [".trycloudflare.com"]` and other hosts, so the page commonly loads on a non-5173 origin; an absolute 5173 fetch would cross-origin and 404/401. The right version uses `import.meta.env.VITE_API_BASE_URL` (defaulting to the empty relative origin in `ui/src/features/insights/api.ts:374`) so requests ride the same host the SPA was served on, whatever port Vite chose.

### §4 — Close against a restricted CORS origin — set `server.cors` to an explicit allowlist (default permits localhost/127.0.0.1/::1); never set `server.cors: true` so any website can fetch from your dev server and download your source.

**Simple — right**

```ts
// vite.config.ts — allow only the SPA origin to read the dev server
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    cors: {
      origin: ["http://localhost:5173", "http://127.0.0.1:5173"],
    },
  },
});
```

**Simple — wrong** — violates: "never set `server.cors: true` so any website can fetch from your dev server and download your source"

```ts
// vite.config.ts — server.cors: true opens the dev server to ANY origin
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    cors: true, // reflects any Origin → any site can read the dev server responses
  },
});
```

Why it fails: `server.cors: true` reflects whatever Origin the request carries, which effectively disables the CORS sandbox on your dev server. A malicious page the developer visits can `fetch('http://localhost:5173/src/...')` and, because the dev server answers with the attacker's Origin reflected, read your raw source and any dev-only data it serves. The default already restricts to localhost/127.0.0.1/::1; §4 says write an explicit origin allowlist to stay closed rather than flipping CORS wide open.

**Complex — right**

```ts
// vite.config.ts (ui/) — explicit dev CORS allowlist, matching the tunnel host Quotery uses
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: {
    host: "0.0.0.0",
    port: 5173,
    strictPort: true,
    allowedHosts: [".trycloudflare.com"],               // ui/vite.config.ts:90
    cors: {
      origin: [
        "http://localhost:5173",
        "http://127.0.0.1:5173",
        /https?:\/\/.*\.trycloudflare\.com/,             // same tunnel origin set
      ],
    },
    proxy: { "/api": { target: "http://api:8000", changeOrigin: true } },
  },
});
```

**Complex — wrong**

```ts
// vite.config.ts (ui/) — 'cors: true' fatally widens the default localhost-only gate
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  server: {
    host: "0.0.0.0",
    port: 5173,
    strictPort: true,
    cors: true, // every Origin reflected → anyone can read served source
  },
});
```

Why it fails: swapping the live config's default (local-only CORS) for `cors: true` means any website can send cross-origin requests to the dev server and read the responses — including `src/` files the app never intended to expose and any dev-only endpoints behind the `/api` proxy. Because the server is tuned to `host: "0.0.0.0"` (reachable on the LAN) and a `.trycloudflare.com` tunnel, an attacker's page does not even need the reader to be on localhost to exfiltrate. §4 demands the explicit allowlist (the localhost + tunnel matcher above) so only real app origins get CORS access.

### §5 — Configure the HMR/WebSocket transport via `server.ws` (protocol/host/port/timeout/clientPort) or `server.hmr: false` to disable the overlay, since the old hmr ws fields are deprecated; never tweak deprecated `server.hmr.protocol/host/port` fields.

**Simple — right**

```ts
// vite.config.ts — modern server.ws transport options
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    host: "localhost",
    ws: { host: "127.0.0.1", port: 5173 }, // WebSocket transport under server.ws
  },
});
```

**Simple — wrong** — violates: "never tweak deprecated `server.hmr.protocol/host/port` fields"

```ts
// vite.config.ts — stale server.hmr.* ws controls (deprecated in Vite 4+)
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    hmr: { protocol: "wss", host: "example.test", port: 443 },
  },
});
```

Why it fails: the `server.hmr.protocol/host/port` fields are the deprecated names for configuring the HMR WebSocket transport. In current Vite they are ignored (the supported shape is `server.ws`) while a deprecation warning fires, so the developer believes they pinned the wss transport but the running server uses defaults — HMR silently connects over the wrong protocol/host and updates stop landing. §5 routes all HMR/WS transport through `server.ws` (or `server.hmr: false` to kill the overlay), never the removed `server.hmr.*` ws fields.

**Complex — right**

```ts
// vite.config.ts (ui/) — dev over a tunnel needs the HMR WS to reach the same host
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: {
    host: "0.0.0.0",
    port: 5173,
    strictPort: true,
    allowedHosts: [".trycloudflare.com"],
    // HMR WS rides the tunnel host Vite reports; ws transport, not deprecated hmr.*
    ws: { host: "0.0.0.0", port: 5173 },
    proxy: { "/api": { target: "http://api:8000", changeOrigin: true } },
  },
});
```

**Complex — wrong**

```ts
// vite.config.ts (ui/) — "fixing" tunnel HMR with the deprecated hmr.proto/host fields
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  server: {
    host: "0.0.0.0",
    port: 5173,
    strictPort: true,
    allowedHosts: [".trycloudflare.com"],
    hmr: {                                               // deprecated — ignored at runtime
      protocol: "wss",
      host: "https-something.trycloudflare.com",
    },
  },
});
```

Why it fails: writing `server.hmr.protocol/host` reproduces the §5 anti-pattern on a Quotery-shaped tunnel setup — those fields are deprecated and ignored, so the HMR WebSocket still binds to the default host/port and the browser's WSS connection cannot be established through `*.trycloudflare.com`. Fast Refresh silently goes dead (every edit triggers a hard reload, or no reload at all) because the transport was never actually reconfigured. The right block routes the WS transport through `server.ws`, which the current Vite honors.

### §6 — When edits come from outside the native watcher (e.g. some WSL/networked editors) tune `server.watch` with chokidar options, using `usePolling` only as a last resort because it raises CPU; never leave watching untouched while external-file edits never trigger HMR.

**Simple — right**

```ts
// vite.config.ts — chokidar ignores heavy, irrelevant trees; no polling yet
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    watch: {
      ignored: ["**/dist/**", "**/.git/**", "**/node_modules/**"],
    },
  },
});
```

**Simple — wrong** — violates: "never leave watching untouched while external-file edits never trigger HMR"

```ts
// vite.config.ts — default watch; edits from a networked editor never fire HMR
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    // nothing here — fsevents doesn't see network-mounted files, so no HMR
  },
});
```

Why it fails: Vite's default watcher uses the native fsevents inotify-equivalent, which does not surface change events for files edited outside the watched hosts — e.g. through a SMB/WSL-mounted share or an editor that writes via a different transport. With an untouched `server.watch`, the running dev server never receives the event, so the browser never hot-updates; the developer sees their edit do nothing. §6 says to tune `server.watch` chokidar options (ignored paths, interval) to what the external editor actually needs, reaching for `usePolling: true` only when events genuinely don't arrive, accepting the CPU cost.

**Complex — right**

```ts
// vite.config.ts (ui/) — Quotery's own config already polls for container/network edits (ui/vite.config.ts:91)
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: {
    host: "0.0.0.0",
    port: 5173,
    strictPort: true,
    allowedHosts: [".trycloudflare.com"],
    // files are edited inside the session docker container (api/ui), where native
    // inotify events don't propagate to this host — polling is the documented last resort
    watch: {
      usePolling: true, // ui/vite.config.ts:91 — necessary for container-mounted edits
      interval: 1000,
      ignored: ["**/dist/**", "**/node_modules/**"],
    },
    proxy: { "/api": { target: "http://api:8000", changeOrigin: true } },
  },
});
```

**Complex — wrong**

```ts
// vite.config.ts (ui/) — leaves watch stock while the editor writes over the mount
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  server: {
    host: "0.0.0.0",
    port: 5173,
    strictPort: true,
    allowedHosts: [".trycloudflare.com"],
    // clone of ui/vite.config.ts minus the 'watch: { usePolling: true }' of line 91
    // → container/network-driven saves never reach the watcher → no HMR
  },
});
```

Why it fails: the shipped `ui/vite.config.ts:91` explicitly sets `server.watch: { usePolling: true }` because Quotery's sources are edited inside session docker containers and over network mounts where the native host watcher receives no change events. Dropping that `watch` block (the "Complex — wrong" clone) leaves the watcher on defaults, so every save the engineer makes never triggers HMR and the browser shows stale code — exactly the "watching untouched while external edits never HMR" failure §6 forbids. Keep `usePolling` (last resort, it does cost CPU, but it is the only thing that works for these mounts) rather than pretending defaults will cope.
