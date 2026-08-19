# jbe-30yr examples — performance.md § core-web-vitals-and-long-tasks

### §1 — Target LCP of 2.5s or less, CLS of 0.1 or less, and INP of 200ms or less at the 75th percentile across mobile and desktop

**Simple — right**
```ts
// target the real number: 75th percentile, mobile-first
const target: CoreWebVitalsTarget = {
  lcp: 2500, // ms
  cls: 0.1,
  inp: 200, // ms
  percentile: 0.75,
  formFactor: "mobile",
}
```
**Simple — wrong** — violates: "never optimize for a single median page load instead of the 75th percentile on mobile"
```ts
// median desktop load only — hides the slow tail that real mobile users feel
const target = { lcp: 2500, cls: 0.1, inp: 200 }
```
Why it fails: A median (p50) desktop-only figure is flattered by the fastest users and masks the slow mobile p75 that Web Vitals actually grade. p50 "passes" while the p75 mobile load still trips the 2.5s LCP budget, so shipped pages keep underperforming exactly where Google scores them.
**Complex — right**
```tsx
// app/main.tsx — register web-vitals at the 75th percentile, labeled mobile + desktop
import { onCLS, onINP, onLCP } from "web-vitals"

const METRIC_THRESHOLDS = { lcp: 2500, cls: 0.1, inp: 200 }

function sendVitals({ name, value, rating }: Metric) {
  if (rating === "needs-improvement" || rating === "poor") {
    posthog?.capture("web_vitals", {
      name,            // "LCP" | "CLS" | "INP"
      value,           // real measured ms / score
      rating,
      percentile: 0.75,
      formFactor: "mobile" in navigator ? "mobile" : "desktop",
    })
  }
}

for (const loader of [onLCP, onINP, onCLS]) {
  loader(sendVitals, { reportAllChanges: false })
}
```
**Complex — wrong**
```tsx
// only runs once (default reportAllChanges), and only measures a single visit
onLCP(({ value }) => {
  if (value > 2500) console.warn("slow LCP") // no percentile, no form factor, no CLS/INP
})
```
Why it fails: It reports one median-ish sample with no p75 grouping and no mobile/desktop split, so slow mobile sessions are averaged away; it also never captures CLS or INP at all, so the two other budgets are unmonitored and regressions ship silently.

### §2 — Start the LCP resource load as early as possible and let the LCP element render as soon as its resource finishes

**Simple — right**
```html
<!-- LCP image is the very first fetchpriority=high resource the HTML requests -->
<link rel="preload" as="image" fetchpriority="high" href="/hero-quote.png">
<img src="/hero-quote.png" fetchpriority="high" alt="Quote preview" width="1200" height="630">
```
**Simple — wrong** — violates: "never delay the LCP resource start while other scripts/styles block it and the main thread stays busy"
```html
<img data-lazy-src="/hero-quote.png" alt="Quote preview"><!-- src hidden behind JS -->
<script src="/big-bundle.js" async></script> <!-- blocks until parsed before src is set -->
```
Why it fails: The browser cannot begin the LCP fetch until a script runs and copies `data-lazy-src` into `src`, and parsing the large script keeps the main thread busy first — both push the LCP resource start late and inflate LCP toward the p75 budget.
**Complex — right**
```tsx
// features/landing/components/hero.tsx — inline src + explicit dimensions, no JS gating
import { useTranslation } from "react-i18next"

export function Hero() {
  const { t } = useTranslation(["landing"])
  return (
    <section className="relative">
      {/* width/height reserve layout (CLS §3), src eager so LCP starts immediately */}
      <img
        src="/img/lcp/hero-quote.webp"
        srcSet="/img/lcp/hero-quote-600w.webp 600w,
                /img/lcp/hero-quote-1200w.webp 1200w"
        sizes="(min-width: 1024px) 1200px, 100vw"
        fetchPriority="high"
        alt={t("hero.screenshot_alt")}
        width={1200}
        height={630}
        className="w-full"
      />
    </section>
  )
}
```
**Complex — wrong**
```tsx
// feature/landing/components/hero.tsx — LCP src set imperatively after mount
export function Hero() {
  const [src, setSrc] = useState("")
  useEffect(() => {
    setSrc("/img/lcp/hero-quote.webp") // LCP can't start until after first paint + effect
  }, [])
  return <img src={src} alt="Quote preview" />
}
```
Why it fails: The `src` is empty on first paint and only assigned in a `useEffect`, so the LCP resource round-trip starts after mount instead of being the first thing the HTML requests — delaying the LCP resource start exactly what §2 forbids, measured in the p75 regression.

