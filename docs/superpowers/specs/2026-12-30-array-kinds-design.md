# Arrays of every kind — design

Status: **approved by the owner on 2026-12-30, being built on the branch `arrays`.** Nothing goes to
`main` before he says so.

## Intent

An array holds numbers, texts or handles. The language has two kinds more, `int%` and `bool?`: a
`dim@` array holds an exact int% but does not insist on one, and a boolean goes into no array at all.
Only `dim@` takes more than one dimension.

```
board@ = sdim@(3, 3)
arr_fill@(board@, "-")
board@[2, 2] = "X"

lives@ = idim@(4)
visited@ = bdim@(10, 10)
visited@[5, 7] = true
if visited@[5, 7] then println "already here"
```

**Non-goals.** `dim a%(10)` or `dim a as integer`, a second form of array. An array of mixed kinds:
records, dictionaries and JSON are that. More than three dimensions. A smaller element: every element
takes 48 bytes, and packing the integers and the booleans is a step of its own, to be measured.

**Anti-goals.** A program that works today and answers something else.

## Approaches

| | For | Against |
| --- | --- | --- |
| **Two constructors more, one array (chosen)** | the names follow `sdim@` and `pdim@`; every function of arrays goes on working | two names more to know |
| A kind given as a text, `dim@("bool", 10)` | one name | a wrong word is found only while the program runs, and it is a second way to say `sdim@` |
| `dim` as a statement with a type | known from other BASICs | an array that is not a handle, or two forms of the same |

## The rules

1. `idim@` makes an array of int%, 0 in each element; `bdim@` one of bool?, `false` in each. An
   element takes what a variable of that suffix takes: 2.7 into an `idim@` array is kept as 3, a
   number out of the int% range is refused, and only a boolean goes into a `bdim@` array.
2. The five constructors take no size, or one to three.
3. An element is a condition: `if a@[1] then`. Its kind is the array's, which only running the
   program can tell, so an element that is not a boolean is an error there (3, type mismatch).
   Until now every such line was refused by the compiler.
4. `arr_push@`, `arr_insert@`, `arr_removeitem@` and `arr_set@` take a boolean. `arr_pop%` and
   `arr_pop?` take out the last element of the new kinds. `arr_removeitem@(i@, 2.5)` finds nothing:
   it compares, and does not store.
5. `arr_fill@(a@, v)` puts `v` in every element, whatever the shape, and answers the array.
6. `arraytype` answers 3 for integer and 4 for boolean; `arraytypename$`, `integer` and `boolean`.
   The three there were keep their numbers.
7. `iarr_set@`, `iarr_get%`, `barr_set@`, `barr_get?`, and two and three indices in the typed
   functions of texts and handles.
8. `for each` gives each boolean as one.
9. **`swap` stays all or nothing.** Two elements are written one after the other, and that was safe
   while two arrays that take each other's elements take all of them. An integer array takes some
   numbers and not others, so the one that is written second is asked first.

What compiles to other bytes: a `swap` whose second side is an element of an array and whose first is
an element or a field, by that question. It answers what it answered. (A first version exchanged the
two elements in one call. A judge showed three programs that it changed: it read the elements again,
after the second index had run.)

A program that has a function of its own called by one of the new names keeps it. A record type can no
longer be called `idim`, `bdim`, `arr_fill`, `iarr_set` or `barr_set`, as it cannot be called `dim`.

Storing a boolean in an array of another kind was refused as *no function arr_set@:@%?* (`err()` 4);
it is now the type mismatch that any other wrong kind is (3).
