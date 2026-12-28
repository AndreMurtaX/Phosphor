rem include: the text of another file, here. The files are in tests/suite/include.
test_case("include/basic")
include "include/shapes.inc"
assert_eq(area(3, 4), 12, "a function from the included file")
assert_eq(loaded$, "shapes", "its top-level statements ran, here and once")

rem One file, however it is spelled; and shapes.inc was already included by itself.
include "include/shapes.inc"
include "./include/../include/shapes.inc"
assert_eq(loaded$, "shapes", "a second include of a file adds nothing")

test_case("include/nested")
include "include/outer.inc"
assert_eq(outer(2), 200, "outer.inc reached inner.inc beside itself")
assert_eq(order$, "inner outer ", "each file's statements ran where it was named")

test_case("include/data")
read a, b
assert_eq(a * 10 + b, 34, "DATA in an included file joins the program's, in order")

test_case("include/errors")
where$ = ""
on error goto trap
x = broken(1)
on error goto 0
assert_eq(where$, "include/outer.inc:9", "erl() counts in the file errfile$() names")
on error goto trap
x = 1 / 0
on error goto 0
assert_eq(where$, ":28", "and errfile$() is empty for the program itself")

include$ = "still a name"
assert_eq(include$, "still a name", "include is not a reserved word")
include = 5
assert_eq(include, 5, "with or without a suffix")
end

trap:
where$ = errfile$() + ":" + str$(erl())
resume next
