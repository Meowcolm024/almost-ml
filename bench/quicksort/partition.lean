partial def generate (n seed : Int64) (xs : List Int64) : List Int64 :=
  if n == 0 then xs else
    let s := seed * 48271 % 2147483647
    generate (n-1) s ((s % 10000)::xs)

def partition (p : Int64 → Bool) (xs lo hi : List Int64) : List Int64 × List Int64 :=
  match xs with
  | [] => (lo,hi)
  | x::ys => if p x then partition p ys (x::lo) hi
             else partition p ys lo (x::hi)

partial def sort (xs acc : List Int64) : List Int64 :=
  match xs with
  | [] => acc
  | pivot::ys =>
    let (lo,hi) := partition (fun x => x < pivot) ys [] []
    sort lo (pivot :: sort hi acc)

def checksum (xs : List Int64) (h : Int64) : Int64 :=
  match xs with
  | [] => h
  | x::ys => checksum ys ((h*31+x) % 1000000007)

def main : IO Unit := IO.println (checksum (sort (generate 125000 1 []) []) 0)
