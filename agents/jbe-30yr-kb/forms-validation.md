# jbe-30yr knowledge base — forms validation (react hook form + zod)
Part of the jbe-30yr agent. Read IN FULL at every dispatch, together with the other KB files. Rules are mandatory unless the project's own conventions override them.

## Controlled vs uncontrolled inputs (register vs Controller)
1. Use `register()` with native inputs and let React Hook Form manage them uncontrolled unless the input is an external controlled component (React-Select, AntD, MUI); the library "embraces uncontrolled components and native inputs". Do not wrap every input in a Controller when a native input's ref and native behavior suffice.
2. Wrap only external controlled components in `Controller` and pass the render-prop form `({ field }) => <MySelect {...field} />` that spreads `field` onto the input.
3. Give `Controller` a concrete `defaultValue` via `useForm` defaultValues or the field-level prop; never pass `undefined` — a `field.value` that is `undefined` on first render makes the input start uncontrolled and triggers React's "changing uncontrolled to controlled" warning.
4. When a component does not forward the ref the standard way (e.g. it exposes `inputRef`/`innerRef`), destructure the register result (`const { ref, ...rest } = register('name')`) and pass each property manually; do not assume every third-party input forwards ref and do not spread `register()` outright when it does not.
5. To drive a field's value from outside the form, use the `useForm` `values` option instead of reaching for `Controller`.

Detection:
```bash
grep -rn "Controller" src --include='*.tsx' --include='*.ts' | grep -v "zodResolver"
rg -n "field\.value === undefined|value={undefined}|changing uncontrolled" src
rg -n "const \{[^}]*field[^}]*\} = register\(" src --include='*.tsx'
rg -rn "Controller" src -l | xargs rg -n "register\(" | head -50
```

Examples: examples/forms-validation--controlled-vs-uncontrolled.md (§1 = Controller everywhere)

## Schema-driven typing with zod 4 (z.infer)
1. Derive form TypeScript types straight from the zod schema with `z.infer<typeof Schema>` so the schema is the single source of truth; do not hand-declare form types that can drift out of sync with validation.
2. When a schema transforms input, use `z.input<typeof Schema>` for the raw form values and `z.infer<typeof Schema>` (the output) after `parse`, because inference differs across `.transform()`.
3. Wire zod into the form with the zodResolver in `useForm({ resolver: zodResolver(schema) })` so validation and types stay driven by one schema; do not duplicate inline register rules alongside a zod schema.
4. Match the zod primitive to the field's stored type (`z.string` for text, `z.number`/`z.coerce.number` for numeric inputs) rather than using coercion loosely where the input differs from the output.
5. Use `getDefault()` (or schema defaults) as the `useForm` defaultValues source so defaults are defined once in the schema, not duplicated in the component.
6. Let TypeScript infer the `useForm` generic from the resolver; annotate `type FormValues = z.infer<typeof schema>` and pass it explicitly when the resolver does not flow the type through a wrapper. Never hardcode form values as `any` or a loose object.

Detection:
```bash
rg -n "useForm<any>|useForm<Record<string|FormValues = \{|interface FormValues" src --include='*.tsx'
rg -n "defaultValues" src --include='*.tsx' | xargs -I{} sh -c 'echo {}' | wc -l 2>/dev/null
rg -rn "getDefault\(\)" src --include='*.ts'
rg -n "\.transform\(" src --include='*.ts' -l | xargs rg -n "z\.infer|z\.input" 2>/dev/null
npx tsc --noEmit 2>&1 | grep -i "any\|explicit"
```

Examples: examples/forms-validation--zod-schema-typing.md (§1 = schema as single source of truth)

## Error-per-field mapping and rendering
1. Read per-field errors from `formState.errors.<fieldName>` and render or focus based on that exact path; do not show a single top-level "form invalid" message that hides which field actually failed.
2. Set the validation `mode` in `useForm` (onChange/onBlur/onSubmit/onTouched/all, default onSubmit) to choose when field errors appear; do not ignore mode so errors only surface on submit even for inline fields that should validate on blur/change.
3. Call `setError(name, { message })` in the catch of an async submit to place server-side failures onto the field and flip `formState.isSubmitSuccessful` back to false; do not let a rejected async onSubmit be silently swallowed.
4. Handle error focus manually via the field ref (`register`'s ref / `Controller`'s `field.ref`) when focusing the first invalid input is required; do not assume RHF focuses invalid fields for you.

Detection:
```bash
rg -n "errors\.[A-Za-z]+|\{[^}]*isValid[^}]*\}" src --include='*.tsx' -l | xargs rg -Ln "formState"
rg -n "setError\(" src --include='*.tsx'
rg -n "isSubmitSuccessful|isSubmitting" src --include='*.tsx'
rg -n "\.focus\(\)|focus\(" src --include='*.tsx' -l | head
```

Examples: examples/forms-validation--error-per-field.md (§2 = validation mode onSubmit-only)

