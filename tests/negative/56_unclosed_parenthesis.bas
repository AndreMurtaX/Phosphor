rem A bracket nobody closes is reported where it was opened, not where the rest
rem of the file stopped making sense. MUST be rejected, naming line 4.
x = 1
y = (x + 2
z = 3
println z
