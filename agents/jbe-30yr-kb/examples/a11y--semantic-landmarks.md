# jbe-30yr examples — a11y.md § semantic-landmarks

Source section: `## Semantic structure & landmark regions`. Rules §1–§7. Real-project anchors are from `/Users/diogo/github-archive/repos/dhdtech/quotery.io/landing_page`.

### §1 — Render one `<main>` landmark per page and put every perceivable content block inside a landmark (banner, navigation, main, complementary, contentinfo)

**Simple — right**
```html
<body>
  <header>Brand</header>
  <nav>Links</nav>
  <main>Primary content of the page</main>
  <footer>Copyright</footer>
</body>
```
**Simple — wrong** — violates: "put every perceivable content block inside a landmark"
```html
<body>
  <div class="topbar">Brand</div>
  <div class="menu">Link one · Link two</div>
  <div class="content">Primary content of the page</div>
  <div class="bottom">Copyright</div>
</body>
```
Why it fails: every block is a plain `<div>` and there is no `<main>` at all. A screen-reader user tabbing through the page gets no landmark to jump to; the primary content region cannot be reached with a "jump to main" command, so the reader is forced to tab node by node through the whole document. The whole-sheet `<header>/<nav>/<footer>` are expected but `<main>` is the required single landmark for the primary content.

**Complex — right**
```tsx
// landing_page/src/shared/layout/SiteLayout.tsx:36 — the app shell renders exactly one <main> per page.
export function SiteLayout() {
  const { t } = useTranslation();
  const location = useLocation();
  const isVideoPage = location.pathname.startsWith("/videos/");
  useEffect(() => {
    window.scrollTo({ top: 0, behavior: "instant" as ScrollBehavior });
  }, [location.pathname]);
  return (
    <div className="flex min-h-screen flex-col">
      <LocaleSync />
      <a href="#main-content" className="sr-only focus:not-sr-only ...">
        {t("common:skipToMainContent")}
      </a>
      <SalesContactBar />
      <Header />
      <div className="pt-[100px] print:pt-0">
        <main id="main-content" className="flex-1" tabIndex={-1}>
          <BreadcrumbNav />
          <Outlet />
        </main>
      </div>
      <CookieConsentBanner />
      {!isVideoPage && <Footer />}
    </div>
  );
}
```
**Complex — wrong**
```tsx
export function SiteLayout() {
  return (
    <div className="flex min-h-screen flex-col">
      <Header />
      {/* No <main>; the routed page is dropped into a bare div */}
      <div id="content" className="flex-1">
        <Outlet />
      </div>
      <Footer />
    </div>
  );
}
```
Why it fails: the routed page content lands inside a `<div>` with no `<main>` landmark and no `id="main-content"`. Screen-reader users cannot "jump to main", and the skip link would have nowhere to point. Unlike `SiteLayout.tsx:36`, the primary content is not exposed as the main landmark, forcing tab-by-tab traversal and breaking the very pattern the app deliberately sets up.

### §2 — Use the native landmark elements and their implicit roles; never add a redundant ARIA role that restates the native role

**Simple — right**
```html
<nav>Site menu</nav>
<main>Page body</main>
<aside>Related links</aside>
```
**Simple — wrong** — violates: "never add a redundant ARIA role that restates the native role"
```html
<nav role="navigation">Site menu</nav>
<main role="main">Page body</main>
<footer role="contentinfo">Copyright</footer>
```
Why it fails: `nav`, `main`, and `footer` already map to the `navigation`, `main`, and `contentinfo` roles implicitly. Adding `role="navigation"`/`role="main"`/`role="contentinfo"` restates the native role — it changes nothing (the AT already names the region) and only adds noise that can bug-test poorly and drifts out of sync if the element changes later.

**Complex — right**
```tsx
// landing_page/src/shared/layout/Header.tsx:56 (<header>) and :68 (<nav>) rely on implicit roles; Footer.tsx:14 (<footer>) too.
<header className={cn("fixed inset-x-0 top-9 z-40 ...", scrolled && "border-b ...")}>
  <Container className="flex h-16 items-center justify-between">
    <Link to="/" aria-label={t("nav:homeAriaLabel")}><Logo className="text-white" /></Link>
    <nav className="hidden items-center gap-7 md:flex" aria-label={t("nav:primaryNav")}>
      {NAV.map((item) => (
        <NavLink key={item.to} to={item.to} className={({ isActive }) => cn("text-sm font-medium", isActive ? "text-white" : "text-[var(--color-text-secondary)] hover:text-white")}>
          {t(item.labelKey)}
        </NavLink>
      ))}
    </nav>
  </Container>
</header>
```
**Complex — wrong**
```tsx
<header role="banner" className="fixed inset-x-0 top-9 z-40">
  <nav role="navigation" aria-label={t("nav:primaryNav")}>
    {NAV.map((item) => <NavLink key={item.to} to={item.to}>{t(item.labelKey)}</NavLink>)}
  </nav>
</header>
```
Why it fails: `role="banner"` restates the implicit `banner` role of a body-level `<header>`, and `role="navigation"` restates the implicit `navigation` role of `<nav>` — exactly the redundant roles the section forbids (and the `grep 'role="(banner|navigation|main|regfree|contentinfo)"'` detection in a11y.md flags). `Header.tsx:56/:68` and `Footer.tsx:14` are correct because they rely on the native roles and add no redundant ARIA.

