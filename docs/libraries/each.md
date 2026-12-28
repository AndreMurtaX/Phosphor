# each — what `for each` walks

`engine/libs/PhosphorEachLib.pas` · 3 functions · always available

## What it is for

`for each x in c@` ([language reference](../language-reference.md#loops)) compiles to
these three calls. A program has no need to write them.

| function | what it answers |
| --- | --- |
| `each_items$(c@) → str` | the items there are now: an array's elements, row by row; a string list's lines; a dictionary's keys. Anything else is the error *'for each' walks an array, a string list or a dictionary* |
| `each_count(items$) → num` | how many |
| `each_item(items$, i) → value` | the item at `i`, from 1, in its own kind |

## Notes

- **The copy is a string of bytes, not text**, and only these functions read it. Any
  other string is refused.
- **It is a string so that nothing has to free it.** A loop left by `return`, `goto` or
  an error would leave a handle behind; a string goes with the variable that holds it.
- The copy costs 16 bytes an item, plus the text of the items that are strings.
