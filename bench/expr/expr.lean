inductive Expr where
  | lit (n : Int64)
  | add (a b : Expr)
  | sub (a b : Expr)
  | ifz (c t f : Expr)
  deriving Inhabited

partial def generate (depth seed : Int64) : Expr :=
  let s := seed * 48271 % 2147483647
  if depth <= 0 then .lit (s % 5)
  else
    let a := generate (depth-1) (3*s)
    let b := generate (depth-1) (3*s+1)
    if s % 3 == 0 then .add a b
    else if s % 3 == 1 then .sub a b
    else .ifz a b (generate (depth-1) (3*s+2))

def eval : Expr → Int64
  | .lit n => n
  | .add a b => eval a + eval b
  | .sub a b => eval a - eval b
  | .ifz c t f => if eval c == 0 then eval t else eval f

def main : IO Unit := IO.println (eval (generate 15 3))
