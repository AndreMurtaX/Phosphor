rem Recursive calls: a frame pushed and dropped about 830 thousand times.
function fib(n)
  if n < 2 then return n
  return fib(n - 1) + fib(n - 2)
end function
println fib(28)
