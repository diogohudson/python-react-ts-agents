# jbe-30yr knowledge base — styling ux
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Motion (framer-motion) & prefers-reduced-motion

1. Wrap the animation tree in `<MotionConfig reducedMotion="user">` to automatically disable transform and layout animations while retaining opacity and background-color for users who have opted into reduced motion.
2. Use the `useReducedMotion()` hook to obtain a `true`/`false` boolean and branch your animate targets, replacing transform-based variants (e.g. `x: 0`) with opacity-only variants when it returns `true` rather than applying the same transform to every user.
3. Read the reduced-motion preference via `matchMedia('(prefers-reduced-motion: reduce)')` — parentheses included in the query string — and attach a `change` listener so preference changes take effect without a reload; do not only check once at load.
4. Remove non-essential motion when reduced motion is set: parallax scrolling, animated gradients, background videos, reveal animations, flashing ads, and autoplaying video.
5. Keep functional feedback motion (e.g. a product animating into a cart) under reduced motion, because it signals the action was received and is being processed; do not disable every animation indiscriminately.
6. For CSS-only fallbacks, gate animation CSS behind the no-preference media query via `<link media="(prefers-reduced-motion: no-preference)">` so reduced-motion users never load decorative animation stylesheets.
7. For a site-wide reduced-motion override, collapse `animation-duration` and `animation-delay` to `1ms` and `-1ms` with `iteration-count: 1` instead of `animation: none`, so `animationend` events still fire and dependent logic keeps working.
8. Disable parallax by conditionally passing a zero `y` on the transformed MotionValue (`style={{ y: shouldReduceMotion ? 0 : y }}`) rather than leaving the scroll-linked transform applied.

Detection:
```bash
grep -rE "useTransform|<motion|\b(motion\.(div|section|span|img))" --include="*.tsx" --include="*.ts" .
grep -rE "prefers-reduced-motion" --include="*.css" --include="*.ts" --include="*.tsx" .
grep -rn "useReducedMotion\|MotionConfig" --include="*.tsx" .
grep -rE "animation:\s*none|animation:none" --include="*.css" .
```

Examples: examples/styling-ux--motion-reduced-motion.md (§N = Nth rule above)

## Visual hierarchy & polish

1. Reference a dedicated design-token hierarchy so emphasis is expressed through semantic tokens (unless the effort is not warranted) and keep one obvious primary action per view, rather than scattering one-off hex colors and inline font-size values across the codebase.
2. Provide a visible focus indicator for keyboard users via `:focus-visible`, showing it only when the interaction benefits from it rather than on every interaction.
3. Never hide the focus outline with `outline: none` on `:focus`; pair `:focus` with a `:focus-visible`-aware rule so keyboard navigation keeps a visible ring.
4. Apply a focus indicator to controls expected to reveal a keyboard on mobile (e.g. text inputs) regardless of input device, matching `:focus-visible` heuristics over `:focus`.
5. Test focus styles across browsers, devices, and input methods, because `:focus` and `:focus-visible` behaviour differs between Safari on macOS and other engines.
6. Express polish as finite motion: replace transform animation on large elements with opacity-only transitions when the target is a big UI surface.

Detection:
```bash
grep -rE "outline:\s*none" --include="*.css" . | grep -E ":focus"
grep -rE ":focus\b" --include="*.css" --include="*.tsx" .
grep -rE "#[0-9a-fA-F]{3,6}\b|font-size:\s*[0-9]+px" --include="*.css" --include="*.tsx" .
grep -rE "focus-visible" --include="*.css" .
```

Examples: examples/styling-ux--visual-hierarchy-polish.md (§N = Nth rule above)

## CSS modules / plain CSS escape hatch when Tailwind is not enough

1. When a utility cannot express a value like `top: 117px`, use Tailwind arbitrary value brackets — e.g. `top-[117px]` — instead of abandoning the layer.
2. For CSS properties Tailwind has no utility for, use arbitrary property brackets such as `[mask-type: luminance]` rather than escaping to a stylesheet.
3. Write genuinely custom CSS in `@layer base` or `@layer components`, so utilities can still override component classes in later layers.
4. Use `@layer components` for classes like `.card` or `.btn` that you still want to override with utilities, since Tailwind is designed to handle the bulk of styling and these classes are needed less often than you think.
5. Reference Tailwind theme tokens in custom CSS by CSS variables (`var(--color-white)`, `var(--radius-lg)`) defined in `@theme`, rather than hard-coding raw values.
6. When scoping is genuinely needed beyond utilities, use a CSS Module, where class and animation names are scoped locally by default to avoid collisions.
7. Keep CSS Modules as a targeted escape hatch (e.g. for CSS keyframed reuse or complex selectors) rather than the default; CSS Modules compile to ICSS and export local-to-global name mappings.

