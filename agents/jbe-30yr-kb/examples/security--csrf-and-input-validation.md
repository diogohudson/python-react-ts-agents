# jbe-30yr examples — security.md § csrf-and-input-validation

### §1 — Validate every untrusted input with zod schemas (and `.parse` on the boundary) before using it in state or API calls; never consume raw user/URL/query data into state or requests without shape/type validation.

**Simple — right**

```ts
import { z } from "zod"

// Parse on the boundary — the URL is the DRF/API boundary for untrusted input.
const tokenSchema = z.string().min(8).uuid().optional()

function readToken(raw: string | null): string | undefined {
  return tokenSchema.parse(raw) // throws on shape/type mismatch; never propagates a malformed value
}
```

**Simple — wrong** — violates: "never consume raw user/URL/query data into state or requests without shape/type validation"

```ts
function readToken(raw: string | null): string {
  return raw || "" // raw, unvalidated, possibly null/malformed string used as-is
}
```

Why it fails: `raw` is consumed verbatim with no shape/type check. A malformed, unexpected, or maliciously-typed value flows straight into state and then into API calls. There is no `z.object`/`z.string` boundary parse, so the code cannot reject out-of-schema input early — exactly what §1 forbids.

**Complex — right**

```tsx
import { useSearchParams } from "react-router"
import { useQuery } from "@tanstack/react-query"
import { z } from "zod"

// One schema for the whole query surface — the boundary gate for untrusted URL input.
const inviteParamsSchema = z.object({
  token: z.string().min(8).optional(),
})

export function InviteAcceptGate() {
  const [searchParams] = useSearchParams()

  // .safeParse keeps a bad URL from throwing; we treat the failure as "no/expired token".
  const params = inviteParamsSchema.safeParse({
    token: searchParams.get("token"),
  })
  const token = params.success ? params.data.token : undefined

  const preflight = useQuery({
    queryKey: ["invite-preflight", token ?? "none"],
    queryFn: () => invitePreflight(token ?? ""),
    enabled: !!token,
  })
  // ...render gated on validated `token`
}
```

**Complex — wrong**

```tsx
import { useSearchParams } from "react-router"
import { useQuery } from "@tanstack/react-query"

export function InviteAcceptGate() {
  const [searchParams] = useSearchParams()

  // Identical to ui/src/features/auth/pages/invite-accept.tsx:80 —
  // the URL query value is read raw, no zod boundary parse.
  const token = searchParams.get("token") ?? ""

  const preflight = useQuery({
    queryKey: ["invite-preflight", token],
    queryFn: () => invitePreflight(token),
    enabled: !!token,
  })
  // ...render branching on malformed/oversized/mistyped token unchecked
}
```

Why it fails: `searchParams.get("token") ?? ""` reads untrusted URL data straight into state and into the `useQuery` key + `invitePreflight(token)` call (mirrors the live pattern at ui/src/features/auth/pages/invite-accept.tsx:80, 87-89). No `z.object` schema validates shape/type at the boundary, so an unexpected query parameter shape (e.g. a non-string, an oversized token, a token with the wrong charset) is consumed unvalidated and forwarded to the API — the precise §1 violation. The "right" version wraps the same read in `inviteParamsSchema.safeParse` so only schema-validated data reaches state and requests.
