inductive Term where
  | var (i : Int64)
  | lam (b : Term)
  | app (f x : Term)
  deriving Inhabited

partial def generate (depth scope seed : Int64) : Term :=
  let s := seed * 48271 % 2147483647
  let tag := s % 6
  if scope > 0 && (depth <= 0 || tag == 0) then .var ((s / 6) % scope)
  else if (scope == 0 && depth <= 1) || tag < 3 then
    .lam (generate (depth-1) (scope+1) (2*s))
  else
    .app (generate (depth-1) scope (2*s)) (generate (depth-1) scope (2*s+1))

def scons {α : Type} (x : α) (f : Int64 → α) (i : Int64) : α :=
  if i == 0 then x else f (i-1)

def succ (i : Int64) := i+1
def upRen (xi : Int64 → Int64) := scons 0 (fun i => succ (xi i))
def ren (xi : Int64 → Int64) (t : Term) : Term :=
  match t with
  | .var i => .var (xi i)
  | .lam b => .lam (ren (upRen xi) b)
  | .app f x => .app (ren xi f) (ren xi x)

def ids (i : Int64) := Term.var i
def up (sigma : Int64 → Term) := scons (Term.var 0) (fun i => ren succ (sigma i))
def subst (sigma : Int64 → Term) (t : Term) : Term :=
  match t with
  | .var i => sigma i
  | .lam b => .lam (subst (up sigma) b)
  | .app f x => .app (subst sigma f) (subst sigma x)

def step (t : Term) : Option Term :=
  match t with
  | .var _ => none
  | .lam b =>
    match step b with
    | none => none
    | some u => some (.lam u)
  | .app (.lam b) x => some (subst (scons x ids) b)
  | .app f x =>
    match step f with
    | some g => some (.app g x)
    | none =>
      match step x with
      | none => none
      | some y => some (.app f y)

partial def eval (fuel : Int64) (t : Term) : Term :=
  if fuel <= 0 then t else
    match step t with
    | none => t
    | some u => eval (fuel-1) u

def mix (h n : Int64) := (h*31+n) % 1000000007
def digest (t : Term) (h : Int64) : Int64 :=
  match t with
  | .var i => mix h (3+i)
  | .lam b => digest b (mix h 1)
  | .app f x => digest x (digest f (mix h 2))

partial def run (n h : Int64) : Int64 :=
  if n == 0 then h else run (n-1) (digest (eval 12 (generate 8 0 n)) h)

def main : IO Unit := IO.println (run 1000 0)
