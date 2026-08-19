# jbe-30yr examples — vite.md § server-proxy

Project reference: the real `ui/vite.config.ts` proxy block is at `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/vite.config.ts:92-118`. Real code cited where it maps to a rule; otherwise representative React 19 / Vite 8 / TS 6 / TanStack Query 5 code.

### §1 — Map backend routes under server.proxy as `{ key: targetOrOptions }`, e.g. `'/api': { target: 'http://localhost:4000', changeOrigin: true }`, so dev requests hit the API while origin-relative URLs stay in code; never hard-code an absolute backend URL into client fetch calls.

**Simple — right**
```ts
// vite.config.ts
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  server: {
    proxy: {
      "/api": {
        target: "http://localhost:4000",
        changeOrigin: true,
      },
    },
  },
});
```
Client code stays origin-relative, so it works identically in dev and prod:
```ts
// fetch('/api/health')  -> dev: proxied to :4000, prod: same-origin
```

**Simple — wrong** — violates: "never hard-code an absolute backend URL into client fetch calls"
```ts
// api.ts
export async function getHealth() {
  const res = await fetch("http://localhost:4000/api/health"); // absolute backend URL in client
  return res.json();
}
```
```ts
// vite.config.ts — no server.proxy at all
export default defineConfig({ plugins: [react()] });
```

Why it fails: the client bundle hard-codes `http://localhost:4000`. In dev it only reaches the backend from a machine where `localhost:4000` is correct, and in production the deploy host is entirely different — the fetch silently hits the wrong origin (or a dead one). Origin-relative `/api/...` URLs let `server.proxy` rewrite the host in dev while the same string works against the real backend in prod. Also, `localhost` in a Docker/Vite dev container points at the browser host, not the API service. The real `ui/vite.config.ts:92-96` proxies `/api` to `target: "http://api:8000"` with `changeOrigin: true`; the UI code calls origin-relative `/api/...` and the network layer at `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/...` never sees the service host.

**Complex — right**
```ts
// vite.config.ts
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: {
    host: "0.0.0.0",
    port: 5173,
    strictPort: true,
    proxy: {
      "/api": { target: "http://api:8000", changeOrigin: true },
    },
  },
});
```
```ts
// src/features/.../api.ts — TanStack Query 5 client, origin-relative path
import { axiosInstance } from "@/lib/axios";

export async function fetchHealth() {
  const { data } = await axiosInstance.get<HealthDto>("/api/health");
  return data;
}

// useQuery call site
const { data } = useQuery({ queryKey: ["health"], queryFn: fetchHealth });
```

**Complex — wrong**
```ts
// src/lib/axios.ts — hard-coded dev backend URL inside the client
import axios from "axios";

export const axiosInstance = axios.create({
  baseURL: "http://api:8000", // absolute backend origin in client code
});
```
```ts
// vite.config.ts — no proxy entry for /api
export default defineConfig({
  server: { host: "0.0.0.0", port: 5173, strictPort: true },
});
```

Why it fails: `baseURL: "http://api:8000"` bakes a container-internal service name into the shipped bundle. Any browser hitting the built UI can never resolve `api` (it is not a DNS name users have), and even in dev the CORS origin and Host header are wrong. The equivalent in the real repo is clearly the opposite — `ui/vite.config.ts:92-96` declares the `/api` proxy so the client keeps origin-relative calls; the same code then works when served from `dev-quotery.io/api` in production. Rule §1 exists precisely to keep the deployment origin out of client code.

### §2 — Prefix proxy keys with your configured `base` whenever base is not root, because proxy keys match the request path the client actually sends; never leave keys at '/foo' while base is '/app/…' so incoming '/app/foo' paths pass through unproxied.

**Simple — right**
```ts
import { defineConfig } from "vite";

export default defineConfig({
  base: "/app/",
  server: {
    proxy: {
      "/app/api": { target: "http://localhost:4000", changeOrigin: true },
    },
  },
});
```

**Simple — wrong** — violates: "never leave keys at '/foo' while base is '/app/…' so incoming '/app/foo' paths pass through unproxied"
```ts
import { defineConfig } from "vite";

export default defineConfig({
  base: "/app/", // non-root base
  server: {
    proxy: {
      "/api": { target: "http://localhost:4000", changeOrigin: true },
    },
  },
});
```

