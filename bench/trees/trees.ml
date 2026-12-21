type tree = Leaf of int | Fork of tree * tree
let rec build d n = if d=0 then Leaf n
  else Fork (build (d-1) (2*n), build (d-1) (2*n+1))
let rec bump = function Leaf n -> Leaf (n+1)
  | Fork (l,r) -> Fork (bump l, bump r)
let rec sum = function Leaf n -> n | Fork (l,r) -> sum l + sum r
let () = Printf.printf "%d\n" (sum (bump (build 19 0)))