### §3 — Reserve space for late-loading ads, embeds, and iframes with min-height/aspect-ratio, keep placeholders visible

**Simple — right**
```html
<div class="ad-slot" style="min-height: 250px; aspect-ratio: 3/1;">Advertisement</div>
```
**Simple — wrong** — violates: "never collapse reserved ad space when the server returns no ad, which causes as much CLS as inserting content"
```html
<div class="ad-slot"></div>
<script>
  // when the ad SDK returns nothing, the empty div collapses to 0 height
</script>
```
Why it fails: If the container starts empty and is collapsed to zero height whenever no ad fills, the reserved space vanishes — producing the same downward CLS as if the ad had just been inserted, but in the "no ad" path nobody is watching.
**Complex — right**
```tsx
// features/quotes/components/up-sell-banner.tsx — stable reserved height, placeholder visible
export function UpsellBanner() {
  return (
    // min-height keeps a stable box even when the embed leaves the layout; no collapse
    <aside
      aria-label="Related services"
      className="mb-4 min-h-24 overflow-hidden rounded-lg border"
      style={{ aspectRatio: "16 / 4" }}
    >
      <EmbedQuoteWizardFallback />
    </aside>
  )
}
```
**Complex — wrong**
```tsx
// features/quotes/components/up-sell-banner.tsx — height collapses when embed is skipped
export function UpsellBanner({ enabled }: { enabled: boolean }) {
  if (!enabled) return null // reserved region disappears entirely → jump in layout
  return <aside className="mb-4">{/* tall embed renders later, pushes content down */}</aside>
}
```
Why it fails: Two CLS sources in one component: when `enabled` is false the container returns `null` and the page collapses (no reserved min-height), and when it is true the tall embed mounts later and shoves content down. Both reflow text below at the p75 budget — reserved space must persist whether or not the embed fills it.

### §4 — Animate with transform (translate/scale) instead of properties that trigger re-layout

**Simple — right**
```css
.quote-card:hover {
  transform: translateY(-4px) scale(1.02); /* composited, no re-layout */
  box-shadow: 0 12px 24px rgb(0 0 0 / 0.15);
  transition: transform 200ms ease;
}
```
**Simple — wrong** — violates: "never animate top/left/box-shadow/box-sizing, which cause layout shifts even on their own layer"
```css
.tooltip {
  top: 10px; /* animating top forces layout every frame */
  left: 20px;
  transition: top 200ms ease;
}
```
Why it fails: `top`/`left` change geometry, so the browser recomputes layout (and paints) every animation frame on the main thread instead of handing the motion to the compositor — the frames that should be cheap turn into full re-layout passes, and on a busy main thread the p75 interaction latency climbs.
**Complex — right**
```tsx
// shared/components/responsive-table-frame.tsx — motion only on composited transform
import { cx } from "class-variance-authority"

// (project already keeps transform-based hover; keep the pattern elsewhere too)
export function StickyColumnPin({ pinned }: { pinned: boolean }) {
  return (
    <button
      type="button"
      onClick={() => {/* toggle pin */}}
      className={cx(
        "transition-transform duration-200 ease-out",
        pinned && "translate-x-0 opacity-100",
        !pinned && "-translate-x-8 opacity-0",
      )}
    >
      Pin
    </button>
  )
}
```
**Complex — wrong**
```tsx
// features/dashboard/components/map-card.tsx — animating layout properties of a live subtree
export function MapCard({ expanded }: { expanded: boolean }) {
  return (
    <div
      className="transition-all duration-300"
      style={{ top: expanded ? 0 : 64, left: expanded ? 0 : 24 }}
    >
      <LiveQuoteMap />
    </div>
  )
}
```
Why it fails: Driving `top`/`left`/`transition-all` on a container holding an always-rendered LiveQuoteMap re-layouts the whole map subtree every frame, not just the card chrome — expensive main-thread work that competes with input handling and adds p75 jank; `transform: translate(...)` would keep it on the compositor.

