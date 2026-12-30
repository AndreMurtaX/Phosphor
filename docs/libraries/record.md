# record — whole records

`engine/libs/PhosphorRecordLib.pas` · 3 functions · always available

## What it is for

`type NAME`, `NAME@(…)` and `e@.field` are the language's
([language reference](../language-reference.md#records-type)). This library has what is
done with a record as a whole.

| function | what it answers |
| --- | --- |
| `record_copy@(e@) → handle` | another record of the same type with the same fields |
| `record_free(e@) → num` | `1`; the record is given back, and its handle names nothing from then on |
| `record_type$(e@) → str` | the name of its type, as the `type` line spells it |

A handle that is not a record is the error *not a valid record handle*.

```basic
type point
  x, y
end type
a@ = point@(1, 2)
b@ = record_copy@(a@)
b@.x = 9
println a@.x; " "; b@.x; " "; record_type$(b@)
record_free(b@)
```

```
1 9 point
```

## Notes

- **A copy is one level deep.** A field that holds a handle names the same array or record
  in both.
- **Freeing a record frees only that record.** Free what its fields name first, if nothing
  else uses it.
- An array that still holds a freed record's handle holds a handle that names nothing: a
  field read through it is a catchable error, never another record.