### §3 — Keep banner, main, complementary, and contentinfo top-level; don't nest header/footer landmarks inside article, aside, main, nav, or section

**Simple — right**
```html
<header>Global banner</header>
<main>
  <article>
    <header>Article title block</header>   <!-- scoped, not a landmark -->
    <p>Body text.</p>
  </article>
</main>
<footer>Global footer</footer>
```
**Simple — wrong** — violates: "do not nest header/footer landmarks inside article, aside, main, nav, or section"
```html
<body>
  <div>
    <header>Global banner</header>        <!-- wrapped in a div -> still a banner? unreliable -->
  </div>
  <section>
    <header>Structured section header</header>
  </section>
</body>
```
Why it fails: a `<header>` nested inside a `<section>` (or `<article>/<aside>/<main>/<nav>`) loses the page `banner` role and becomes a non-landmark scoped header — screen readers stop treating it as the page banner, so the reader loses the "skip to banner / return to banner" jump target even though the element is named `header`. Only a `<header>` whose nearest sectioning root is the body behaves as the banner.

**Complex — right**
```tsx
// Structure from landing_page: SiteLayout.tsx puts <Header/> (banner) and <Footer/>,:14 as body-level siblings of <main id="main-content">:36.
return (
  <div className="flex min-h-screen flex-col">
    <Header />                     {/* body-level <header> == banner */}
    <div className="pt-[100px] print:pt-0">
      <main id="main-content" className="flex-1" tabIndex={-1}>
        <BreadcrumbNav />
        <Outlet />                 {/* routed page renders its own <article>/<aside> inside main */}
      </main>
    </div>
    <CookieConsentBanner />
    {!isVideoPage && <Footer />}   {/* body-level <footer> == contentinfo */}
  </div>
);
```
**Complex — wrong**
```tsx
return (
  <div className="flex min-h-screen flex-col">
    <section className="flex-1">
      <header className="text-lg font-semibold">Page hero</header>  {/* header nested in <section> */}
      <Outlet />
    </section>
  </div>
);
```
Why it fails: the `<header>` is nested inside a `<section>`, so it drops the `banner` role and becomes a non-landmark scoped header — exactly the forbidden pattern. `SiteLayout.tsx:36` keeps `<main>` as a top-level sibling of `<Header/>` and `<Footer/>` precisely so banner/main/contentinfo stay top-level landmarks; this variant buries the header inside a section and breaks the landmark map.

### §4 — When a landmark type appears more than once (e.g. two navigations), label each uniquely; never include the role name in the label

**Simple — right**
```html
<nav aria-labelledby="primary-nav-heading">…</nav>
<h2 id="primary-nav-heading" class="sr-only">Primary menu</h2>
<nav aria-label="Breadcrumb">…</nav>
```
**Simple — wrong** — violates: "never include the role name in the label"
```html
<nav aria-label="Main Navigation">…</nav>
<nav aria-label="Breadcrumb Navigation">…</nav>
```
Why it fails: `aria-label="Main Navigation"` contains the word "navigation", which is the role name. The AT reads the name plus the role, announcing "Main Navigation, navigation" — the duplicate role name is redundant, verbose, and makes the two navigations harder to distinguish by ear/braille than a terse name ("Main menu" / "Breadcrumb").

**Complex — right**
```tsx
// landing_page Header.tsx:68 labels the primary nav with a terse, non-role-name label...
<nav className="hidden items-center gap-7 md:flex" aria-label={t("nav:primaryNav")}>
  {NAV.map((item) => (<NavLink key={item.to} to={item.to}>{t(item.labelKey)}</NavLink>))}
</nav>
// ...and BreadcrumbNav.tsx:135 gives the second (page) navigation its own distinct label.
const isLast = idx === segments.length - 1;
return (
  <nav aria-label={t("common:breadcrumb")} className="sticky top-[100px] z-30">
    <ol className="flex items-center gap-1.5 py-2.5 text-sm">{/* breadcrumb segments */}</ol>
  </nav>
);
```
**Complex — wrong**
```tsx
// Two navigations on one page, both labeled with the role name baked in.
<nav aria-label={t("nav:sitenavigation")}>{NAV.map((item) => (<NavLink key={item.to} to={item.to}>{t(item.labelKey)}</NavLink>))}</nav>
<nav aria-label={t("common:breadcrumbnavigation")}><BreadcrumbItems /></nav>
```
Why it fails: both `aria-label`s are localized strings that end in "navigation", the role name. Screen readers announce "Site navigation, navigation" and "Breadcrumb navigation, navigation" — the same defect the detection grep `aria-label="(Site Navigation|Navigation|Main|Banner)"` is built to catch. `Header.tsx:68` (`nav:primaryNav`) and `BreadcrumbNav.tsx:135` (`common:breadcrumb`) keep the labels terse and role-free, so a reader hears "Primary menu, navigation" and "Breadcrumb, navigation" and can distinguish the two regions by name alone.