Detection:
```bash
find . -name "*.module.css" | head -50
grep -rn "top-\[[0-9]*px\]\|\[\*:\s*" --include="*.tsx" --include="*.ts" .
grep -rE "@layer|\.card\s*\{|\.btn\s*\{" --include="*.css" .
grep -rE "var\(--color-|var\(--radius-|@theme" --include="*.css" .
```

Examples: examples/styling-ux--css-modules-escape-hatch.md (§N = Nth rule above)

## UX feedback states (toast / error / skeleton)

1. Drive loading/error/success rendering off the query status and check in the canonical order: `isPending` first, then `isError`, then assume data is defined when `isSuccess`, rather than guarding on ad-hoc booleans or checking `isError` before `isPending`.
2. Render a skeleton/shimmer as a placeholder while `isPending` so layout dimensions are reserved and perceived load time is shorter than a spinner.
3. Show distinguishable loading vs refetching states by reading both `status` and `fetchStatus`, since a success query can still be fetching during a background refetch.
4. Emit error and status messages through an ARIA live region or `role="alert"` so screen readers announce them without requiring focus.
5. Identify input errors in text with a live region so users can discover what is wrong and correct it, meeting WCAG error-identification requirements.
6. Render error messages with `role="alert"` for assertive announcements on user-initiated failures, and a politer live region for non-interactive status updates.

Detection:
```bash
grep -rE "isPending|isError|isSuccess|fetchStatus" --include="*.tsx" --include="*.ts" .
grep -rE "role=\"alert\"|aria-live" --include="*.tsx" .
grep -rE "Skeleton|<Skeleton|shimmer|animate-pulse" --include="*.tsx" .
grep -rE "toast|<div>|showError|setError" --include="*.tsx" .
```

Examples: examples/styling-ux--ux-feedback-states.md (§N = Nth rule above)

## Non-Tailwind token governance (CSS custom properties)

1. Declare global design tokens once on the `:root` pseudo-class and reference them via `var()` everywhere, giving one canonical source for project-wide changes.
2. Scope tokens to a component/host by declaring them in that ruleset (e.g. `.container { --main-bg-color: teal; }`) when a token should not leak document-wide.
3. Register strongly-typed tokens with the `@property` at-rule (`syntax`, `inherits`, `initial-value`) so only valid values substitute and invalid ones fall back to a guaranteed value.
4. Set `inherits: false` via `@property` when a token must not inherit from a parent scope, so children use `initial-value` instead of the parent's value.
5. Provide fallbacks through `var()`'s second argument (`color: var(--text-color, #222)`) and nest fallbacks for robustness when a token may be undefined.
6. Remember `var()` cannot be used in media queries, container queries, property names, or selectors, so define breakpoint-scale tokens in CSS, not via `var()` substitution.
7. Treat token names as case-sensitive (`--my-color` and `--My-color` are distinct) and adopt one naming convention so tokens are unambiguous.

Detection:
```bash
grep -rE "--[a-zA-Z-]+:\s*[^;]+;" --include="*.css" . | grep -v ":root"
grep -rE "var\(--" --include="*.css" --include="*.tsx" . | grep -v ","
grep -rE "@property" --include="*.css" .
grep -rE "var\(--[a-zA-Z-]+\)\s*[;}]" --include="*.css" .
```

Examples: examples/styling-ux--non-tailwind-token-governance.md (§N = Nth rule above)

## Sources
https://motion.dev/docs/react-accessibility
https://motion.dev/docs/react-use-reduced-motion
https://web.dev/articles/prefers-reduced-motion
https://www.w3.org/WAI/WCAG22/Techniques/css/C39
https://web.dev/articles/style-focus
https://tailwindcss.com/docs/adding-custom-styles
https://github.com/css-modules/css-modules
https://tanstack.com/query/v5/docs/framework/react/guides/queries
https://www.w3.org/WAI/WCAG22/Techniques/aria/ARIA19
https://developer.chrome.com/docs/lighthouse/pwa/pwa-page-transitions
https://developer.mozilla.org/en-US/docs/Web/CSS/Using_CSS_custom_properties
https://developer.mozilla.org/en-US/docs/Web/CSS/Guides/Properties_and_values_API/Registering_properties
