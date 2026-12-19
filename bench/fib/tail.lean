partial def fib (n a b : Int64) : Int64 :=
  if n == 0 then a else fib (n-1) b ((a+b) % 1000000007)

def main : IO Unit := IO.println (fib 5000000 0 1)
