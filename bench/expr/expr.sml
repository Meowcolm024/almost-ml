datatype expr = Lit of int | Add of expr * expr | Sub of expr * expr
              | Ifz of expr * expr * expr

fun generate depth seed =
  let val s = seed * 48271 mod 2147483647
  in
    if depth <= 0 then Lit (s mod 5)
    else
      let val a = generate (depth-1) (3*s)
          val b = generate (depth-1) (3*s+1)
      in case s mod 3 of
           0 => Add (a,b)
         | 1 => Sub (a,b)
         | _ => Ifz (a,b,generate (depth-1) (3*s+2))
      end
  end

fun eval e = case e of
    Lit n => n
  | Add (a,b) => eval a + eval b
  | Sub (a,b) => eval a - eval b
  | Ifz (c,t,f) => if eval c = 0 then eval t else eval f

val result = eval (generate 17 3)
(* Match the other benchmarks' minus sign even at depths with negative results. *)
val _ = if result < 0 then println ("-" ^ Int.toString (~result))
        else println (Int.toString result)
