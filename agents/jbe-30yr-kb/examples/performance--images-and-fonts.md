# jbe-30yr examples — performance.md § images-and-fonts

### §1 — Set both width and height attributes (or aspect-ratio) on every `<img>` and `<video>` so the browser reserves space before load; never omit dimensions and rely only on CSS `width:100%`, causing text to shift down when the image loads.

**Simple — right**
```html
<img src="/img/hero.png" width="1200" height="630" alt="Quotery hero" />
```

**Simple — wrong** — violates: "omit dimensions and rely only on CSS width:100%"
```html
<img src="/img/hero.png" alt="Quotery hero" class="w-full" />
```

Why it fails: the element has zero intrinsic height before the image bytes arrive, so the paragraph below starts at the top of the reserved box and is pushed down by `630px` the instant the image loads — a CLS event. Giving both attributes (or `aspect-ratio` + one dimension) lets the browser reserve height from HTML alone, before any fetch.

**Complex — right**
In `ui/src/features/client-portal-admin/pages/branding.tsx:79` the logo image reserves space through explicit `h-7 w-7` classes (a fixed height and width from the token scale), so the surrounding header row does not shift when the logo arrives. Better still, give the element an intrinsic size via attributes so the browser can reserve space even before the stylesheet:
```tsx
<div className="flex items-center gap-2">
  <img
    src={logoUrl}
    alt=""
    width={28}
    height={28}
    className="h-7 w-7 rounded object-contain"
  />
  <span className="font-semibold">{t("portal.name")}</span>
</div>
```

**Complex — wrong**
```tsx
<img
  src={logoUrl}
  alt=""
  className="h-7 w-7 rounded object-contain"
/>
```
`h-7 w-7` reserves space only once Tailwind is compiled and applied, and if the stylesheet is a blocking `<link>` the browser still has no intrinsic dimension in the HTML to reserve height against. The `width`/`height` attributes give the layout engine the number it needs synchronously after parsing the HTML, independent of CSS load timing.

Why it fails: relying on any external actor (a class in a not-yet-applied stylesheet, `style` injected by JS, or `object-cover` alone) delays the height reservation and lets text reflow when the image lands. The §1 rule is satisfied only by intrinsic dimensions present at HTML parse time.

### §2 — Ensure every srcset candidate shares the same aspect ratio so the chosen source does not change layout; never serve srcset variants with differing aspect ratios that reflow the page depending on which is selected.

**Simple — right**
```html
<img
  src="/img/hero-640.jpg"
  srcset="/img/hero-640.jpg 640w, /img/hero-1280.jpg 1280w"
  width="1280" height="720" alt="Hero"
/>
```
All three files are `16:9`, so whichever the browser picks, it occupies the same 16:9 box.

**Simple — wrong** — violates: "serve srcset variants with differing aspect ratios"
```html
<img
  src="/img/hero-640-4x3.jpg"
  srcset="/img/hero-640-4x3.jpg 640w, /img/hero-1280-16x9.jpg 1280w"
  width="1280" height="960" alt="Hero"
/>
```

Why it fails: a `4:3` 640w candidate and a `16:9` 1280w candidate render the same element at different heights depending on viewport width/DPR. On a small phone the 4:3 is chosen and the hero is taller; on desktop the 16:9 is chosen and it is shorter — the section below visibly jumps between breakpoints.

**Complex — right**
Tie `srcset` to a single aspect-ratio bucket. Reserve the box with the attributes already present, then let every candidate carry that same ratio:
```tsx
type ImgUrl = (path: string, w: number) => string

const PHOTO_RATIO = 3 / 2 // 3:2 everywhere

// resolvePhotoUrl mirrors ui/src/features/products/pages/detail.tsx:183 by
// building API-backed URLs from VITE_API_BASE_URL; sized variants are missing
// in the real backend, so this shows the shape that must eventually exist.
const photoW = 640
const photo = resolvePhotoUrl(product.image_url ?? "")

<img
  src={photo}
  srcset={`${photo}?w=640 640w, ${photo}?w=1280 1280w`}
  width="640"
  height={Math.round(640 / PHOTO_RATIO)}
  className="rounded object-cover"
  alt={product.name}
/>
```

