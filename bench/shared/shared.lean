partial def build (n : Int64) (xs : List Int64) : List Int64 :=
  if n == 0 then xs else build (n-1) (n::xs)

def update : List Int64 → List Int64
  | [] => []
  | x::ys => (x+1)::ys

def add (k x : Int64) := k+x

partial def loop (n : Int64) (xs : List Int64) (acc : Int64) : Int64 :=
  if n == 0 then acc else
    let ys := update xs
    let f := add xs.head!
    loop (n-1) ys (f ys.head! + acc)

def main : IO Unit := IO.println (loop 16000000 (build 10000 []) 0)
