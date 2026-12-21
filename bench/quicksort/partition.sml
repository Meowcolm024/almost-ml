fun generate n seed xs =
  if n=0 then xs else
    let val s = seed * 48271 mod 2147483647
    in generate (n-1) s ((s mod 10000)::xs) end

fun partition p xs lo hi =
  case xs of
    [] => (lo,hi)
  | x::ys => if p x then partition p ys (x::lo) hi
             else partition p ys lo (x::hi)

fun sort xs acc =
  case xs of
    [] => acc
  | pivot::ys =>
      let val (lo,hi) = partition (fn x => x < pivot) ys [] []
      in sort lo (pivot :: sort hi acc) end

fun checksum xs h =
  case xs of [] => h | x::ys => checksum ys ((h*31+x) mod 1000000007)
val _ = println (Int.toString (checksum (sort (generate 125000 1 []) []) 0))
