# jbe-30yr knowledge base — Tailwind CSS 4 — Frontend knowledge base
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Tailwind 4 vs. alternatives & positioning
1. Prefer Tailwind 4 over hand-written CSS for teams needing fast iteration, a single source of truth for tokens, and consistent design-system scaling.
2. Treat Tailwind's styling-with-utility-classes page as the canonical rationale for utility-first over semantic component CSS.
3. Use theme value utilities (bg-blue-500, text-xl, shadow-md) for everything that maps to a theme variable, reserving arbitrary values for true one-offs.
4. Combine Tailwind 4 with class-variance-authority (CVA) and tailwind-merge, which Tailwind-adjacent tooling is built to interoperate with.
5. Prefer Tailwind's @utility API over raw custom CSS classes when you need a genuinely new, variant-composable utility.
6. Choose Tailwind and CSS Modules / scoped styles only when you explicitly want encapsulation that v4's @reference pattern supports.
7. Run npx @tailwindcss/upgrade (Node 20+) in a dedicated branch when migrating v3→v4 rather than hand-editing config.

Detection:
```bash
grep -rE 'bg-\[#[0-9a-fA-F]+\]|text-\[#|border-\[#' src/ --include=*.tsx --include=*.jsx --include=*.css
grep -rn 'tailwind.config.js' . --include=*.js --include=*.ts --include=*.css -l
grep -rE 'classNames?="[^"]*\$\{|`[^`]*\$\{' src/ --include=*.tsx --include=*.jsx
grep -rE '@layer components' src/ --include=*.css
```

Examples: examples/tailwind--tailwind-vs-alternatives.md (§1 = Nth rule above)

## CSS-first @theme configuration (tokens, inline, static, @source, @custom-variant, @utility)
1. Define all design tokens in CSS via @theme, which both generates utilities and emits CSS variables, replacing tailwind.config.js.
2. Place @theme directives top-level in your stylesheet (never nested under a selector or media query).
3. Use @theme inline when a theme variable references another theme variable so the value inlines instead of resolving late.
4. Use @theme static to always emit CSS variables, even unused ones (e.g. for library exports).
5. Register additional scanned paths with @source for files Tailwind ignores by default (e.g. node_modules UI libs, separate view dirs).
6. Force-specific class generation with @source inline("...") when classes come from data not visible in scanned text.
7. Declare custom dark-mode or theme selectors with @custom-variant (e.g. @custom-variant dark (&:where(.dark, .dark *))).
8. Define genuinely new, variant-composable utilities with @utility instead of plain CSS classes.

Detection:
```bash
grep -rEl 'tailwind\.config\.(js|ts|cjs|mjs)' src/ --include=*.css && grep -rE 'theme\.' . --include=*.js --include=*.ts
grep -rE '@theme[^ ]' src/ --include=*.css | grep -vE '^\s*@theme\s*\{' 
grep -rE 'var\(--[a-z-]+\)' src/ --include=*.css | grep -vE '@theme'
grep -rE '@tailwind\s+(base|components|utilities)' src/ --include=*.css
```

Examples: examples/tailwind--css-first-theme-config.md (§1 = Nth rule above)

## Design tokens & the --spacing scale
1. Drive spacing and sizing utilities (p-*, m-*, w-*, gap-*, max-h-*) from the --spacing variable, which defaults to 0.25rem and multiplies by integers.
2. Customize the whole spacing scale once by overriding --spacing in @theme, not by adding arbitrary spacing values everywhere.
3. Add a new design token (color, font, radius, shadow, etc.) via the matching --*- namespace in @theme so utilities generate automatically.
4. Reference tokens in custom CSS via theme variables (var(--color-...), --spacing(4), var(--radius-lg)) rather than re-declaring values.
5. Use the derived pair-var pattern (e.g. --text-2xl--line-height) when you need the paired line-height of a text token.
6. Read design tokens in JavaScript via getComputedStyle(document.documentElement).getPropertyValue(...) instead of re-declaring them in JS.
7. Wipe an entire namespace (e.g. --color-*: initial) when you want to fully replace defaults, or --*: initial to disable all defaults.

Detection:
```bash
grep -rE '(p|m|w|h|gap|max-h|min-h|max-w|min-w)-\[[0-9]+px' src/ --include=*.tsx --include=*.jsx
grep -rE '\-\-spacing-[a-z]+:' src/ --include=*.css
grep -rE ':root\s*\{' src/ --include=*.css; grep -rE '\-\-custom-|#[0-9a-fA-F]{3,6}(;|\s)' src/ --include=*.css
grep -rn "theme(" src/ --include=*.tsx --include=*.jsx --include=*.css
```

Examples: examples/tailwind--design-tokens-spacing-scale.md (§1 = Nth rule above)

## cn() = twMerge(clsx()) and CVA variants/slots/compound
1. Export a cn() helper in lib/utils that wraps twMerge(clsx(...)) and use it for every conditional className, including forwarded props.
2. Let later classes win in conflicts when merging — twMerge keeps the last conflicting utility and drops the earlier one.
3. Use clsx for conditional class construction (truthy-object keys, arrays, strings) and let twMerge resolve Tailwind conflicts via cn().
4. Model variants in CVA via cva(base, { variants, compoundVariants, defaultVariants }) so UI state maps to predetermined class sets.
5. Apply compoundVariants to add classes only when every listed variant condition matches; list multiple accepted values as arrays inside one entry.
6. Set sane defaultVariants and allow null to make a variant output no classes when the default must be removed.
7. For multi-part components (card header/body/footer), split styling across named slots (defineVariant / slot recipes) so each sub-element stays composable.
8. Prefer the newer cva package and config API (defineConfig with hooks.onComplete for twMerge) for new projects over the legacy class-variance-authority compose flow.

Detection:
```bash
grep -rE 'className=\{`[^`]*\$\{'\''?' src/ --include=*.tsx --include=*.jsx
grep -rE 'className=\{`[^`]*\$\{' src/ --include=*.tsx --include=*.jsx
grep -rE "\$\{bg-|\$\{text-|\$\{p-|\$\{m-" src/ --include=*.tsx --include=*.jsx
grep -rn 'from "class-variance-authority"\|from "cva"' src/ --include=*.tsx --include=*.ts
grep -rn 'twMerge\|clsx\|cn(' src/ --include=*.tsx --include=*.ts | head
```

Examples: examples/tailwind--cn-twmerge-cva-variants.md (§1 = Nth rule above)

## Component extraction & reuse (shadcn pattern)
1. Encapsulate repeated markup by extracting a React/Vue/Svelte component or template partial — the documented best strategy for reusing styles across files.
2. Only don't extract when the duplication is a loop (class list written once in source) or localized enough for multi-cursor editing.
3. Follow the shadcn pattern of installing components as copy-pasted source in your project (via the shadcn CLI), not as a runtime dependency.
4. Author semantic theme tokens (background/foreground/primary/… ) in @theme inline and reference them as utilities like bg-primary text-primary-foreground.
5. Keep the .dark token overrides and @custom-variant dark in your CSS so dark:* uses your token sets, matching the shadcn theming scaffold.
6. Centralize paths in components.json (utils, components, ui, lib, hooks aliases) and use them consistently so the shadcn CLI rewrites imports correctly.
7. Build reusable component classes in @layer components only when utilities must still override them; otherwise use plain Tailwind utilities inline.

Detection:
```bash
grep -rE 'bg-\[#[0-9a-fA-F]+\]|hsl\(|#[0-9a-fA-F]{3,6}' src/ --include=*.tsx --include=*.jsx | grep -vE '\-\-'
grep -rn 'components.json' . -l; grep -rE '"(ui|components|lib|utils|hooks)"\s*:' components.json
grep -rE 'className="[^"]*\b(bg-red|text-blue|border-gray)-' src/components --include=*.tsx
grep -rE '@apply' src/ --include=*.css
```

Examples: examples/tailwind--component-extraction-reuse.md (§1 = Nth rule above)

## Responsive & container queries
1. Write unprefixed utilities for mobile and add sm:/md:/lg:/xl:/2xl: prefixes for larger viewports (mobile-first).
2. Use max-* variants (max-md, max-lg) to target below a breakpoint, or stack md:max-xl: to hit an exact range.
3. Define responsive behavior with @container on a parent and @sm:/@md:/@lg: on children to size to the container, not the viewport.
4. Name nested containers with @container/{name} and target them with @sm/{name}: to style against a distant container.
5. Use @container-size for block-size-dependent units like cqb, falling back to @container (inline-size) for cqw/cqi.
6. Use @min-[475px]: / @max-[960px]: arbitrary container queries for one-off sizes not in the default container scale.
7. Keep breakpoint and container values in rem so generated media/container queries sort consistently.

Detection:
```bash
grep -rE '(sm|md|lg|xl|2xl):[a-z-]+' src/ --include=*.tsx --include=*.jsx | grep -vE '^[^:]+:' | grep -iE '\bsm:' 
grep -rE '(sm|md):' src/ --include=*.tsx --include=*.jsx
grep -rE '@container([a-z]|-|\{)' src/ --include=*.css --include=*.tsx
grep -rE '\b(cqb|cqh|cqw|cqi)-' src/ --include=*.tsx --include=*.jsx --include=*.css
grep -rE '(px|em)\s*$|breakpoint' src/ --language=Css
```

Examples: examples/tailwind--responsive-container-queries.md (§1 = Nth rule above)

## Dynamic/conditional classes — the static scanner
1. Always write complete class names in source so the build-time scanner can detect them; never interpolate fragments like bg-${color}.
2. Map runtime values to complete class-name strings (a colorVariants object) and select the whole string conditionally.
3. Assume Tailwind reads your files as plain text at build time (it does not parse/execute your code).
4. Register any real class source Tailwind ignores — .gitignore'd files, node_modules, binary/lockfile exclusions — via @source.
5. Emit exhaustive class lists (e.g. all theme shades) with @source inline("...") or brace/range syntax when classes are data-driven.
6. Write conditional prefixes by selecting among predefined complete class strings, not by appending a suffix to a base string.

Detection:
```bash
grep -rE '\$\{[a-zA-Z]*\}-|\-\$\{[a-zA-Z]*\}' src/ --include=*.tsx --include=*.jsx
grep -rE 'className=["`][^"`]*\$\{' src/ --include=*.tsx --include=*.jsx
grep -rE '(text|bg|border|p|m|rounded)-?\{\{' src/ --include=*.tsx --include=*.jsx
grep -rE '\b(text|bg|p|m|w|h)\$\{' src/ --include=*.tsx --include=*.jsx
```

Examples: examples/tailwind--dynamic-conditional-classes.md (§1 = Nth rule above)

## Anti-patterns & v4.x version facts
1. Prefer theme/utility classes over arbitrary hex values; reserve bg-[#...] for one-off values genuinely outside the theme.
2. Avoid @apply in bundled/scoped stylesheets without @reference; use @reference to expose theme and utilities without duplicating CSS.
3. Prefer styling via markup utility classes and reserve @apply for overriding third-party library styles that must keep theme tokens.
4. Replace inline style={{}} with Tailwind utilities or a theme token unless a runtime-computed value genuinely requires it.
5. Replace magic-number utilities with the theme-derived scale (e.g. p-4 instead of p-[16px]) whenever the value is on-scale.
6. Know v4 renamed utilities: shadow→shadow-sm, shadow-sm→shadow-xs, rounded→rounded-sm, rounded-sm→rounded-xs, outline-none→outline-hidden, ring→ring-3.
7. Know v4 made Tailwind core-plugin directives v3-removed (@tailwind base/components/utilities → @import "tailwindcss";) and the important modifier moves to the end (bg-red-500!).
8. Target v4.3 docs as current; the PostCSS/Vite/CLI tools moved to @tailwindcss/postcss, @tailwindcss/vite, @tailwindcss/cli packages.

Detection:
```bash
grep -rE 'bg-\[#[0-9a-fA-F]+\]|text-\[#[0-9a-fA-F]+\]' src/ --include=*.tsx --include=*.jsx
grep -rE '@apply' src/ --include=*.css
grep -rE 'style=\{\{' src/ --include=*.tsx --include=*.jsx
grep -rE '\b(shadow|rounded|outline-none|ring)(\s|\-|")|!\w|shadow-(sm|xs)|rounded-(sm|xs)' src/ --include=*.tsx --include=*.jsx --include=*.css
grep -rE '@tailwind\s+(base|components|utilities)' src/ --include=*.css
grep -rE 'autoprefixer|postcss-import|"tailwindcss/(postcss|vite|cli)"' . --include=*.js --include=*.json -l
```

Examples: examples/tailwind--anti-patterns-version-facts.md (§1 = Nth rule above)

## Sources
https://tailwindcss.com/docs/theme
https://tailwindcss.com/docs/functions-and-directives
https://tailwindcss.com/docs/dark-mode
https://tailwindcss.com/docs/detecting-classes-in-source-files
https://tailwindcss.com/docs/responsive-design
https://tailwindcss.com/docs/adding-custom-styles
https://tailwindcss.com/docs/styling-with-utility-classes
https://tailwindcss.com/docs/upgrade-guide
https://tailwindcss.com/docs/installation/using-vite
https://tailwindcss.com/blog/tailwindcss-v4
https://ui.shadcn.com/docs/theming
https://ui.shadcn.com/docs/components-json
https://github.com/dcastil/tailwind-merge
https://github.com/lukeed/clsx
https://cva.style/getting-started/variants
https://cva.style/docs/api-reference
https://cva.style/beta/getting-started/whats-new
https://github.com/heinvoo/cva
