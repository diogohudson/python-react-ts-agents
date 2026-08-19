## 🐍 Python/Django routing — ALWAYS delegate to `djg-30yr`

**Trigger:** any task whose development involves at least one Python (`.py`) file — writing, editing, debugging, reviewing, or reasoning about Django/Python backend code.

**Rule:**
- When a task involves Python/Django code, delegate the implementation and/or review to the `djg-30yr` subagent (Marcus Oliveira) instead of doing it inline.
- **Review routing (non-negotiable):** ANY requested review — a PR review, a code audit, a "review this diff" or "review this file/function" request — whose scope touches at least one Python (`.py`) file MUST be delegated to `djg-30yr`. Do not run a Python-touching review inline and do not route it to a generic reviewer. This takes precedence over any project-level reviewer mapping for the Python portion.
- This covers Django backend review: route Django/Python backend reviews to `djg-30yr`. Where a project CLAUDE.md names a different reviewer for Python/Django work, this rule takes precedence for the Django/Python portion.
- Non-Python work is unaffected: marketing, design, finance, sales, supply-chain tasks keep their existing routing. Frontend (React/TS) routes to `jbe-30yr` (see the React/TypeScript routing section below).

**Caveat (honest):** CLAUDE.md is advisory context, not enforced config. This makes `djg-30yr` the *always-preferred* agent for Python/Django work; it is not a hard guarantee. If a case slips through, tighten the trigger above. Project-level rules load after this file and can contradict it — if a project explicitly overrides, that project's rule wins.

## ⚛️ React/TypeScript routing — ALWAYS delegate to `jbe-30yr`

**Trigger:** any task whose development involves at least one frontend file (`.ts`, `.tsx`, `.jsx`, `.css`, `.scss`) — writing, editing, debugging, reviewing, or reasoning about React/TypeScript/Vite frontend code.

**Rule:**
- When a task involves React/TypeScript frontend code, delegate the implementation and/or review to the `jbe-30yr` subagent instead of doing it inline.
- **Review routing (non-negotiable):** ANY requested review whose scope touches at least one frontend file (`.ts`/`.tsx`/`.jsx`/`.css`) MUST be delegated to `jbe-30yr`. This takes precedence over any project-level reviewer mapping for the frontend portion.
- Non-frontend work is unaffected: Python/Django (→ `djg-30yr`), marketing, design, finance, sales, supply-chain tasks keep their existing routing.

**Caveat (honest):** CLAUDE.md is advisory context, not enforced config. This makes `jbe-30yr` the *always-preferred* agent for React/TypeScript work; it is not a hard guarantee. If a case slips through, tighten the trigger above. Project-level rules load after this file and can contradict it — if a project explicitly overrides, that project's rule wins.
