rem A counting loop: integer add, mod, and the for statement itself.
s = 0
for i = 1 to 3000000
  s = s + i mod 7
next
println s
