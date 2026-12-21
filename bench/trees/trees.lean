inductive Tree where
  | leaf (n : Int64)
  | fork (l r : Tree)
  deriving Inhabited

partial def build (d n : Int64) : Tree :=
  if d == 0 then .leaf n
  else .fork (build (d-1) (2*n)) (build (d-1) (2*n+1))

def bump : Tree → Tree
  | .leaf n => .leaf (n+1)
  | .fork l r => .fork (bump l) (bump r)

def sum : Tree → Int64
  | .leaf n => n
  | .fork l r => sum l + sum r

def main : IO Unit := IO.println (sum (bump (build 19 0)))
