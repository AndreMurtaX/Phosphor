rem The hyperbolic functions and atan2 at the ends of their range (2026-12-28).
rem Found by running one sweep on Windows and on macOS and reading where they
rem differed: the RTL's formulas cancel near zero and overflow far from it.
rem Expected values: the series sinh x = x + x^3/6 + ..., tanh x = x - x^3/3 ...
rem (at 1e-10 the second term is 1e-21 of the first, under a Double's reach), and
rem asinh x = ln(2x) for a large x: ln 2 + 300 * ln 10.
rem Asked as ratios, since assert_eq forgives 1e-12 near zero.
assert_eq(sinh(1e-10) / 1e-10, 1, "sinh near zero is its argument")
assert_eq(tanh(1e-10) / 1e-10, 1, "tanh near zero is its argument")
assert_eq(asinh(1e-10) / 1e-10, 1, "asinh near zero is its argument")
assert_eq(atanh(1e-10) / 1e-10, 1, "atanh near zero is its argument")
assert_eq(sinh(-1e-300) / 1e-300, -1, "sinh keeps a very small negative")
assert_eq(tanh(1e-300) / 1e-300, 1, "tanh keeps a very small one")
assert_eq(tanh(-745), -1, "tanh far below zero is -1, not an overflow")
assert_eq(tanh(1e300), 1, "and 1 far above")
big = 0.6931471805599453 + 300 * 2.302585092994046
assert_eq(asinh(1e300), big, "asinh of a number whose square is no Double")
assert_eq(asinh(-1e300), -big, "and of its opposite")
assert_eq(acosh(1e300), big, "acosh of it is the same")
assert_eq(acosh(1), 0, "acosh(1) is 0")
rem sinh(710) = exp(710) / 2 fits, though exp(710) alone does not.
assert_true(sinh(710) > 1e308, "sinh of 710 is still a number")
assert_eq(cosh(710), sinh(710), "and cosh is the same one")
rem atan2 has the sign of its first argument, whatever the quotient.
pi = 3.141592653589793
assert_eq(atan2(-1, -1e300), -pi, "atan2 just below the negative axis is -pi")
assert_eq(atan2(1, -1e300), pi, "and just above it, pi")
rem Outside their domain they refuse.
refused = 0
on error goto refusal
x = acosh(0.5)
x = atanh(1)
x = atanh(-2)
x = sinh(711)
on error goto 0
assert_eq(refused, 4, "acosh below 1, atanh at and past 1, and sinh of 711 are errors")
end
refusal:
refused = refused + 1
resume next