## Dirty / touched / form-state semantics
1. Track per-field change with `formState.dirtyFields` and per-field interaction with `formState.touchedFields`, updating UI affordances from these derived maps; do not derive "edited" or "touched" from raw value equality or local component state that ignores RHF's state.
2. Use `formState.isDirty` / `isSubmitting` / `isValid` to drive button disabled states, reading them destructured as `const { isDirty } = formState` within the component scope; do not read formState inside a callback that closes over a stale snapshot so buttons and flags rerender late.
3. Let validation rules (required, min, max, minLength, maxLength, pattern) run against the form's mode and never block typing; keep them as rules, not native HTML restrictions.
4. Keep field names stable across renders; changing a name mid-lifecycle re-registers the field and resets its state, so never generate a new input name each render.

Detection:
```bash
rg -n "dirtyFields|touchedFields|isDirty|isValid" src --include='*.tsx'
rg -n "name=\{.*[+].*\}.*register|name={`|name={\$\{" src --include='*.tsx'
rg -n "formState\." src --include='*.tsx' | xargs rg -n "=> formState|() => formState" 2>/dev/null | head
npx tsc --noEmit 2>&1 | grep -i "FormState\|dirtyFields" | head
```

Examples: examples/forms-validation--dirty-touched-state.md (§2 = reading formState in a stale callback)

## Dynamic fields with useFieldArray
1. Key each rendered dynamic row by `field.id` (the auto-generated id), not by index, so append/prepend/remove/swap reorder safely on re-render.
2. Pass complete objects to `append`/`prepend`/`insert` — supply all defaultValues for a row; `append({})` is invalid and starts a partially-registered row.
3. Model dynamic rows as an array of objects (`test: [{ value: 'a' }]`) and set `keyName` to a value other than the default `'id'` when your data already carries an id field, to avoid it being overwritten.
4. Avoid `shouldUnregister` across useFieldArray fields (it breaks newly added rows) and avoid stacking mutations (e.g. `append` then immediate `remove(0)`) in one handler.
5. Keep one `useFieldArray` per name; never mount two instances with the same field-array name.

Detection:
```bash
rg -n "useFieldArray" src --include='*.tsx' -l | xargs rg -n "key=\{index\}|key=\{i\}|key=\{\s*index"
rg -rn "append\(\{\}\)|prepend\(\{\}\)|insert\(" src --include='*.tsx'
rg -n "keyName" src --include='*.tsx'
rg -n "shouldUnregister" src --include='*.tsx' -l | xargs rg -n "useFieldArray"
rg -n "useFieldArray\(" src --include='*.tsx' -o | sort | uniq -d
```

Examples: examples/forms-validation--field-array.md (§1 = index as React key)

## Async & cross-field validation
1. Validate whole-object invariants (like password === confirm) in zod with `.refine` on the object schema, pinning the error to a field via `{ path: ['confirm'] }`; do not encode cross-field checks as per-field rules that cannot see other fields' values.
2. Use zod `.superRefine((val, ctx) => ctx.addIssue(...))` when a field must yield multiple issues or specific error codes.
3. Explicitly declare when a refinement runs with the `when` parameter so the cross-field check only executes when its dependent fields have individually validated; do not let it silently skip or run on unrelated non-continuable issues.
4. Work async by making the onSubmit handler async and awaiting server work inside it; fetch validation-dependent data in effects or the submit handler, not inside synchronous per-field rules.
5. Pass `handleSubmit(onValid, onInvalid)` so an invalid submit routes to the error handler and validated data routes to the success handler.

Detection:
```bash
rg -n "\.refine\(|\.superRefine\(" src --include='*.ts' --include='*.tsx'
rg -n "handleSubmit\(" src --include='*.tsx' -l | xargs rg -Ln "handleSubmit\([^,)]*," 2>/dev/null
rg -n "async.*validate|validate\s*[:=].*fetch|await fetch.*validate" src --include='*.tsx'
rg -n "ctx\.addIssue" src --include='*.ts'
```

Examples: examples/forms-validation--async-cross-field-validation.md (§4 = network I/O inside a sync validate function)

## Form re-render performance (watch vs useWatch)
1. Subscribe to field values inside the component that needs them with `useWatch`, which isolates re-renders to that hook's component instead of the form root; do not call `watch()` at the form root and let every input change re-render the whole form tree.
2. Use `useWatch` only where render output needs live values; read non-rendering values with `getValues` to avoid re-renders entirely.
3. Merge `useWatch()` with `getValues()` in a small hook when you need the freshest value and must avoid the execution-order gap around `setValue`.
4. Isolate expensive per-field computations (including field-array logic) into a dedicated child component that subscribes via `useWatch`.
5. Destructure only the formState slices each component actually renders so RHF and React limit which subscribers re-render; do not destructure the entire formState object in components that need one slice.

Detection:
```bash
rg -rn "\bwatch\(\)" src --include='*.tsx' | grep -v "fields"
rg -n "useWatch" src --include='*.tsx' -l | wc -l
rg -n "const \{[^}]*\} = formState" src --include='*.tsx' | grep -c "formState"
rg -n "watch\(\)" src --include='*.tsx' -l | xargs rg -n "map\(|filter\(|reduce\(" | head
```

Examples: examples/forms-validation--render-performance.md (§1 = watch() at form root)

## Sources
https://react-hook-form.com/docs/useform
https://react-hook-form.com/docs/useform/register
https://react-hook-form.com/docs/useform/handlesubmit
https://react-hook-form.com/docs/usecontroller/controller
https://react-hook-form.com/docs/usefieldarray
https://react-hook-form.com/docs/usewatch
https://zod.dev/basics
https://zod.dev/api
