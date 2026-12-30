' A line of a string is a text, and never a condition, though it is written with
' brackets as an element of an array is. MUST be rejected.
s$ = "true"
if s$[1] then println "never"
