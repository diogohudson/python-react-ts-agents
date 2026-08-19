# jbe-30yr knowledge base — TypeScript
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Type vs Interface

1. Declare object shapes you own or expose publicly with the `interface` keyword, because interfaces produce terser error messages than type aliases for structural mismatches.
2. Use `interface` whenever you need declaration merging — an open shape another file can augment — since interfaces are open and mergeable, while type aliases are closed.
3. Use type aliases (not interfaces) for unions, intersections, primitives, tuples, and mapped types; interfaces cannot express non-object-shape types like `type Status = 'draft' | 'sent'`.
4. Extend object types that cross alias/interface boundaries with `&` intersections on type aliases and `extends` on interfaces, matching the keyword to the kind you are extending.
5. Treat `type` and `interface` as structurally interchangeable, because TypeScript is structural and a value typed with one can be assigned to the other.
6. Default to `interface` for object types you fully control and never merge, and reach for `type` only for constructs interfaces cannot express.

Detection:
```bash
grep -rE '\btype\s+[A-Z][A-Za-z]+\s*=\s*\{\s*[A-Za-z].*\}\s*$' --include='*.ts' --include='*.tsx' src/
grep -rE '\btype\s+[A-Za-z]+\s*=.*(\||&|\bstring\[\]|\bMap<|\bArray<).*\;' --include='*.ts' --include='*.tsx' src/
grep -rnE 'interface\s+[A-Za-z]+\s*(|\{\s*$|ext)' --include='*.ts' --include='*.tsx' src/ | head -n 40
npx tsc --noEmit --allowDeclareExtJS 2>/dev/null || npx tsc --noEmit
```

Examples: examples/typescript--type-vs-interface.md (§1, §5 = Nth rule above)

## Advanced Generics: Constraints, infer, Mapped & Conditional Types

1. Constrain generic type parameters with `function f<T extends { length: number }>(a: T, b: T)` so you keep the concrete inferred type instead of widening to `any[]`.
2. Let TypeScript infer type arguments automatically for generic function calls rather than spelling them explicitly, since inference from arguments usually produces the correct result.
3. Declare only the type parameters that relate two or more input values; a type parameter used in only one position adds noise without tying inputs to outputs.
4. Extract nested types with `infer` in a conditional type — `type Flatten<T> = T extends Array<infer Item> ? Item : T` — instead of hand-indexing with long conditional chains.
5. Use `infer` to pull the return type of a function type — `type GetReturn<T> = T extends (...args: never[]) => infer R ? R : never` — rather than hard-coding the extracted type.
6. Build mapped types with `{ [K in keyof T]: T[K] }` to transform every property of an existing type (e.g. readonly or partial) instead of hand-writing a parallel shape that drifts.
7. Compose conditional types rather than writing overloads, and keep union distribution active unless you deliberately suppress it with `[T] extends [U]`.
8. Prefer built-in utility types (ReturnType, Awaited, Partial, Required, Exclude) over hand-rolling equivalent conditional types.

Detection:
```bash
grep -rnE 'extends\s+any\[\]|[A-Za-z]+<[^>]*>[^;=]*\binfer\b' --include='*.ts' --include='*.tsx' src/
grep -rE '\b(Await<|[A-Z][A-Za-z]*<)' --include='*.ts' --include='*.tsx' src/ | grep -vE 'ReturnType<|Awaited<|Partial<|Required<|Exclude<'
grep -rnE '\bm[a-z]+\.[a-z]+<[A-Z][A-Za-z]*,\s*[A-Z]' --include='*.ts' --include='*.tsx' src/ | grep -vE '<[A-Za-z]+>' | head
npx tsc --noEmit
```

Examples: examples/typescript--advanced-generics.md (§4, §6 = Nth rule above)

## Discriminated Unions, Narrowing & satisfies

1. Model variant data as a discriminated union where each member carries a shared literal discriminant property (e.g. `kind: 'circle' | 'square'`) instead of a wide `string` field.
2. Narrow discriminated unions by checking the discriminant with a `switch` or `if` on the literal tag so each branch is typed, rather than casting with `as`.
3. Add an exhaustiveness check in the `default` branch — `const _exhaustive: never = shape;` — to fail when a new union member is added.
4. Write user-defined type guards with a type predicate return type — `function isFish(x: Fish | Bird): x is Fish` — instead of returning a plain `boolean`.
5. Narrow plain unions with `typeof`, `in`, `instanceof`, equality, and truthiness checks rather than casting with `as`.
6. Prefilter arrays with a `filter` callback typed as a type guard so the resulting array is narrowed to the predicate type.
7. Use `satisfies` to validate an object literal against a type while preserving its literal inferred types, instead of an annotation that widens them.

