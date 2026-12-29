rem A sub answers nothing, so its call is not a value. MUST be rejected.
sub hello()
  println "hi"
endsub
x = hello()
