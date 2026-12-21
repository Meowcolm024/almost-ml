fun build n xs = if n = 0 then xs else build (n-1) (n::xs)
fun update xs = case xs of [] => [] | x::ys => (x+1)::ys
fun add k x = k+x
fun loop n xs acc =
  if n=0 then acc else
    let val ys = update xs
        val f = add (hd xs)
    in loop (n-1) ys (f (hd ys) + acc) end
val _ = println (Int.toString (loop 16000000 (build 10000 []) 0))