Why it fails: with `base: "/app/"` every asset and request is served under `/app/...`. A browser requesting `/app/api/health` reaches the Vite dev server, whose proxy keys are matched against the full request path — `/app/api/health` does not start with `/api`, so the rule never fires and `/app/api/health` passes through as a static-file miss (404 on the SPA handler). Prefixing the key to `/app/api` makes the exact incoming path match. Origin base + keys must share the same prefix because proxy matching is purely path-based.

**Complex — right**
```ts
// vite.config.ts — app deployed under a sub-path base
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

const BASE = "/app/";

export default defineConfig({
  base: BASE,
  plugins: [react()],
  server: {
    proxy: {
      [`${BASE}api`]: { target: "http://api:8000", changeOrigin: true },
      [`${BASE}oauth`]: { target: "http://api:8000", changeOrigin: true },
    },
  },
});
```
Client calls stay origin-relative and inherit the base automatically because the router and Vite rewrite asset URLs with the base:
```ts
// src/lib/axios.ts
export const axiosInstance = axios.create({ baseURL: "/app/api" }); // keep in sync with base
```

**Complex — wrong**
```ts
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  base: "/app/",
  plugins: [react()],
  server: {
    proxy: {
      // keys DO NOT carry the /app/ prefix
      "/api": { target: "http://api:8000", changeOrigin: true },
    },
  },
});
```
```ts
// src/lib/axios.ts — client quite reasonably uses the served path
export const axiosInstance = axios.create({ baseURL: "/app/api" });
```

Why it fails: the client sends `/app/api/...` (that is the path the browser truly hits under the `/app/` base), but the proxy key is the bare `/api`. The Vite dev server matches keys against the request path and `/app/...` does not match `/api`, so every API request falls through to the SPA fallback instead of the backend. Mirroring the base in the proxy keys (e.g. `'/app/api'`) is the only way to reconcile the two. Rule §2 is exactly this trap: key list and `base` must agree on the prefix.

### §3 — Use a RegExp key (leading ^) when one proxy must cascade across many paths, and rewrite the matched prefix with a `rewrite` callback, e.g. `rewrite: (path) => path.replace(/^\/api/, '')`; never duplicate near-identical proxy entries per route.

**Simple — right**
```ts
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    proxy: {
      "^/api": {
        target: "http://localhost:4000",
        changeOrigin: true,
        rewrite: (path) => path.replace(/^\/api/, ""),
      },
    },
  },
});
```
One key handles `/api/a`, `/api/b`, `/api/c` and strips the `/api` prefix before forwarding.

**Simple — wrong** — violates: "never duplicate near-identical proxy entries per route"
```ts
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    proxy: {
      "/api/a": { target: "http://localhost:4000", changeOrigin: true, rewrite: (p) => p.replace(/^\/api\/a/, "") },
      "/api/b": { target: "http://localhost:4000", changeOrigin: true, rewrite: (p) => p.replace(/^\/api\/b/, "") },
      "/api/c": { target: "http://localhost:4000", changeOrigin: true, rewrite: (p) => p.replace(/^\/api\/c/, "") },
    },
  },
});
```

Why it fails: three near-identical entries, each re-declaring the same `target`, `changeOrigin`, and a hand-rolled strip that will drift the moment a fourth route (`/api/d`) is added but forgotten. A single `^/api` RegExp key with one `rewrite` strips the shared prefix for every path, is a single place to change, and cannot silently miss a route. Duplication is a maintenance hazard the rule forbids.

**Complex — right**
```ts
// Conflates the /q/ SPA route family with one RegExp key, mirroring the real
// ui/vite.config.ts:109-117 block which uses a RegExp key + callback per path class.
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: {
    proxy: {
      // One RegExp rule cascades across every /q/<token>/mailer path; the
      // cleanup SPA URL passes through via an explicit bypass.
      "^/q/": {
        target: "http://api:8000",
        changeOrigin: true,
        bypass(req) {
          const url = new URL(req.url || "", "http://localhost");
          // /q/<token> and /q/<token>/ are the SPA shell — never proxy
          if (/^\/q\/[^/]+\/?$/.test(url.pathname)) return url.pathname;
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
// Duplicated per-route entries instead of one cascading RegExp key
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: {
    proxy: {
      "/q/abc123/mailer": { target: "http://api:8000", changeOrigin: true },
      "/q/abc123/file": { target: "http://api:8000", changeOrigin: true },
      "/q/def456/mailer": { target: "http://api:8000", changeOrigin: true },
      "/q/def456/file": { target: "http://api:8000", changeOrigin: true },
    },
  },
});
```