**Complex — wrong**
```tsx
<img
  src={img640Square}
  srcset={`${img640Square} 640w, ${img1280Landscape} 1280w`}
  className="w-full h-[200px] object-cover"
  alt={product.name}
/>
```

Why it fails: the two candidates have different aspect ratios (`1:1` vs `16:9`) yet `object-cover` with a fixed `h-[200px]` forces the element to a third size. Every source produces a different crop, and if the fixed-height class is what reserves layout, changing which candidate downloads can also trigger a repaint of the cropping box. §2 wants the candidates to be the *same* ratio so layout is identical no matter which one is selected.

### §3 — Describe candidate sources with width descriptors (600w, 1200w) and pair them with a sizes attribute expressing the rendered width; never write srcset width descriptors without a sizes attribute.

**Simple — right**
```html
<img
  src="/img/landing.webp"
  srcset="/img/landing-600.webp 600w, /img/landing-1200.webp 1200w"
  sizes="(min-width: 900px) 1200px, 100vw"
  width="1200" height="800" alt="Dashboard"
/>
```

**Simple — wrong** — violates: "write srcset width descriptors without a sizes attribute"
```html
<img src="/img/landing.webp" srcset="/img/landing-600.webp 600w, /img/landing-1200.webp 1200w" alt="Dashboard" />
```

Why it fails: width (`600w`) descriptors tell the browser the pixel size of the source but give it no idea how wide the image *renders*. Without `sizes`, the browser assumes `100vw` — so on a large monitor it picks `1200w`, and on a small one `600w`, producing the correct unit but never choosing a source near the element's *actual* CSS width (e.g. a 400px sidebar picks 600w when a 480w source would do). `sizes` is half of the width-descriptor contract.

**Complex — right**
```tsx
function BrandSnapshot() {
  const base = resolvePhotoUrl("/brand/screenshot")
  return (
    <div className="grid md:grid-cols-2 gap-8">
      <img
        src={`${base}.png`}
        srcSet={`${base}-640.png 640w, ${base}-1024.png 1024w, ${base}-1536.png 1536w`}
        sizes="(min-width: 768px) 50vw, 100vw"
        width={1536} height={960}
        className="rounded-xl border border-border w-full"
        alt="Quotery dashboard screenshot"
      />
    </div>
  )
}
```

**Complex — wrong**
```tsx
<img
  src={`${base}.png`}
  srcSet={`${base}-640.png 640w, ${base}-1024.png 1024w, ${base}-1536.png 1536w`}
  className="w-full rounded-xl"
  alt="Quotery dashboard screenshot"
/>
```

Why it fails: inside a `md:grid-cols-2` the image renders at `~50vw`, but with no `sizes` the browser assumes `100vw` on every viewport and over-fetches (`1024w`/`1536w`) on tablets where a `640w` source is already plenty. §3 is violated exactly: width descriptors exist, `sizes` is missing, so the chosen source never tracks the real rendered width.

### §4 — Use explicit x (DPR) descriptors only when the image renders at a fixed CSS width regardless of viewport; never use DPR descriptors for images whose rendered size varies with the viewport instead of width descriptors.

**Simple — right**
```html
<!-- Always 400px wide (a fixed logo in a header) → DPR descriptors are correct -->
<img
  src="/logo/quotery.png"
  srcset="/logo/quotery.png 1x, /logo/quotery@2x.png 2x"
  width="400" height="80" alt="Quotery logo"
/>
```

**Simple — wrong** — violates: "use DPR descriptors for images whose rendered size varies with the viewport"
```html
<img
  src="/dashboard.png"
  srcset="/dashboard.png 1x, /dashboard@2x.png 2x"
  width="1200" height="800" alt="Dashboard" class="w-full"
/>
```

