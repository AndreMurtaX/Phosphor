(* TRegExpr for the processors where Free Pascal's own answers wrongly.

  WHAT IS WRONG. TRegExpr compiles a pattern into a byte buffer and keeps numbers
  in it. Where FPC defines FPC_REQUIRES_PROPER_ALIGNMENT -- on Apple silicon, not
  on x86_64 -- it rounds their addresses up. The limits of {n,m} are 32-bit: they
  are WRITTEN rounded to 4 bytes and, in five of the places that need them, READ
  rounded to 8. Whether the two agree depends on how long the pattern before them
  is, so `a{2}` found "aaa" in "aaab", and `(a)\1{2}` was an access violation,
  while most patterns were right. Measured on macOS with FPC 3.2.4, 2026-12-28.

  Nothing outside the unit can reach the buffer, so this is a copy of it with that
  one thing changed (AlignToPtr is AlignToInt wherever a TREBracesArg is read).
  PhosphorRegexLib uses this unit there and FPC's own everywhere else: on x86_64
  both roundings are the identity, and the code measured for the stack bound in
  that library is FPC's.

  WHEN TO DELETE IT. When the FPC that builds the macOS version reads those limits
  rightly: tests/suite/111_regex_counts.bas is what would say so. *)
unit PhosphorRegExpr;

{ Third-party code: its warnings are its authors'. }
{$NOTES OFF}{$HINTS OFF}{$WARNINGS OFF}

{$I vendor/regexpr.inc}