Detection:
```bash
grep -rnE '\bas\s+(HTMLCanvasElement|[A-Z][A-Za-z]+)' --include='*.ts' --include='*.tsx' src/
grep -rnE '\.filter\(\([a-z]+\)\s*=>' --include='*.ts' --include='*.tsx' src/ | grep -v 'satisfies'
grep -rnE 'default:|_exhaustive|: never\s*=' --include='*.ts' --include='*.tsx' src/
grep -rnE 'satisfies\s+[A-Z][A-Za-z]*' --include='*.ts' --include='*.tsx' src/
npx tsc --noEmit
```

Examples: examples/typescript--discriminated-unions-and-narrowing.md (§3, §7 = Nth rule above)

## Data-Layer Typing & Type Inference from Runtime Schemas

1. Define runtime data contracts with a Zod schema and derive their TypeScript types with `type T = z.infer<typeof schema>` so the schema is the single source of truth.
2. Use `z.input<typeof s>` for the accepted input type and `z.output<typeof s>` for the validated output type, which differ when the schema uses `.transform()`.
3. Derive response and request types from the schema instance by referring back to `typeof schema`, never the reverse.
4. Extract a function's return shape with `ReturnType<typeof fn>` or `typeof` on an identifier to avoid duplicating the shape as a literal type.
5. Apply `typeof` / `ReturnType` / `keyof` only to identifiers or type aliases, never to arbitrary expressions.

Detection:
```bash
grep -rn 'z\.object\|z\.infer\|z\.input\|z\.output' --include='*.ts' --include='*.tsx' src/
grep -rEn 'interface\s+[A-Za-z]+\s*\{' --include='*.ts' --include='*.tsx' src/ | grep -iE 'payload|response|request|dto'
grep -rnE 'ReturnType<\s*typeof|typeof\s+[a-z][a-zA-Z]*' --include='*.ts' --include='*.tsx' src/
grep -rnE ':\s*typeof\s*[A-Za-z]+\(' --include='*.ts' --include='*.tsx' src/
```

Examples: examples/typescript--data-layer-typing.md (§1, §4 = Nth rule above)

## any, non-null !, and `as` Anti-patterns

1. Enable `noImplicitAny` so the compiler flags any place it would silently infer `any`, and treat it as an error so `any` cannot propagate.
2. Replace casual `any` with `unknown` (or a concrete type) and narrow to it before use, keeping type checking on the value.
3. Use the non-null assertion `!` only when you have proof the value cannot be null or undefined at runtime.
4. Prefer control-flow narrowing or `satisfies` to a type assertion `as` whenever the value's shape is known, since asserts add no runtime check.
5. Only assert to a more specific or less specific version of a type; impossible coercions like `'hello' as number` or `expr as any as T` are a design smell.

Detection:
```bash
grep -rnE ':\s*any\b|\Bas\s*any\b|as\s*any\s+as' --include='*.ts' --include='*.tsx' src/
grep -rnE '\.!\s*(\.[a-z]|\(|;|,|\)|\s*$)' --include='*.ts' --include='*.tsx' src/
grep -rnE '\bas\s+(number|string|boolean)' --include='*.ts' --include='*.tsx' src/
npx tsc --noEmit
```

Examples: examples/typescript--any-and-assertion-anti-patterns.md (§2, §5 = Nth rule above)

## React 19 + TypeScript: Props, Refs & Generic Components

1. Accept a ref as a plain prop in a function component (React 19) typed as `React.Ref<HTMLInputElement>` or `React.RefObject<HTMLInputElement>`, destructuring it directly — no `forwardRef` needed.
2. Type a wrapper around a DOM element with `ComponentPropsWithRef<'input'>` so props include the `ref` prop and spread cleanly.
3. Create DOM-element refs with `useRef<HTMLInputElement>(null)` and null-check `.current` (e.g. `inputRef.current?.focus()`) before use, since it is typed `T | null`.
4. Pass a concrete initial value (e.g. `useRef(0)`) for refs that hold data, so `.current` is typed non-nullable instead of `T | null`.
5. Type component props as `React.ComponentProps<typeof SomeComponent>` or `React.ComponentProps<'button'>` when composing or wrapping an existing component to stay in sync with it.
6. Use the non-deprecated `RefObject<T>` type instead of `MutableRefObject<T>` for ref instances.

