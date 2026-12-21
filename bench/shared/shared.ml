let rec build n xs = if n = 0 then xs else build (n-1) (n::xs)
let update = function [] -> [] | x::ys -> (x+1)::ys
let add k x = k+x
let rec loop n xs acc =
  if n=0 then acc else
    let ys = update xs in
    let f = add (List.hd xs) in
    loop (n-1) ys (f (List.hd ys) + acc)
let () = Printf.printf "%d\n" (loop 16000000 (build 10000 []) 0)