Why it fails: the dashboard is `w-full`, so its CSS width varies from ~360px on a phone to ~1200px on a desktop. `1x/2x` descriptors pick sources by DPR only — a 2x phone still gets `dashboard@2x.png` (2400px wide) which it could never render beyond its actual width. Width descriptors + `sizes` are the correct mechanism when rendered width is viewport-derived.

**Complex — right**
The real product photo (`ui/src/features/products/pages/detail.tsx:805`) is rendered at a *fixed* 200px box, so DPR descriptors are legitimate — but the current code serves a single unscaled source. Pair the fixed box with explicit DPR variants:
```tsx
<img
  src={previewUrl ?? resolvePhotoUrl(product.image_url!)}
  srcSet={`${resolvePhotoUrl(product.image_url!)}?dpr=1 1x, ${resolvePhotoUrl(product.image_url!)}?dpr=2 2x`}
  width={200} height={200}
  className="object-contain rounded border border-border"
  alt={`${product.name} photo`}
  onError={handlePhotoError}
/>
```

**Complex — wrong**
```tsx
<img
  src={resolvePhotoUrl(product.image_url!)}
  srcSet={`${resolvePhotoUrl(product.image_url!)}?dpr=1 1x, ${resolvePhotoUrl(product.image_url!)}?dpr=2 2x`}
  style={{ width: 200, height: 200 }}
  alt={`${product.name} photo`}
/>
```

Why it fails: this is a borderline case that reveals the real project's gap. If the 200px `style` were ever replaced by a responsive `w-full` in a card grid (as in product list rows), DPR descriptors silently stop working: a 420w list cell never asks for less than the `1x` variant because there is no `sizes` and no width bucket, so every device downloads the same file. §4 is only satisfied while the rendered width really is pinned to 200px; the moment it becomes viewport-relative, width descriptors must replace the `1x/2x` scheme.

### §5 — Serve sized-down sources appropriate to the display instead of one huge high-resolution image to every user; never ship a single large image source that is tiny on screen but costs full download bytes on small displays.

**Simple — right**
```html
<img
  src="/thumb-64.jpg"
  srcset="/thumb-64.jpg 64w, /thumb-256.jpg 256w"
  sizes="64px"
  width="64" height="64" alt="Thumb"
/>
```

**Simple — wrong** — violates: "ship a single large image source that is tiny on screen"
```html
<img src="/original-4000.jpg" width="64" height="64" alt="Thumb" />
```

Why it fails: a 64px thumbnail downloads a multi-megabyte 4000px original on every device, inflating bandwidth and blocking earlier LCP resources.

**Complex — right**
The real product photo (`ui/src/features/products/pages/detail.tsx:805`) renders at a fixed 200px but currently calls `resolvePhotoUrl(product.image_url!)` with no sized variant. Serve a 320px variant for the 200px box (with room for @2x) instead of whatever original the backend stored:
```tsx
const photo = resolvePhotoUrl(product.image_url!)
<img
  src={`${photo}?w=320`}
  srcSet={`${photo}?w=320 320w, ${photo}?w=640 640w`}
  sizes="200px"
  width={200} height={200}
  className="object-contain rounded border border-border"
  alt={`${product.name} photo`}
/>
```

**Complex — wrong**
```tsx
<img
  src={resolvePhotoUrl(product.image_url!) ?? previewUrl}
  style={{ width: 200, height: 200 }}
  className="object-contain rounded border border-border"
  alt={`${product.name} photo`}
/>
```

Why it fails: this is the current `detail.tsx:805` behavior — a single source sourced straight from the storage origin with no downscale. If the backend stores a `4000x3000` original, a 200px sidebar box forces every product detail visit to download that whole file. §5 requires a sized candidate (~320w–640w) chosen against an explicit `sizes="200px"`.

### §6 — Set fetchpriority="high" on the likely LCP image and never lazy-load the LCP image; never lazy-load the LCP image or hide its src behind JS, delaying the LCP resource start and hurting LCP.

**Simple — right**
```html
<img src="/hero.webp" fetchpriority="high" width="1200" height="630" alt="Hero" />
```

