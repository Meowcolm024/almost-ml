partial def build (n : Int64) (xs : List Int64) : List Int64 :=
  if n == 0 then xs else build (n-1) (n::xs)

def transform (f : Int64 → Int64) (xs acc : List Int64) : List Int64 :=
  match xs with
  | [] => acc
  | x::ys => transform f ys (f x :: acc)

def add (k x : Int64) := x+k

def sum (xs : List Int64) (acc : Int64) : Int64 :=
  match xs with
  | [] => acc
  | x::ys => sum ys (acc+x)

def main : IO Unit := do
  let xs := build 1000000 []
  let ys := transform (add 3) xs []
  let zs := transform (add 4) ys []
  IO.println (sum zs 0)
