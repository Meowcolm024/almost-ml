fun fib n a b =
  if n=0 then a else fib (n-1) b ((a+b) mod 1000000007)
val _ = println (Int.toString (fib 5000000 0 1))
