rem Library calls on strings: every letter of a text counted in a dictionary.
t$ = "the quick brown fox jumps over the lazy dog"
d@ = dict@()
for r = 1 to 4000
  for i = 1 to len(t$)
    c$ = mid$(t$, i, 1)
    dict_set@(d@, c$, dict_getdef(d@, c$, 0) + 1)
  next
next
println dict_get(d@, "o")
