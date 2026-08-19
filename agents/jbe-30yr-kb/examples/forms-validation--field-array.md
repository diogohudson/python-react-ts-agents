# jbe-30yr examples — forms-validation.md § field-array

## Field references

- `useFieldArray({ control, name, keyName })` — react-hook-form dynamic-row hook
- Real project usage: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/hooks/use-invoice-form.ts`
- Real project render: `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/components/InvoiceForm.tsx`
- `InvoiceLineItemValues` / `EMPTY_LINE_ITEM` — `/Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/hooks/use-invoice-form.ts:19,37-41`

---

### §1 — Key each rendered dynamic row by `field.id`, not by index
Key each rendered dynamic row by `field.id` (the auto-generated id), not by index, so append/prepend/remove/swap reorder safely on re-render.

**Simple — right**
```tsx
const { fields, remove } = useFieldArray({ control, name: "items" })
return (
  <>
    {fields.map((field) => (
      <div key={field.id}>
        <input {...register(`items.${field.index}.name`)} />
      </div>
    ))}
  </>
)
```
**Simple — wrong** — violates: "key each rendered dynamic row by field.id (the auto-generated id), not by index"
```tsx
const { fields } = useFieldArray({ control, name: "items" })
return (
  <>
    {fields.map((field, index) => (
      <div key={index}>        {/* index as key */}
        <input {...register(`items.${index}.name`)} />
      </div>
    ))}
  </>
)
```
Why it fails: Under an array-index key React reuses the DOM node for the wrong row when an item is removed from the middle or `swap`ped — the input on screen then displays stale values or the wrong row's focused state. `field.id` is stable per logical row across append/prepend/remove/swap, so it keeps each row's DOM and focus intact. §1 wants `key={field.id}` because index is not a stable identity after reorder.

**Complex — right** — the invoice line-item renderer keys each row by `item.id`
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/components/InvoiceForm.tsx:204-205
// lineItemFields.map((item, index) => ...) then:
<div key={item.id} className="grid gap-2 items-start" style={{ gridTemplateColumns: "1fr 80px 140px 32px" }}>
  <Input {...form.register(`items.${index}.description`)} />
  <Input type="number" min="1" {...form.register(`items.${index}.quantity`)} />
  <Controller
    control={form.control}
    name={`items.${index}.unit_price`}
    render={({ field }) => <CurrencyInput value={field.value} onChange={field.onChange} />}
  />
  <Button
    type="button" variant="ghost" size="icon"
    disabled={lineItemFields.length <= 1}
    onClick={() => removeLineItem(index)}
  >
    <Trash2 className="h-3.5 w-3.5" />
  </Button>
</div>
```
**Complex — wrong**
```tsx
{/* /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/components/InvoiceForm.tsx:205 */
// hypothetical — key by index instead of item.id
{lineItemFields.map((item, index) => (
  <div key={index} className="grid gap-2 items-start">
    <Input {...form.register(`items.${index}.description`)} />
    <Input type="number" min="1" {...form.register(`items.${index}.quantity`)} />
    ...unit_price Controller...
    <Button type="button" onClick={() => removeLineItem(index)}><Trash2 /></Button>
  </div>
))}
```
Why it fails: In this grid of three inputs per row, removing line item index 1 (of 2) makes row 1 and row 2 share index-space; with `key={index}` React reuses row 2's DOM for the (now row-1) item, and because each input is also `register`ed by `items.${index}`, the visible description/qty/price can show the wrong record or lose a gutter Control's draft value. `key={item.id}` (the stable auto-id) is exactly what the real file uses at InvoiceForm.tsx:205 — the render and the `items.${index}` registration names are both index-driven, so only the stable composite key protects DOM identity during remove/swap.

---

### §2 — Pass complete objects to `append`/`prepend`/`insert`
Pass complete objects to `append`/`prepend`/`insert` — supply all defaultValues for a row; `append({})` is invalid and starts a partially-registered row.