Detection:
```bash
grep -rnE 'forwardRef|ForwardRefExoticComponent|MutableRefObject' --include='*.tsx' --include='*.ts' src/
grep -rnE 'useRef<[A-Za-z]+>\(null\)[^)]*\.current\.' --include='*.tsx' src/
grep -rnE 'useRef\(\s*0\s*\)|useRef\([a-z]+\)' --include='*.tsx' src/
grep -rnE 'ComponentProps|ComponentPropsWithRef|React\.Ref<' --include='*.tsx' src/
```

Examples: examples/typescript--react-and-typescript.md (§3, §5 = Nth rule above)

## Strict Vite tsconfig (noUncheckedIndexedAccess, exactOptionalPropertyTypes, verbatimModuleSyntax, moduleResolution bundler)

1. Set `strict: true` for all Vite app configs so the entire strict family (strictNullChecks, noImplicitAny, strictFunctionTypes, ...) is on by default.
2. Enable `moduleResolution: 'bundler'` with `module: 'esnext'` for Vite so imports resolve with bundler semantics for TS/TSX extensions.
3. Turn on `noEmit: true` in the app tsconfig because Vite only transpiles and type checking is a separate `tsc` step.
4. Enable `noUncheckedIndexedAccess: true` so array and index-signature reads include `undefined`, forcing you to handle possible absence.
5. Enable `exactOptionalPropertyTypes: true` so optional props reject explicit `undefined` and are truly optional.
6. Enable `verbatimModuleSyntax: true` and use `import type` for types-only imports so syntax is preserved for isolated modules and tree-shaking.
7. Keep `skipLibCheck: true` and `noEmit: true`, and run `tsc --noEmit` (or `tsc -b`) as a separate build/CI step alongside the Vite build.

Detection:
```bash
npx tsc --showConfig 2>/dev/null | grep -E '"(strict|noEmit|moduleResolution|noUncheckedIndexedAccess|exactOptionalPropertyTypes|verbatimModuleSyntax|skipLibCheck)"' | sort -u
grep -rnE '"strict"\s*:\s*false' tsconfig*.json
grep -rnE 'from\s+["\x27][^"\x27]*["\x27]' --include='*.ts' --include='*.tsx' src/ | grep -E '^(.*)(Props|Types|type|interface)'
grep -rnE '\bimport\s*\{[^}]*\}[^;]*from' --include='*.ts' src/ | grep -vE 'import\s+type'
```

Examples: examples/typescript--strict-vite-tsconfig.md (§4, §6 = Nth rule above)

## TypeScript 6 vs 7 (native 'Corsa')

1. Treat TypeScript 6.0 as the last release on the JavaScript-based compiler and a bridge to the native rewrite, not as new feature territory.
2. Expect `strict` to be enabled by default in TypeScript 6.0 — a project with an untouched tsconfig may surface many new errors on upgrade.
3. Know that TypeScript 7.0 is the native (Go) compiler, codenamed 'Corsa', shipping as `@typescript/native-preview` with the `tsgo` command.
4. Treat 6.0 as the deprecation point for behaviors and flags that TypeScript 7.0 will remove or enforce.

Detection:
```bash
npm ls typescript @typescript/native-preview 2>/dev/null
grep -nE '"typescript"|native-preview' package.json
npx tsc --version
grep -rnE '"strict"\s*:\s*false' tsconfig*.json
```

Examples: examples/typescript--typescript-6-vs-7.md (§2, §3 = Nth rule above)

## Sources

https://www.typescriptlang.org/play/typescript/language-extensions/types-vs-interfaces.ts.html
https://www.typescriptlang.org/docs/handbook/2/narrowing.html
https://www.typescriptlang.org/docs/handbook/2/functions.html
https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
https://www.typescriptlang.org/tsconfig
https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
https://devblogs.microsoft.com/typescript/progress-on-typescript-7-december-2025/
https://react.dev/reference/react/useRef
https://react-typescript-cheatsheet.netlify.app/docs/reference/ref/
https://vite.dev/guide/features.html
https://raw.githubusercontent.com/vitejs/vite/main/packages/create-vite/template-react-ts/tsconfig.app.json
https://zod.dev/basics
https://react-typescript-cheatsheet.netlify.app/docs/reference/componentprops/
https://www.hotmolts.com/post/typescript-60-defaults-to-strict-mode-and-sets-the-2b6faf0b-2b4f-4cbc-a6f5-5846ab6d59a5
