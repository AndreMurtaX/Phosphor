rem Array reads and writes: the primes below a million, by sieve.
n = 1000000
a@ = dim@(n)
c = 0
for i = 2 to n
  if a@[i] = 0 then
    c = c + 1
    j = i + i
    while j <= n
      a@[j] = 1
      j = j + i
    end while
  end if
next
println c