**Simple — right**
```tsx
const { append } = useFieldArray({ control, name: "items" })
append({ name: "", qty: 1, price: 0 }) // every field the row needs
```
**Simple — wrong** — violates: "append({}) is invalid and starts a partially-registered row"
```tsx
const { append } = useFieldArray({ control, name: "items" })
append({}) // no fields — the new row registers nothing
```
Why it fails: `append({})` pushes a row with no registered fields, so `getValues("items")` returns `[{}, ...]` and any submit that expects `item.name`/`item.price` reads `undefined` — the row is created but partially registered, and per-field rules never run on it. §2 requires the row seed to carry every field's default so registration completes on first render.

**Complex — right** — the invoice hook appends a fully-seeded line item
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/hooks/use-invoice-form.ts:37-41,152
export const EMPTY_LINE_ITEM: InvoiceLineItemValues = {
  description: "",
  quantity: "1",
  unit_price: "0.00",
}
// ...
const addLineItem = () => append({ ...EMPTY_LINE_ITEM })
```
**Complex — wrong**
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/hooks/use-invoice-form.ts:152 (hypothetical)
const addLineItem = () => append({})  // no quantity/unit_price defaults
```
Why it fails: The invoice schema at use-invoice-form.ts:66-72 keeps line items schema-permissive, so an empty row passes the zod layer — but `submit()` at use-invoice-form.ts:161-167 filters items to `item.description.trim() && Number(item.quantity) > 0`. An `append({})` row yields `description: undefined` and `quantity: undefined`, silently filtered out, and worse can leave `Number(undefined)` as `NaN` in a paylod if not trimmed. The real hook models `EMPTY_LINE_ITEM` with `quantity: "1"` and `unit_price: "0.00"` precisely so each appended row is fully registered and numeric-safe; dropping to `append({})` reintroduces the partially-registered row §2 forbids.

---

### §3 — Model rows as an array of objects and set `keyName` when data carries an id
Model dynamic rows as an array of objects (`test: [{ value: 'a' }]`) and set `keyName` to a value other than the default `'id'` when your data already carries an id field, to avoid it being overwritten.

**Simple — right**
```tsx
// data already has an `id` on each row — tell RHF to keep it
const { fields } = useFieldArray({
  control,
  name: "items",
  keyName: "rowKey",        // RHF writes its own id here instead of clobbering `id`
})
...
{fields.map((f) => <div key={f.rowKey}>{f.id} (business id preserved)</div>)}
```
**Simple — wrong** — violates: "set keyName to a value other than the default 'id' when your data already carries an id field"
```tsx
useFieldArray({ control, name: "items" }) // default keyName = "id"
// rows already have ids like "LINE-1": RHF overwrites item.id with its own uuid
```
Why it fails: The default `keyName` is `'id'`; field-array values come from a server that owns an `id`, RHF overwrites that business `id` with its own generated uuid on every mutation, so downstream code keying on `item.id` (e.g. diffing, delete-by-id) sees forged ids. §3 wants `keyName: "rowKey"` (or similar) that reserves the real `id` for business data and gives the row a separate composite key for rendering.

