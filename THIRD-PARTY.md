# Code by other people

Phosphor is MIT licensed ([LICENSE](LICENSE)). What is in this repository and was
written by somebody else is listed here.

## TRegExpr 0.987

- **Where:** `engine/libs/vendor/regexpr.inc`, compiled only for macOS on Apple
  silicon. Everywhere else the unit that comes with Free Pascal is used.
- **Whose:** Partial Copyright (c) 2004 Andrey V. Sorokin,
  <https://sorokin.engineer/>.
- **Altered:** yes, marked at its first line. The limits of a counted repeat
  (`{n,m}`) are read at the alignment they were written at; the original reads
  them wrongly on that processor. `engine/libs/PhosphorRegExpr.pas` has the detail.
- **License:** the author's own, or the modified LGPL with the static linking
  exception that Free Pascal's run-time library uses. Both are at the head of the
  file.

A built `phosphor` also links the run-time library of Free Pascal, and the LCL and
TAChart of Lazarus, under that same modified LGPL.
