partial def fib (n : Int64) : Int64 :=
  if n < 2 then n else fib (n-1) + fib (n-2)

def main : IO Unit := IO.println (fib 34)