**Complex — right** — the invoice rows carry no business id, so the default `id` is safe
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/hooks/use-invoice-form.ts:108-111
// rows are plain line items (description/quantity/unit_price) with NO id —
// the default keyName "id" is fine, no keyName needed:
const { fields: lineItemFields, append, remove, replace } = useFieldArray({
  control: form.control,
  name: "items",
})
```
**Complex — wrong**
```tsx
// If the API later returned items as: { id, description, quantity, unit_price }
useFieldArray({ control: form.control, name: "items" })
// WITHOUT keyName: RHF now overwrites each item.id with a generated uuid,
// so any code that stores/compares the DB id on a row breaks silently.
```
Why it fails: The moment line items carry a real `id` (a predictable migration as invoices gain server-persisted rows), the default-`keyName` call at use-invoice-form.ts:108-111 would clobber that id on every `append`/`replace`/`remove`. `replace(itemsQuery.data.map(...))` at use-invoice-form.ts:142-148 spreads the server row and would let RHF swap `id` for a uuid, breaking any later delete-by-id or optimistic-key logic. §3's remedy — add `keyName: "rowKey"` and keep `id` on the row — becomes mandatory as soon as the row carries identity; the current no-id shape is the only reason the default is still correct.

---

### §4 — Avoid `shouldUnregister` across useFieldArray and avoid stacking mutations
Avoid `shouldUnregister` across useFieldArray fields (it breaks newly added rows) and avoid stacking mutations (e.g. `append` then immediate `remove(0)`) in one handler.

**Simple — right**
```tsx
const { fields, append, remove } = useFieldArray({ control, name: "items" })
const onAdd = () => append({ name: "" })   // single mutation per handler
const onRemove = (index: number) => remove(index)
```
**Simple — wrong** — violates: "avoid stacking mutations (e.g. append then immediate remove(0)) in one handler"
```tsx
const onAdd = () => {
  append({ name: "" })
  remove(0) // needs append to have settled — index 0 may no longer be the old row
}
```
Why it fails: `append` and `remove` are batched React state updates applied against the snapshot at call time; calling `remove(0)` immediately assumes the array is still pre-append, but RHF applies both against stale indices, so the wrong row (or the new one) gets removed and inputs can unregister mid-frame. §4 says don't stack mutations in one handler — do one mutation, let the render settle.

**Complex — right** — the invoice handlers guard remove but never stack onto append
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/hooks/use-invoice-form.ts:152-157
const addLineItem = () => append({ ...EMPTY_LINE_ITEM })

const removeLineItem = (index: number) => {
  if (lineItemFields.length <= 1) return   // keep at least one row
  remove(index)
}
```
**Complex — wrong**
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/hooks/use-invoice-form.ts:154-157 (hypothetical)
// enable shouldUnregister at the form root AND stack two mutations:
const removeLineItem = (index: number) => {
  if (lineItemFields.length <= 1) return
  remove(index)
  append({ ...EMPTY_LINE_ITEM }) // stacked right after remove — stale-snapshot risk
}
```
Why it fails: Two stacked mutations (`remove(index)` then `append(...)`) both run against the same in-frame snapshot; after the remove the index space shifts, so the appended row can land at a different logical position than expected and the grid reorders oddly. Combined with a hypothetical `shouldUnregister: true` on the form, a newly appended row's `items.${index}.unit_price` Controller would unregister while RAF-pending, leaving the new row only partially wired until a second interaction. §4 wants one mutation per handler and `shouldUnregister` left off in field-array forms — the real hook already does both.

---

### §5 — Keep one `useFieldArray` per name; never mount two with the same name
Keep one `useFieldArray` per name; never mount two instances with the same field-array name.

**Simple — right**
```tsx
// one hook instance owns "items"
const { fields, append } = useFieldArray({ control, name: "items" })
```
**Simple — wrong** — violates: "never mount two instances with the same field-array name"
```tsx
// two hooks both own "items" — they fight over the same control path
const a = useFieldArray({ control, name: "items" })
const b = useFieldArray({ control, name: "items" })
```
Why it fails: Two `useFieldArray` subscriptions on one `name` each install their own field-array registration; mutations through `a` and mutations through `b` write to the same control slot and can double-register or trample each other's ids, producing duplicated rows or a row that one instance's `fields` no longer matches. §5 caps it at one hook per name.

**Complex — right** — one hook owns "items" and re-exports its helpers
```tsx
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/hooks/use-invoice-form.ts:108-111
const { fields: lineItemFields, append, remove, replace } = useFieldArray({
  control: form.control,
  name: "items",
})
// ...single source: addLineItem/removeLineItem (lines 152-157) and reload
// seeding all go through THIS instance. The component receives the sliced
// helpers, never a second useFieldArray.
```
**Complex — wrong**
```tsx
// hypothetical: the InvoiceForm ALSO calls useFieldArray for "items"
// /Users/diogo/github-archive/repos/dhdtech/quotery.io/ui/src/features/ar/components/InvoiceForm.tsx (hypothetical)
const second = useFieldArray({ control: form.control, name: "items" })
// second.fields now races with useInvoiceForm's lineItemFields — both
// registered for the same name →
```
Why it fails: `use-invoice-form.ts:108` already owns `"items"`; adding a second `useFieldArray({ name: "items" })` in the render component registers a competing hook on the same control path. Both instances recompute `fields` on every mutation, their internal field-array indices diverge, and remove/append issued from one can report lengths the other didn't observe — yielding ghost rows or a Crash on `.map` over a stale `fields` snapshot. §5 keeps the single instance in the hook and exposes it down through `lineItemFields` (InvoiceForm.tsx:204), which is the actual project shape.