**Simple — wrong** — violates: "lazy-load the LCP image"
```html
<img src="/hero.webp" loading="lazy" width="1200" height="630" alt="Hero" />
```

Why it fails: lazy images are fetched only when they approach the viewport, which for an above-the-fold hero has already passed by the time the observer fires — the LCP resource starts late, and with a low priority the request may compete behind other font/script loads, pushing LCP over budget.

**Complex — right**
Give the landing hero (`landing_page` uses a `Hero` section; see `BrandFontsPage.tsx:38`) an explicit high priority and an explicit non-lazy load. Below-the-fold cards keep `loading="lazy"`:
```tsx
<section className="relative overflow-hidden ...">
  <img
    src={resolvePhotoUrl("/marketing/dashboard-hero.webp")}
    fetchPriority="high"
    width={1600} height={1000}
    className="absolute inset-0 object-cover"
    alt=""
  />
</section>
```

**Complex — wrong**
```tsx
function Hero() {
  const [hintVisible] = useState(false)
  return (
    <img
      src={resolvePhotoUrl("/marketing/dashboard-hero.webp")}
      loading="lazy"
      className="w-full object-cover"
      alt="Dashboard preview"
    />
  )
}
```

Why it fails: the hero is a fully-visible first-frame image (the LCP element), but `loading="lazy"` asks the browser to wait for it to "scroll near the viewport" — which, at page top, delays the fetch start until after scripts parse. The LCP resource begins late and competes for bandwidth; `fetchPriority="high"` plus omitting `loading="lazy"` is required so the browser starts it immediately at high priority.

### §7 — Preload the LCP image with `<link rel="preload" fetchpriority="high" as="image" href=...>` when it is only referenced from external CSS/JS; never discover the LCP resource late via JS libraries or CSS background images, forcing the browser to wait for scripts.

**Simple — right**
```html
<link rel="preload" as="image" fetchpriority="high" href="/hero.webp" />
```

**Simple — wrong** — violates: "discover the LCP resource late via ... CSS background images"
```css
.hero { background-image: url("/hero.webp"); }
```
(no preload in the HTML head)

Why it fails: a CSS background image is only requested when the stylesheet has loaded *and* the element is laid out with that rule applied — the fetch waits on CSS parse. An explicit `<link rel="preload">` in `<head>` tells the browser about the resource immediately, in the preload scanner, before any stylesheet or script.

**Complex — right**
The landing page's hero uses inline `backgroundImage: "var(--gradient-hero)"` (Not images) and the header is reserved in HTML — but where an above-the-fold image is only reachable via a styling rule, add a preload in the Vite `landing_page/index.html` head so the fetch starts in the preload scanner:
```html
<!-- landing_page/index.html -->
<link rel="preload" as="image" fetchpriority="high"
  href="/img/hero-1600.webp" />
```

**Complex — wrong**
```tsx
// Logo thumbnails resolved at runtime from the API origin
function LogoStrip() {
  const { data } = useQuery({ queryKey: ["logs"], queryFn: fetchLogos })
  return (
    <div>
      <h1>Quotery customers</h1>
      <LogoScroller urls={data.items.map((i) => i.logoUrl)} />
    </div>
  )
}
```

Why it fails: the LCP element here is a logo inside the strip that is only resolved after (a) React mounts, (b) `useQuery` completes a network fetch, and (c) a child maps out `<img>` tags. Until step (b) the browser does not even know the URL, so the LCP resource starts late — exactly the "discover late via JS libraries" §7 prohibits. A `<link rel="preload">` for the known critical logo (or referencing it directly in static HTML) fixes the start time.

### §8 — Self-host critical resources on the same origin as the HTML, or preconnect to a third-party image CDN origin; never host LCP-critical images on a different origin, adding DNS/TCP/TLS connection setup before the fetch can start.

**Simple — right**
```html
<!-- same origin: no connection setup needed -->
<img src="/assets/logo.png" width="120" height="120" alt="Logo" />
```

