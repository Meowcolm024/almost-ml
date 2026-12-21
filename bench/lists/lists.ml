let rec build n xs = if n = 0 then xs else build (n-1) (n::xs)
let rec transform f xs acc =
  match xs with [] -> acc | x::ys -> transform f ys (f x :: acc)
let add k x = x+k
let rec sum xs acc = match xs with [] -> acc | x::ys -> sum ys (acc+x)
let () =
  let xs = build 1000000 [] in
  let ys = transform (add 3) xs [] in
  let zs = transform (add 4) ys [] in
  Printf.printf "%d\n" (sum zs 0)
