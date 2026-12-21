let rec generate n seed xs =
  if n=0 then xs else
    let s = seed * 48271 mod 2147483647 in
    generate (n-1) s ((s mod 10000)::xs)

let rec partition p xs lo hi =
  match xs with
  | [] -> (lo,hi)
  | x::ys -> if p x then partition p ys (x::lo) hi
             else partition p ys lo (x::hi)

let rec sort xs acc =
  match xs with
  | [] -> acc
  | pivot::ys ->
      let lo,hi = partition (fun x -> x < pivot) ys [] [] in
      sort lo (pivot :: sort hi acc)

let rec checksum xs h =
  match xs with [] -> h | x::ys -> checksum ys ((h*31+x) mod 1000000007)
let () = Printf.printf "%d\n" (checksum (sort (generate 125000 1 []) []) 0)