### §5 — Keep pages bfcache-eligible so back/forward navigations restore layout without repeated shifts

**Simple — right**
```ts
// nothing registers unload / beforeunload; no pagehide listeners that break restoration
window.addEventListener("pageshow", (e) => {
  if (e.persisted) refreshReferencedData() /* still bfcache-friendly */
})
```
**Simple — wrong** — violates: "never block the bfcache (e.g. via listeners or unload handlers), making returning users re-experience layout shifts"
```js
window.addEventListener("unload", () => {
  navigator.sendBeacon("/telemetry", JSON.stringify({ page: location.pathname }))
})
```
Why it fails: The presence of an `unload`/`beforeunload`/`pagehide` (non-persisted) listener prompts the browser to disqualify the page from the bfcache, so back/forward reloads the page from scratch — the LCP/CLS cycle replays and the returning user sees layout shifts a second time.
**Complex — right**
```tsx
// shared/lib/notification-sound.ts (pattern) — suspend sound on pagehide, restore on pageshow/persisted
useEffect(() => {
  let ctx: AudioContext | null = null
  const onHide = () => { ctx?.suspend() }        // pagehide, no unload listener
  const onShow = (e: PageTransitionEvent) => {   // runs even on bfcache restore
    if (e.persisted) ctx?.resume()
  }
  window.addEventListener("pagehide", onHide)
  window.addEventListener("pageshow", onShow)
  return () => {
    window.removeEventListener("pagehide", onHide)
    window.removeEventListener("pageshow", onShow)
  }
}, [])
```
**Complex — wrong**
```tsx
// features/ap/pages/bill-form.tsx (pattern) — blocking unload listener kills bfcache
useEffect(() => {
  window.addEventListener("unload", () => {
    sessionStorage.setItem("bill-draft", JSON.stringify(draft)) // blocks restore
  })
  return () => window.removeEventListener("unload", () => {})
}, [draft])
```
Why it fails: `unload` is a bfcache disqualifier per §5 — the draft write happens but every back/forward navigation cold-reloads bill-form, reruns all effects and refetches, and replays the initial layout/shift. `pagehide`+`pageshow` would keep persistence AND bfcache eligibility.

### §6 — Yield to the main thread (setTimeout 0) and defer non-critical work until after the next frame

**Simple — right**
```js
requestAnimationFrame(() => computeHoverPreview(el)) // defer to after next frame
```
**Simple — wrong** — violates: "never run long synchronous tasks that block the main thread from responding to other interactions"
```js
computeSettings(); computeDashboard(); computeCharts(); // all sync, back to back
```
Why it fails: Every one of these runs inline in the same callback/effect, so the aggregated synchronous work occupies the main thread past 50ms and any click or keypress queued meanwhile waits — a blocking long task that shows up directly in the p75 INP.
**Complex — right**
```tsx
// features/insights/pages/dashboard.tsx — heavy slice scheduled after next frame
import { useEffect, useState } from "react"

export function Dashboard({ rows }: { rows: QueryRow[] }) {
  const [visibleRows, setVisibleRows] = useState(rows)
  useEffect(() => {
    // let first paint + input land, then crunch the big slice on the next ticks
    const id = requestIdleCallback(
      () => setVisibleRows(rows.map(enrichForChart)),
      { timeout: 300 },
    )
    return () => cancelIdleCallback(id)
  }, [rows])
  return <ChartTable rows={visibleRows} />
}
```
**Complex — wrong**
```tsx
// features/insights/pages/dashboard.tsx — everything synchronously in one effect
export function Dashboard({ rows }: { rows: QueryRow[] }) {
  // direct render-time transform blocks first paint on a non-critical computation
  const enriched = rows.map(enrichForChart).filter(pivotSeries).flatMap(groupByMonth)
  return <ChartTable rows={enriched} />
}
```
Why it fails: The array pipeline runs synchronously during the render cycle every time, joining a long main-thread task before the user can interact — the exact §6 violation: non-critical work is not deferred past the next frame, so p75 INP balloons and the page feels frozen on load.

### §7 — Avoid layout thrashing by not interleaving style writes with reads of those styles