Why it fails: one entry per (token, sub-route) pair means the table explodes with every new token and every new sub-path, and a fresh token (`/q/xyz789/mailer`) is silently unproxied because no matching literal key exists. The real `ui/vite.config.ts:109-117` collapses this family to a single `^/q/` RegExp key with a `bypass()` for the SPA shell — the non-duplicated, cascade form this rule mandates. Per-route literals are the exact anti-pattern.

### §4 — Set `changeOrigin: true` for cross-host proxy targets so the Host header is rewritten to the target and the backend sees a valid origin; never proxy to a remote target without it.

**Simple — right**
```ts
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    proxy: {
      "/api": { target: "http://backend.example.com", changeOrigin: true },
    },
  },
});
```

**Simple — wrong** — violates: "never proxy to a remote target without it"
```ts
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    proxy: {
      "/api": { target: "http://backend.example.com" }, // no changeOrigin
    },
  },
});
```

Why it fails: without `changeOrigin: true` the request is forwarded with the original `Host: localhost:5173` header. Many backends validate the `Host`/origin against an allowlist (CSRF checks, virtual-host routing, CORS origin echo) and will reject or misroute a request carrying `localhost`. `changeOrigin` rewrites the `Host` header to `backend.example.com` before forwarding, so the remote backend sees a legitimate origin.

**Complex — right**
```ts
// Real project form: every cross-host target sets changeOrigin: true
// (see ui/vite.config.ts:92-118 — /api, /oauth, /og, /files, ^/q/ all do).
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: {
    proxy: {
      "/oauth": { target: "http://api:8000", changeOrigin: true },
      "/og": { target: "http://api:8000", changeOrigin: true },
      "/files": { target: "http://api:8000", changeOrigin: true },
    },
  },
});
```

**Complex — wrong**
```ts
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: {
    proxy: {
      "/files": { target: "http://api:8000" }, // changeOrigin omitted
      "/og": { target: "http://api:8000" },     // changeOrigin omitted
    },
  },
});
```

Why it fails: the backend at `http://api:8000` sees `Host: localhost:5173` (or `0.0.0.0`). Django's ALLOWED_HOSTS / CSRF origin validation will reject these cross-host requests with a `DisallowedHost`-class error, breaking OAuth callbacks and file delivery. The real `ui/vite.config.ts:95` (`changeOrigin: true` on the `/api` target) exists precisely to make the service accept the proxied request; dropping it silently breaks every rule-§4 route.

### §5 — Enable WebSocket proxying with `ws: true` (and consider `rewriteWsOrigin`) when your dev flow needs socket.io-style connections through server.proxy; never expect WebSocket traffic to proxy through it while ws is off.

**Simple — right**
```ts
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    proxy: {
      "/ws": {
        target: "ws://localhost:3000",
        ws: true,
        changeOrigin: true,
      },
    },
  },
});
```

**Simple — wrong** — violates: "never expect WebSocket traffic to proxy through it while ws is off"
```ts
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    proxy: {
      "/ws": { target: "ws://localhost:3000" }, // ws: false (default)
    },
  },
});
```

Why it fails: `server.proxy` only forwards WebSocket upgrade requests when `ws: true`; the default is off. The browser's `new WebSocket('/ws')` performs an HTTP `Upgrade: websocket` handshake that the proxy terminates as a plain request (or drops) because the `ws` option never enabled the upgrade handler. The client hangs on `CONNECTING` or the socket errors immediately — HTTP calls through the same key work, WebSocket never does.

**Complex — right**
```ts
// HMR-style: socket.io on a shared /api prefix needs ws: true on an anchor
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: {
    proxy: {
      "/api": {
        target: "http://api:8000",
        changeOrigin: true,
        // socket.io may use the same /api origin at runtime
        ws: true,
      },
    },
  },
});
```
```ts
// client — socket naming is origin-relative, so it reuses the proxy
import { io } from "socket.io-client";

export function connectLive(tenantId: string) {
  return io("/api/live", { path: "/api/socket.io" });
}
```

