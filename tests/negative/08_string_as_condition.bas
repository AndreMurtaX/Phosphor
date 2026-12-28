rem A bare string is not a condition either. MUST be rejected. (Until 2026-12-28
rem this file held `if true then`, which is a condition now: a boolean is one.)
if "true" then println "never"