**Simple — wrong** — violates: "never host LCP-critical images on a different origin"
```html
<img src="https://cdn.external-cdn.com/logo.png" width="120" height="120" alt="Logo" />
```
(no preconnect)

Why it fails: a cross-origin image needs a fresh DNS lookup, TCP handshake, and TLS negotiation before the first byte — potentially 300–800ms that must elapse before the LCP resource can even start.

**Complex — right**
`landing_page/index.html:17` already declares `<link rel="preconnect" href="https://app.quotery.io" />` — the right tool when images must come from the separate `app.quotery.io` origin. Apply it to any origin that owns LCP-critical images (logo, hero) so the connection warms before the fetch is requested:
```html
<link rel="preconnect" href="https://app.quotery.io" />
<link rel="dns-prefetch" href="https://app.quotery.io" />
```
Brand fonts are already self-hosted same-origin at `/collateral/*.ttf` (see `landing_page/src/brand/brandAssets.ts:58` and `BrandFontsPage.tsx:38`), which is the gold standard.

**Complex — wrong**
```tsx
// Hero consumed introspectively from a third-party screenshot service
function Hero() {
  return (
    <img
      src="https://shots.external-service.dev/quotery-dashboard/1600x900.webp"
      fetchPriority="high"
      className="w-full object-cover"
      alt="Dashboard"
    />
  )
}
```
(no `preconnect` for `shots.external-service.dev`, no self-hosting)

Why it fails: the LCP-critical hero lives on an unreferenced third-party origin. The preload scanner cannot warm the connection that `preview` does `link rel=preconnect` for `app.quotery.io`; nothing preconnects to `shots.external-service.dev`, so every load pays a cold DNS/TCP/TLS round-trip before the hero bytes arrive — directly against §8. Self-host the compressed `1600x900.webp` into the landing deployment or add an explicit preconnect for that exact origin.

### §9 — Use font-display: optional for nice-to-have fonts and font-display: fallback + metric-override APIs for body text to minimize CLS; never use font-display: block (or default) for body text, keeping text invisible and later shifting layout when the font arrives.

**Simple — right**
```css
@font-face {
  font-family: "Quotery Body";
  font-display: fallback;
  src: url("/fonts/quotery-body.woff2") format("woff2");
}
```

**Simple — wrong** — violates: "use font-display: block (or default) for body text"
```css
@font-face {
  font-family: "Quotery Body";
  src: url("/fonts/quotery-body.woff2") format("woff2");
}
```

Why it fails: omitting `font-display` defaults to `block` — the browser hides the text in an invisible outline for up to ~3s while the font loads, then swaps and shifts layout. Body text should use `fallback` so a rapid fallback renders within the first ~100ms.

**Complex — right**
The real brand `@font-face` (`landing_page/src/pages/BrandFontsPage.tsx:34-40`) omits `font-display`. Because Plus Jakarta Sans is the Quotery body face, add `fallback` plus metric overrides so the flash of inaccessible text is replaced by a metric-matched fallback with minimal shift:
```tsx
<style>{`
@font-face {
  font-family: "${font.family}";
  font-style: normal;
  font-weight: ${font.weight};
  font-display: fallback;
  size-adjust: 100%;
  ascent-override: 105%;
  descent-override: 21%;
  line-gap-override: 0%;
  src: url("${BRAND_FONT_DIR}${font.file}") format("truetype");
}`}</style>
```

**Complex — wrong**
```tsx
<style>{`
@font-face {
  font-family: "${font.family}";
  font-style: normal;
  font-weight: ${font.weight};
  src: url("${BRAND_FONT_DIR}${font.file}") format("truetype");
}`}</style>
```

Why it fails: this is the exact code shipped in `landing_page/src/pages/BrandFontsPage.tsx:34-40`. With no `font-display`, body text using Plus Jakarta Sans silently hangs invisible under the default `block` behavior while the (large) TTF loads, then swaps and re-shifts the section. Adding `font-display: fallback` and the metric overrides makes the swap use a pre-sized fallback, minimizing CLS per §9.