**Complex — wrong**
```ts
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: {
    proxy: {
      "/api": { target: "http://api:8000", changeOrigin: true }, // ws off
    },
  },
});
```
```ts
import { io } from "socket.io-client";
export const live = io("/api/live", { path: "/api/socket.io" });
```

Why it fails: the REST calls through `/api` succeed (the proxy's regular HTTP path works), so the config "looks fine" — but the socket.io `Upgrade` handshake over the same `/api` prefix is never proxied because `ws: true` is absent. Developers debugging the missing live updates are chasing a socket that can never connect. The rule §5 warning is exactly this silent asymmetry: HTTP proxied, WebSocket dead, unless `ws: true`.

### §6 — Reach the underlying proxy instance (http-proxy-3) via the `configure` callback only when declarative options are insufficient; never write a custom middleware plugin via configureServer for what server.proxy already expresses declaratively.

**Simple — right**
```ts
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    proxy: {
      "/api": {
        target: "http://localhost:4000",
        changeOrigin: true,
        configure: (proxy) => {
          proxy.on("error", (err, req, res) => {
            console.error("proxy error", err);
            if (!res.headersSent) res.writeHead(502, { "Content-Type": "text/plain" });
          });
        },
      },
    },
  },
});
```

**Simple — wrong** — violates: "never write a custom middleware plugin via configureServer for what server.proxy already expresses declaratively"
```ts
import { defineConfig, type Plugin } from "vite";
import { createProxyMiddleware } from "http-proxy-middleware";

function proxyPlugin(): Plugin {
  return {
    name: "custom-proxy",
    configureServer(server) {
      server.middlewares.use("/api", createProxyMiddleware({
        target: "http://localhost:4000",
        changeOrigin: true,
      }));
    },
  };
}

export default defineConfig({ plugins: [proxyPlugin()] });
```

Why it fails: `configureServer` + `http-proxy-middleware` re-implements by hand exactly what `server.proxy` declares in one line — the same target, the same `changeOrigin`, plus a whole new dependency. It bypasses Vite's own proxy lifecycle, complicates HMR/file-serving ordering, and is harder to type-check. The declarative form stays native to Vite and only needs the imperative `configure` callback when you truly need raw proxy-instance hooks (like custom error handling above).

**Complex — right**
```ts
// Add a custom error handler without abandoning the declarative proxy.
// (Real ui/vite.config.ts:92-118 has no configureServer middleware — only
// declarative proxy blocks, the pattern this rule protects.)
import path from "node:path";
import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
  server: {
    proxy: {
      "/api": {
        target: "http://api:8000",
        changeOrigin: true,
        configure: (proxy) => {
          proxy.on("error", (err) => {
            // Surface backend downtime to the dev log instead of a silent hang
            console.error("[proxy] /api target unreachable:", err.code ?? err.message);
          });
        },
      },
    },
  },
});
```

**Complex — wrong**
```ts
// Custom middleware re-implements the declarative /api proxy by hand.
import path from "node:path";
import { defineConfig, type Plugin } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import { createProxyMiddleware } from "http-proxy-middleware";

function apiProxy(): Plugin {
  return {
    name: "api-proxy",
    configureServer(server) {
      server.middlewares.use("/api", createProxyMiddleware({
        target: "http://api:8000",
        changeOrigin: true,
        logLevel: "silent",
      }));
    },
  };
}

export default defineConfig({
  plugins: [react(), tailwindcss(), apiProxy()],
  resolve: { alias: { "@": path.resolve(__dirname, "./src") } },
});
```

Why it fails: the middleware re-creates the exact `/api` → `http://api:8000` proxy the repo already expresses declaratively (compare `ui/vite.config.ts:92-96`) — same target, same `changeOrigin` — only now as a hand-rolled `configureServer` plugin needing a second dependency (`http-proxy-middleware`) and manual middleware ordering. Any behavior the declarative proxy offers (key matching, `rewrite`, `bypass`, Host rewrite) must be re-litigated by hand. Rule §6 says: keep it declarative; reach the proxy instance via `configure` only when declarative options genuinely cannot express the need.
