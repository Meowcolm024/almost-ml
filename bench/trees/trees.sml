datatype tree = Leaf of int | Fork of tree * tree
fun build d n = if d=0 then Leaf n
  else Fork (build (d-1) (2*n), build (d-1) (2*n+1))
fun bump t = case t of Leaf n => Leaf (n+1)
  | Fork (l,r) => Fork (bump l, bump r)
fun sum t = case t of Leaf n => n | Fork (l,r) => sum l + sum r
val _ = println (Int.toString (sum (bump (build 17 0))))
