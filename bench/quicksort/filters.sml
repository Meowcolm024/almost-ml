fun generate n seed xs =
  if n=0 then xs else
    let val s = seed * 48271 mod 2147483647
    in generate (n-1) s ((s mod 10000)::xs) end

fun revFilter p xs acc =
  case xs of
    [] => acc
  | x::ys => revFilter p ys (if p x then x::acc else acc)

fun sort xs acc =
  case xs of
    [] => acc
  | pivot::ys =>
      let val lo = revFilter (fn x => x < pivot) ys []
          val hi = revFilter (fn x => x >= pivot) ys []
      in sort lo (pivot :: sort hi acc) end

fun checksum xs h =
  case xs of [] => h | x::ys => checksum ys ((h*31+x) mod 1000000007)
val _ = println (Int.toString (checksum (sort (generate 125000 1 []) []) 0))