**Simple — right**
```js
// read all layout first, then write once
const rect = el.getBoundingClientRect()
const target = rect.top + newOffset
el.style.top = `${target}px` // single write after reads
```
**Simple — wrong** — violates: "never update styles then immediately request their values in JS, forcing synchronous layout work"
```js
for (const box of boxes) {
  box.style.top = box.offsetTop + 40 + "px" // read-then-write in a loop → forced layout each pass
}
```
Why it fails: Reading `offsetTop` right after writing `style.top` forces a synchronous layout flush per iteration (read forces the pending write to be applied), so a loop of N boxes does N forced synchronous layouts instead of batching them at the end.
**Complex — right**
```tsx
// features/quotes/pages/quote-detail.tsx:1519-1527 — batched reads inside one rAF, single setState
const onScroll = () => {
  if (raf) return
  raf = requestAnimationFrame(() => {
    raf = 0
    const containerTop = scrollContainer.getBoundingClientRect().top
    // ALL reads happen here, one batch, no style writes interleaved
    let winner: string | null = null
    let winnerTop = -Infinity
    for (const h of headers) {
      const top = h.getBoundingClientRect().top - containerTop
      if (top <= 1 && top > winnerTop) { winnerTop = top; winner = h.dataset.groupHeader ?? null }
    }
    setActiveStickyGroup((prev) => (prev === winner ? prev : winner)) // one write
  })
}
```
**Complex — wrong**
```tsx
// features/quotes/pages/quote-detail.tsx (anti-pattern) — read/write interleaved per header
const onScrollSync = () => {
  for (const h of headers) {
    // write a highlight, then immediately read the same header's box → forced layout each time
    h.style.background = "var(--accent)"
    const top = h.getBoundingClientRect().top // forces the pending background write through layout
    activeMap.set(h.dataset.groupHeader, top)
  }
}
```
Why it fails: Each iteration writes a style then reads `getBoundingClientRect()`, forcing a synchronous layout flush per header. Across many headers on every scroll frame this is repeated forced layout work on the main thread — the §7 thrash — degrading p75 responsiveness an order worse than batching the reads into a single rAF callback.

### §8 — Measure with the web-vitals library, not raw LargestContentfulPaint/load/DOMContentLoaded events

**Simple — right**
```ts
import { onINP } from "web-vitals"
onINP(sendToAnalytics) // handles background tabs, bfcache restores, prerender
```
**Simple — wrong** — violates: "never use raw LargestContentfulPaint/load/DOMContentLoaded events that do not reflect what users actually see"
```js
window.addEventListener("load", () => {
  console.log("loaded", performance.now()) // not a Web Vital, not what users see
})
```
Why it fails: `load` fires even for background tabs and prerendered pages the user never actually saw, and it measures the whole page load rather than the visual LCP/LS element; it also ignores bfcache restores where `load` does not fire at all but the user is back on the page.
**Complex — right**
```tsx
// shared/lib/vitals.ts — one web-vitals pass for LCP/CLS/INP, dedicated metric objects
import { onCLS, onINP, onLCP } from "web-vitals"

export function trackWebVitals(sink: (m: Metric) => void) {
  // library alone knows about hidden-tab suppression + bfcache restores
  for (const next of [onLCP, onINP, onCLS]) next(sink, { reportAllChanges: true })
}
```
**Complex — wrong**
```tsx
// shared/lib/vitals.ts (anti-pattern) — hand-rolled timing using raw lifecycle events
import { useEffect } from "react"

export function useRawPerf() {
  useEffect(() => {
    let lcpStart = 0
    const t = new PerformanceObserver((list) => {
      for (const { startTime } of list.getEntries() as PerformanceEntry[])
        lcpStart = Math.max(lcpStart, startTime) // manual LCP, wrong for bg tabs/bfcache
    })
    t.observe({ type: "largest-contentful-paint", buffered: true })
    window.addEventListener("pagehide", () => postLcp(lcpStart))
  }, [])
}
```
Why it fails: A hand-rolled `PerformanceObserver` for LCP fires in hidden/prerendered tabs and ignores bfcache restores, and `pagehide` reporting can disconnect from what was actually painted — so the p75 numbers the team reads are biased and the LCP/CLS/INP budgets from §1 are graded against garbage instead of the web-vitals library's reconciled figures.
