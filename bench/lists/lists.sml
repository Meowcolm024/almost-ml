fun build n xs = if n = 0 then xs else build (n-1) (n::xs)
fun transform f xs acc =
  case xs of [] => acc | x::ys => transform f ys (f x :: acc)
fun add k x = x+k
fun sum xs acc = case xs of [] => acc | x::ys => sum ys (acc+x)
val xs = build 1000000 []
val ys = transform (add 3) xs []
val zs = transform (add 4) ys []
val _ = println (Int.toString (sum zs 0))
