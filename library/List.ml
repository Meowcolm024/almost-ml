val map = map
val rev = rev
val length = length
val foldl = foldl
val foldr = foldr
val filter = filter
fun app f xs = case xs of [] => () | x::ys => (f x; app f ys)