### §5 — Give every `<section>` an accessible name whenever you rely on it mapping to the `region` landmark

**Simple — right**
```html
<section aria-labelledby="pricing">
  <h2 id="pricing">Pricing plans</h2>
</section>
```
**Simple — wrong** — violates: "unnamed sections fail to expose the region role"
```html
<section>
  <h2>Pricing plans</h2>
  <p>Three tiers…</p>
</section>
```
Why it fails: the `<section>` has no accessible name (no `aria-labelledby`, `aria-label`, or `title`), so it does **not** expose the `region` role in the accessibility tree. AT users therefore cannot navigate to "Pricing plans" as a landmark region — the `<h2>` is readable but the section is invisible as a jump destination. The heading alone does not name the section; it must be referenced via `aria-labelledby`.

**Complex — right**
```tsx
// Give each route's section a name via aria-labelledby on the section, referencing the heading inside it.
<section aria-labelledby="quote-creator" className="py-16">
  <h2 id="quote-creator" className="text-3xl font-semibold">{t("home:quoteCreatorTitle")}</h2>
  <p className="mt-4 text-white/60">{t("home:quoteCreatorBody")}</p>
</section>
```
**Complex — wrong**
```tsx
// landing_page has many content <section>s that carry only styling classNames and no accessible name.
// e.g. AboutPage.tsx / SmsConsentPage.tsx: <section className="mt-8">, <section className="py-16">…
<section className="py-16">
  <h2 className="text-3xl font-semibold">{t("home:quoteCreatorTitle")}</h2>
  <p className="mt-4 text-white/60">{t("home:quoteCreatorBody")}</p>
</section>
```
Why it fails: the `<section>` carries only `className="py-16"` — no `aria-labelledby`, `aria-label`, or `title` — so it fails to expose the `region` role and disappears as a landmark from the accessibility tree. The detection grep `grep -rEn '<section[^>]*>' | grep -vE 'aria-labelledby|aria-label|title='` flags exactly these styling-only sections (AboutPage.tsx:41, SmsConsentPage.tsx:40, etc.). The correct variant names the section by referencing its own `<h2>` with `aria-labelledby`, making it reachable as a "Pricing / Copy section" region.

### §6 — Use the `search` landmark (or `<search>` element) for search functionality instead of a generic `form` landmark

**Simple — right**
```html
<search aria-label="Site search">
  <label for="q">Search</label>
  <input id="q" type="search" name="q" />
  <button type="submit">Go</button>
</search>
```
**Simple — wrong** — violates: "use the search landmark instead of a generic form landmark"
```html
<form role="search" aria-label="Site search">
  <label for="q">Search</label>
  <input id="q" type="search" name="q" />
  <button type="submit">Go</button>
</form>
```
Why it fails: `role="search"` on a `<form>` gives screen readers an explicit "search" landmark to jump to — but the native, less-error-prone form is the `<search>` element, and `role="search"` on a plain form claims a landmark the element would otherwise not expose. The section's rule wants the semantic `search` landmark, not a manually-`role`-decorated generic form; using `<search>` keeps the same announced landmark with no hand-maintained ARIA.

