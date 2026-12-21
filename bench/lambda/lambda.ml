type term = Var of int | Lam of term | App of term * term

let rec generate depth scope seed =
  let s = seed * 48271 mod 2147483647 in
  let tag = s mod 6 in
  if scope > 0 && (depth <= 0 || tag = 0) then Var ((s / 6) mod scope)
  else if (scope = 0 && depth <= 1) || tag < 3 then
    Lam (generate (depth-1) (scope+1) (2*s))
  else
    App (generate (depth-1) scope (2*s), generate (depth-1) scope (2*s+1))

let scons x f i = if i=0 then x else f (i-1)
let succ i = i+1
let upRen xi = scons 0 (fun i -> succ (xi i))
let rec ren xi = function
  | Var i -> Var (xi i)
  | Lam b -> Lam (ren (upRen xi) b)
  | App (f,x) -> App (ren xi f, ren xi x)

let ids i = Var i
let up sigma = scons (Var 0) (fun i -> ren succ (sigma i))
let rec subst sigma = function
  | Var i -> sigma i
  | Lam b -> Lam (subst (up sigma) b)
  | App (f,x) -> App (subst sigma f, subst sigma x)

let rec step = function
  | Var _ -> None
  | Lam b -> (match step b with None -> None | Some u -> Some (Lam u))
  | App (Lam b,x) -> Some (subst (scons x ids) b)
  | App (f,x) ->
      (match step f with
       | Some g -> Some (App (g,x))
       | None -> (match step x with None -> None | Some y -> Some (App (f,y))))

let rec eval fuel t =
  if fuel <= 0 then t else
    match step t with None -> t | Some u -> eval (fuel-1) u

let mix h n = (h*31+n) mod 1000000007
let rec digest t h = match t with
  | Var i -> mix h (3+i)
  | Lam b -> digest b (mix h 1)
  | App (f,x) -> digest x (digest f (mix h 2))

let rec run n h =
  if n=0 then h else run (n-1) (digest (eval 12 (generate 8 0 n)) h)
let () = Printf.printf "%d\n" (run 4000 0)
