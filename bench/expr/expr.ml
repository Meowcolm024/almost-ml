type expr = Lit of int | Add of expr * expr | Sub of expr * expr
          | Ifz of expr * expr * expr

let rec generate depth seed =
  let s = seed * 48271 mod 2147483647 in
  if depth <= 0 then Lit (s mod 5)
  else
    let a = generate (depth-1) (3*s) in
    let b = generate (depth-1) (3*s+1) in
    match s mod 3 with
    | 0 -> Add (a,b)
    | 1 -> Sub (a,b)
    | _ -> Ifz (a,b,generate (depth-1) (3*s+2))

let rec eval = function
  | Lit n -> n
  | Add (a,b) -> eval a + eval b
  | Sub (a,b) -> eval a - eval b
  | Ifz (c,t,f) -> if eval c = 0 then eval t else eval f

let () = Printf.printf "%d\n" (eval (generate 15 3))