### §10 — Specify a closely-matching fallback font and tune size-adjust/ascent-override/descent-override so swap causes minimal shift; never rely on the default Times fallback, which poorly matches the web font and causes large layout shifts on swap.

**Simple — right**
```css
@font-face {
  font-family: "Quotery Body";
  font-display: swap;
  src: url("/fonts/quotery-body.woff2") format("woff2");
}
body {
  font-family: "Quotery Body", system-ui, sans-serif;
}
```

**Simple — wrong** — violates: "rely on the default Times fallback"
```css
body { font-family: "Quotery Body"; }
```

Why it fails: with no `font-family` fallback, the browser substitutes Times New Roman for body text — a very different glyph width — so every line wraps differently when the web font loads and the whole page visibly re-lays-out.

**Complex — right**
Pair the self-hosted brand face (`landing_page` uses Plus Jakarta Sans) with `system-ui`/`Arial` and tune metric overrides so the fallback box matches the web font:
```css
/* inside the generated @font-face — see BrandFontsPage.tsx:34 */
@font-face {
  font-family: "Plus Jakarta Sans";
  font-display: fallback;
  src: url("/brand/PlusJakartaSans-Regular.ttf") format("truetype");
  size-adjust: 101%;
  ascent-override: 100%;
  descent-override: 23%;
}

body {
  font-family: "Plus Jakarta Sans", system-ui, sans-serif;
  font-size: 1rem;
}
```

**Complex — wrong**
```css
:root { font-family: "Plus Jakarta Sans"; }
body { font-family: "Plus Jakarta Sans"; }
html.has-brand-js .ready { font-family: "Plus Jakarta Sans"; }
```

Why it fails: every rule names only the web font and nothing else, so until the WebFont delivers, the browser falls back to the default `Times New Roman`. When `PlusJakartaSans-Regular.ttf` swaps in, line wrapping, ascent, and descent all change at once → a large CLS event. §10 wants a deliberately-chosen, metric-tuned fallback (`system-ui`/`Arial` + overrides), not the browser default.

### §11 — Preload critical fonts with `<link rel="preload">` so they meet first paint and no layout shifting occurs; never load critical fonts lazily after first paint so text is laid out twice with the fallback then the web font.

**Simple — right**
```html
<link rel="preload" href="/fonts/quotery-body.woff2" as="font" type="font/woff2" crossorigin />
<style>@font-face { font-family: "Quotery Body"; src: url('/fonts/quotery-body.woff2'); font-display: swap; }</style>
```

**Simple — wrong** — violates: "load critical fonts lazily after first paint"
```html
<script>
  window.addEventListener("load", () => {
    const l = document.createElement("link")
    l.rel = "stylesheet"
    l.href = "/fonts/quotery-body.css"
    document.head.appendChild(l)
  })
</script>
```

Why it fails: the font is not requested until after `load` fires — first paint already happened with the fallback, so text is laid out twice and shifts when the font finally arrives. The `load` event also waits for all images, so the font may arrive well after first paint.

**Complex — right**
Because the brand `@font-face` is injected as an inline `<style>` (see `BrandFontsPage.tsx:31`), the browser discovers the `.ttf` only after React renders that style block — late. Add a `<link rel="preload">` for the relevant weight in the Vite `landing_page/index.html` head so the file meets first paint:
```html
<link rel="preload" href="/brand/PlusJakartaSans-Regular.ttf"
  as="font" type="font/truetype" crossorigin />
```

**Complex — wrong**
```tsx
const [fontsReady, setFontsReady] = useState(false)
useEffect(() => {
  void document.fonts.load("400 1rem 'Plus Jakarta Sans'").then(() => {
    setFontsReady(true)
  })
}, [])
return <body className={fontsReady ? "fonts-loaded" : ""}>{children}</body>
```

Why it fails: this waits for an *async JS* round-trip and only reveals the web font (and its fallback switch) after `document.fonts.ready` — meaning first paint already used the fallback and the swap happens visibly later. §11 wants the critical font fetched in the preload scanner (via `<link rel="preload">`), not discovered through a runtime JS hook after React mounts.
