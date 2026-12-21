partial def generate (n seed : Int64) (xs : List Int64) : List Int64 :=
  if n == 0 then xs else
    let s := seed * 48271 % 2147483647
    generate (n-1) s ((s % 10000)::xs)

def revFilter (p : Int64 → Bool) (xs acc : List Int64) : List Int64 :=
  match xs with
  | [] => acc
  | x::ys => revFilter p ys (if p x then x::acc else acc)

partial def sort (xs acc : List Int64) : List Int64 :=
  match xs with
  | [] => acc
  | pivot::ys =>
    let lo := revFilter (fun x => x < pivot) ys []
    let hi := revFilter (fun x => x >= pivot) ys []
    sort lo (pivot :: sort hi acc)

def checksum (xs : List Int64) (h : Int64) : Int64 :=
  match xs with
  | [] => h
  | x::ys => checksum ys ((h*31+x) % 1000000007)

def main : IO Unit := IO.println (checksum (sort (generate 125000 1 []) []) 0)
