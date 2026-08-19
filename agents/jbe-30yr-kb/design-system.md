# jbe-30yr knowledge base — design system
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Component extraction ladder (atomic to composite)
1. Compose UI bottom-up from atomic-primitive to molecule to organism: atoms are the smallest functional unit, molecules group atoms into a purpose, and organisms combine molecules into a coherent section.
2. Build the first concrete instance fully in context and only extract a reusable component after you have demonstrated actual repetition, not preemptively.
3. Extract only the shared layer from repeated instances, keeping instance-specific pieces (column definitions, data fetching, page layout) in separate files from the reusable presentation.
4. Treat each component as a single concept with a single responsibility so it stays reusable, testable, and consistent.
5. Iterate the abstraction ladder against real content: when a page fails, loop back and refine the molecules, organisms, and templates rather than designing atoms in isolation.

Detection:
```bash
# Find monolithic full-page components that jumped past the intermediate layer
grep -rE 'export function [A-Z][A-Za-z]*Page' src --include='*.tsx' -l | xargs -I{} sh -c 'echo "{} $(wc -l < {}) lines"'
# Find components that mix multiple unrelated concepts (loading + grouping + layout in one)
grep -rE 'isLoading|isGrouped|layout' src --include='*.tsx' | grep -E 'function |return \(' 
# Spot premature abstraction: a "reusable" component used in only one place
grep -rlE 'export (function|const) [A-Z]' src/components --include='*.tsx' | while read f; do n=$(grep -rl "\b$(basename "$f" .tsx)\b" src --include='*.tsx' | wc -l); [ "$n" -le 1 ] && echo "unchased: $f"; done
```

Examples: examples/design-system--component-extraction-ladder.md (§2 = Nth rule above)

## Radix wrapping + CVA (shadcn pattern)
1. Wrap unstyled Radix primitives for behavior and bring your own styling, since Radix ships without styles and works with any styling solution.
2. Control variant and size appearance through the component's props using CVA (variant | size), not through separate configuration files.
3. Compose complex composite components (Dialog, Combobox, Data Table) from smaller focused primitives in a nested part hierarchy rather than as a single flat element.
4. Copy the wrapped component source into your project (components/ui) so you and your team own and can modify it, rather than treating it as a pinned library dependency.
5. When wrapping Radix parts that accept asChild, spread all props onto the underlying DOM node and forward refs so Radix-injected props/event handlers and refs work.

Detection:
```bash
# Find Radix imports that are consumed raw without any wrapper/styling layer
grep -rE 'from "@radix-ui/react-(dialog|dropdown-menu|select|popover)"' src --include='*.tsx' | grep -v 'components/ui'
# Find wrappers that omit prop-spreading or ref-forwarding (hooks that break Radix wiring)
grep -rE 'function (Dialog|Button|Select)\(' src/components/ui --include='*.tsx' -rl | xargs grep -L 'forwardRef'
# Find composite components authored flat with no nested part hierarchy
grep -rE 'Dialog\s*\{' src --include='*.tsx' | grep -vE 'DialogTrigger|DialogContent|DialogTitle|DialogDescription'
```

Examples: examples/design-system--radix-wrapping-cva.md (§2 = Nth rule above)

## When to build vs repeat
1. Start from a headless/primitive foundation and build the bespoke logic on top, repeating the pattern per use case until repetition is actually demonstrated.
2. Extract a reusable component only when you find yourself using the same component in multiple places in the app.
3. Prefer utilities-in-HTML over component classes for routine styling, and only reach for extraction when a multi-property pattern genuinely repeats.
4. When you do build a composite, compose existing primitives and components (e.g. Spinner inside a Button) instead of re-implementing the primitive's behavior from scratch.

Detection:
```bash
# Find single-use "shared" components that have no second consumer
grep -rlE 'export (function|const) [A-Z][A-Za-z]*' src/components --include='*.tsx' | while read f; do c=$(basename "$f" .tsx); uses=$(grep -rn "\b$c\b" src --include='*.tsx' --include='*.ts' | grep -v "$f" | wc -l | tr -d ' '); [ "$uses" -eq 0 ] && echo "single-use component: $f"; done
# Find re-implemented primitive behavior: inline loading/status logic repeated across consumers
grep -rE 'isLoading \{|isSaving \{|Spinner|spinner' src --include='*.tsx' | grep -vE 'Button|Spinner.tsx'
# Find repeated multi-property class arrays that should be a @layer component/@utility
grep -rE 'className="[^"]*spinner|className="[^"]*mt-[^"]*pt-[^"]*' src --include='*.tsx' | sort | uniq -c | sort -rn | head
```

Examples: examples/design-system--build-vs-repeat (§2 = Nth rule above)

## Primitive vs composite components
1. Keep primitives low-level, unstyled, and single-purpose, then assemble composites from them.
2. Expose state and behavior through data attributes and enums rather than redundant boolean props, so one state marker drives styling.
3. Choose the smallest viable part granularity and compose parts via asChild so existing components gain behavior without duplication.
4. Provide granular access to each component part so consumers can wrap, restyle, and add their own props or refs.
5. Copy a primitive in and make it composable, adjusting its style to match your design system, when the primitive or composite you need does not yet exist.

