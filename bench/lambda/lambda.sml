datatype term = Var of int | Lam of term | App of term * term

(* A closed term needs at least one edge for Lam (Var 0). *)
fun generate depth scope seed =
  let val s = seed * 48271 mod 2147483647
      val tag = s mod 6
  in
    if scope > 0 andalso (depth <= 0 orelse tag = 0) then
      Var ((s div 6) mod scope)
    else if (scope=0 andalso depth <= 1) orelse tag < 3 then
      Lam (generate (depth-1) (scope+1) (2*s))
    else
      App (generate (depth-1) scope (2*s), generate (depth-1) scope (2*s+1))
  end

(* scons x f is x .: f. Under a binder, index zero stays bound. *)
fun scons x f i = if i=0 then x else f (i-1)
fun succ i = i+1
fun upRen xi = scons 0 (fn i => succ (xi i))
fun ren xi t = case t of
    Var i => Var (xi i)
  | Lam b => Lam (ren (upRen xi) b)
  | App (f,x) => App (ren xi f, ren xi x)

fun ids i = Var i
fun up sigma = scons (Var 0) (fn i => ren succ (sigma i))
fun subst sigma t = case t of
    Var i => sigma i
  | Lam b => Lam (subst (up sigma) b)
  | App (f,x) => App (subst sigma f, subst sigma x)

fun step t = case t of
    Var _ => NONE
  | Lam b => (case step b of NONE => NONE | SOME u => SOME (Lam u))
  | App (Lam b,x) => SOME (subst (scons x ids) b)
  | App (f,x) =>
      (case step f of
         SOME g => SOME (App (g,x))
       | NONE => (case step x of NONE => NONE | SOME y => SOME (App (f,y))))

fun eval fuel t =
  if fuel <= 0 then t else
    case step t of NONE => t | SOME u => eval (fuel-1) u

fun mix h n = (h*31+n) mod 1000000007
fun digest t h = case t of
    Var i => mix h (3+i)
  | Lam b => digest b (mix h 1)
  | App (f,x) => digest x (digest f (mix h 2))

fun run n h =
  if n=0 then h else run (n-1) (digest (eval 12 (generate 8 0 n)) h)
val _ = println (Int.toString (run 4000 0))