**Complex — right**
```tsx
// React 19 + Tailwind 4: the <search> landmark is the semantic home for the header search form.
export function SiteSearch() {
  const { t } = useTranslation();
  const [q, setQ] = useState("");
  return (
    <search aria-label={t("search:label")} className="relative w-full max-w-xs">
      <label htmlFor="site-search" className="sr-only">{t("search:label")}</label>
      <input
        id="site-search"
        type="search"
        value={q}
        onChange={(e) => setQ(e.target.value)}
        className="h-10 w-full rounded-lg border border-[var(--color-border)] bg-transparent px-3 text-sm text-white"
      />
      <button type="submit" className="absolute right-2 top-1/2 -translate-y-1/2 text-white/60">
        <SearchIcon className="h-4 w-4" />
      </button>
    </search>
  );
}
```
**Complex — wrong**
```tsx
// A plain <form role="search"> still works, but it is the manual-ARIA version the section steers away from.
export function SiteSearch() {
  const { t } = useTranslation();
  return (
    <form role="search" aria-label={t("search:label")} className="relative w-full max-w-xs">
      <label htmlFor="site-search" className="sr-only">{t("search:label")}</label>
      <input id="site-search" type="search" className="h-10 w-full rounded-lg border ..." />
      <button type="submit" className="absolute right-2 top-1/2 -translate-y-1/2 text-white/60">
        <SearchIcon className="h-4 w-4" />
      </button>
    </form>
  );
}
```
Why it fails: it announces as a "search" region, but via hand-added `role="search"` on a generic `<form>` instead of the native `<search>` element. That is the pattern the section rule explicitly deprecates (see the detection note "skip adding role=form/role=region wrappers that add no navigation benefit"). The `<search>` landmark gives the same announced "search" jump target with zero manually-maintained ARIA, which is the recommended form for a React 19 app.

### §7 — Do not wrap modal dialog content in a landmark region; the dialog is already isolated by the modal interaction model

**Simple — right**
```html
<div role="dialog" aria-modal="true" aria-labelledby="confirm-title">
  <h2 id="confirm-title">Are you sure?</h2>
  <button>Cancel</button>
  <button>Confirm</button>
</div>
```
**Simple — wrong** — violates: "a role=region wrapper adds no navigation benefit"
```html
<div role="dialog" aria-modal="true" aria-labelledby="confirm-title">
  <section role="region" aria-label="Confirmation">
    <h2 id="confirm-title">Are you sure?</h2>
    <button>Cancel</button>
    <button>Confirm</button>
  </section>
</div>
```
Why it fails: the dialog is already isolated by the modal interaction model (background is inert, focus is trapped), so a `role="region"` wrapper inside it adds a navigable landmark that does nothing for navigation — the reader is already confined to the dialog. It only creates a redundant extra "Confirmation, region" stop when the dialog itself is the destination. The region wrapper adds no navigation benefit, which is exactly what the rule forbids.

**Complex — right**
```tsx
// Radix Dialog already manages aria-modal + focus trap + focus return; don't add a region wrapper inside it.
// Modeled on ui/src/shared/ui/dialog.tsx.
<Dialog.Root open={open} onOpenChange={setOpen}>
  <Dialog.Portal>
    <Dialog.Overlay className="fixed inset-0 z-50 bg-black/50" />
    <Dialog.Content className="fixed left-1/2 top-1/2 z-50 w-full max-w-md -translate-x-1/2 -translate-y-1/2 rounded-xl bg-white p-6">
      <Dialog.Title className="text-lg font-semibold">{t("confirm:title")}</Dialog.Title>
      {/* No <section role="region"> wrapper — the dialog is already isolated. */}
      <p className="mt-2 text-sm text-gray-600">{t("confirm:body")}</p>
      <div className="mt-6 flex justify-end gap-2">
        <Dialog.Close asChild><Button variant="outline">{t("common:cancel")}</Button></Dialog.Close>
        <Button onClick={onConfirm}>{t("common:confirm")}</Button>
      </div>
    </Dialog.Content>
  </Dialog.Portal>
</Dialog.Root>
```
**Complex — wrong**
```tsx
<Dialog.Root open={open} onOpenChange={setOpen}>
  <Dialog.Portal>
    <Dialog.Overlay className="fixed inset-0 z-50 bg-black/50" />
    <Dialog.Content className="fixed left-1/2 top-1/2 z-50 w-full max-w-md -translate-x-1/2 -translate-y-1/2 rounded-xl bg-white p-6">
      {/* Landmark wrapper around modal content — forbidden: the dialog is already isolated. */}
      <section role="region" aria-label={t("confirm:regionLabel")}>
        <Dialog.Title className="text-lg font-semibold">{t("confirm:title")}</Dialog.Title>
        <p className="mt-2 text-sm text-gray-600">{t("confirm:body")}</p>
        <div className="mt-6 flex justify-end gap-2">
          <Dialog.Close asChild><Button variant="outline">{t("common:cancel")}</Button></Dialog.Close>
          <Button onClick={onConfirm}>{t("common:confirm")}</Button>
        </div>
      </section>
    </Dialog.Content>
  </Dialog.Portal>
</Dialog.Root>
```
Why it fails: wrapping the dialog content in `<section role="region">` introduces an extra "Confirmation, region" landmark inside a region that is already focus-isolated and fully traversable on its own. Since the modal already isolates the interaction, the region wrapper adds no navigation benefit and merely forces an extra stop for AT users — precisely what the rule says to avoid. `Dialog.Content` on its own (Radix) already carries `role="dialog"` + `aria-modal`, so the region is pure redundant noise.