Detection:
```bash
# Find booleans that should be a single variant/state enum (co-dependent flags in one component)
grep -rE 'data-.*=\{?[a-zA-Z]+ \?' src --include='*.tsx'
# Find primitives carrying product-specific styling (hex colors or layout hardcoded inside low-level parts)
grep -rE 'bg-\[#[0-9a-fA-F]{3,6}\]|className=.*drop-shadow|className=.*pt-[0-9]' src/components --include='*.tsx' | grep -iE 'primitive|atoms'
# Find bespoke non-composable UI where a Radix/shadcn primitive should exist
grep -rE 'onClick=\{.*aria-(expanded|controls)|role="(dialog|menu|combobox)"' src --include='*.tsx' | grep -vE '@radix-ui|components/ui'
```

Examples: examples/design-system--primitive-vs-composite (§2 = Nth rule above)

## Token governance (semantic over primitive)
1. Lay tokens in three layers — primitives (raw values), semantic (intent referencing primitives), and component (UI slots referencing semantic) — so a rebrand or theme change touches one definition, not every component.
2. Name semantic tokens by role (e.g. color.action.primary) to communicate intent, not by renaming a primitive.
3. Have component tokens reference semantic tokens, not primitives, as the final indirection that makes layered theming possible.
4. Expose tokens through CSS custom properties in a @theme inline block so component utilities resolve against var() and update automatically on theme flip.
5. Model surfaces as background/foreground token pairs so text and icon colors always contrast their surface.
6. Keep the semantic token count small — roughly 20 semantic tokens covering ~90% of the UI beats hundreds nobody uses consistently.
7. Implement dark mode by overriding the same tokens inside a .dark selector so no new utilities or per-component dark: variants are needed.

Detection:
```bash
# Find components referencing primitive values directly (bypassing semantic tokens)
grep -rnE 'blue-[0-9]{2,3}|gray-[0-9]{2,3}|#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})' src --include='*.tsx' --include='*.css'
# Find surface tokens with no -foreground pair
grep -rE '--[a-z-]+: hsl\(' src/{index,globals,theme}.css 2>/dev/null | grep -viE 'foreground'
# Find per-component dark: variants or hardcoded colors that bypass token override
grep -rE 'dark:[a-z]|dark:hover|dark:bg' src --include='*.tsx' | head
# Count semantic tokens (catches runaway token bloat beyond the ~20 rule)
grep -oE '\-\-[a-z][a-z0-9-]*\s*:' src/theme.css 2>/dev/null | sort -u | wc -l
```

Examples: examples/design-system--token-governance (§2 = Nth rule above)

## Cross-feature consistency
1. Force every feature to consume the shared semantic tokens and UI primitives so intent (primary action) resolves consistently instead of each feature hardcoding its own look.
2. Give all components a common, composable interface so APIs are predictable across features and teams.
3. Keep one concept per component with a single responsibility to promote cross-feature reusability and consistency.
4. Concentrate repeated component styling into @layer components / @utility so the visual language is defined once and reused consistently rather than re-typed per feature.

Detection:
```bash
# Find features importing raw utilities/colors instead of shared primitives/tokens
grep -rnE 'import .* from .\.\./\.\./components/ui|bg-blue-|text-gray-' src/features --include='*.tsx' | head
# Find features each declaring their own local styling duplicated across directories
grep -rE 'className="[^"]*"' src --include='*.tsx' -o | sed -E 's/.*className="//; s/"$//' | sort | uniq -c | sort -rn | head
# Find one component doing many jobs (a component used by varied features with divergent props)
grep -rnE '<[A-Z][a-zA-Z]*(Card|Table|Pills?) ' src --include='*.tsx' -o | sort | uniq -c | sort -rn | head
```

Examples: examples/design-system--cross-feature-consistency (§2 = Nth rule above)

## Prop-driven API design
1. Model appearance through typed variant/size props with preset options instead of configuration files.
2. Prefer a single enum/state prop over multiple co-dependent boolean props.
3. Design prop semantics to express intent (variant primary, size sm/md/lg) rather than raw primitive values.
4. Fully type the public API so invalid combinations are rejected at compile time and consumers get predictable behavior.
5. Uncontrolled by default where applicable, with the option to go controlled, so consumers supply state only when they need it.

Detection:
```bash
# Find props exposing raw primitive values (hex colors, hardcoded sizes) instead of intent variants
grep -rE '\?(color|size|background|bg)\s*:' src --include='*.tsx' | grep -E '#[0-9a-fA-F]|px-|rem|em\b'
# Find config-file-driven prop systems instead of variant/size props
grep -rE 'import.*config|require\(.*config|readFile\(.*\.(json|ts)' src/components --include='*.tsx'
# Find a web of co-dependent boolean props controlling one state
grep -A3 -E 'interface .+\{' src/components --include='*.tsx' | grep -B1 -A1 -iE 'is[A-Z].*: boolean' | head
# Find loosely-typed props that let invalid variant combinations compile
grep -rE '(variant|size)\??\??: (string|any|React\.ReactNode)' src/components --include='*.tsx'
```

Examples: examples/design-system--prop-driven-api-design (§2 = Nth rule above)

## Sources
https://atomicdesign.bradfrost.com/chapter-2/
https://ui.shadcn.com/docs/components/data-table
https://ui.shadcn.com/docs/components/button
https://ui.shadcn.com/docs/components/dialog
https://ui.shadcn.com/docs/components-json
https://ui.shadcn.com/docs/theming
https://ui.shadcn.com/docs
https://ui.shadcn.com/docs/installation
https://www.radix-ui.com/primitives/docs/overview/introduction
https://www.radix-ui.com/primitives/docs/guides/composition
https://www.radix-ui.com/primitives/docs/guides/styling
https://tailwindcss.com/docs/adding-custom-styles
https://colorarchive.org/guides/color-token-naming-guide/
