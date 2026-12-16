module Backend (generate) where

import CPS
import Core (Id)
import Data.Char (ord)
import Data.IntMap.Strict qualified as M
import Data.List (intercalate)
import Data.Text qualified as T
import Numeric (showOct)
import Ownership (Modes)
import Syntax (Lit (..), Name)

ident :: Id -> String
ident x
  | x < 0 = "t" ++ show (-x)
  | otherwise = "v" ++ show x

fn :: Id -> String
fn f = "fn_" ++ ident f

quoted :: T.Text -> String
quoted s = "\"" ++ concatMap oct (T.unpack s) ++ "\"," ++ show (T.length s)
  where
    oct c = let digits = showOct (ord c) "" in '\\' : replicate (3 - length digits) '0' ++ digits

lit :: Lit -> String
lit (I n) = "num(UINT64_C(" ++ show (n `mod` (2 ^ (63 :: Int))) ++ "))"
lit (B b) = if b then "num(1)" else "num(0)"
lit (Ch c) = "num(" ++ show (ord c) ++ ")"
lit U = "num(0)"
lit (Str s) = "text(" ++ quoted s ++ ")"

primitive :: Name -> [String] -> String
primitive n xs = case (n, xs) of
  ("~", [a]) -> "num(0-(uint64_t)integer(" ++ a ++ "))"
  ("Int.toString", [a]) -> "intstr(" ++ a ++ ")"
  ("size", [a]) -> "num(len(" ++ a ++ "))"
  ("ord", [a]) -> a
  ("chr", [a]) -> "character(" ++ a ++ ")"
  ("str", [a]) -> "singleton(" ++ a ++ ")"
  ("String.sub", [a]) -> "sub(" ++ a ++ ")"
  ("print", [a]) -> "output(stdout," ++ a ++ ")"
  ("readFile", [a]) -> "input(open_ml(" ++ a ++ ",\"rb\"))"
  ("writeFile", [a]) -> "output(open_ml(field(" ++ a ++ ",0),\"wb\"),field(" ++ a ++ ",1))"
  ("readLine", _) -> "input(stdin)"
  ("CommandLine.arguments", _) -> "arguments()"
  ("^", [a, b]) -> "concat(" ++ a ++ "," ++ b ++ ")"
  ("div", [a, b]) -> "divide(" ++ a ++ "," ++ b ++ ",false)"
  ("mod", [a, b]) -> "divide(" ++ a ++ "," ++ b ++ ",true)"
  (_, [a, b]) ->
    let op = case n of "=" -> "=="; "<>" -> "!="; _ -> T.unpack n
        cast = if n `elem` ["+", "-", "*"] then "(uint64_t)" else ""
     in "num(" ++ cast ++ "integer(" ++ a ++ ")" ++ op ++ cast ++ "integer(" ++ b ++ "))"
  _ -> "invalid_primitive()"

action :: Action -> [Id] -> String
action a xs = case a of
  Lit l -> lit l
  Field j -> "retain(field(" ++ args ++ "," ++ show j ++ "))"
  Build k -> make "NULL" k 0
  Rebuild x k -> make ("token_" ++ ident x) k 0
  Close f -> make "NULL" (-1) f
  Builtin n -> primitive n vs
  Direct f | null xs -> "run(&(Frame){.fn=" ++ show f ++ "},false)"
  Direct f -> "run(&(Frame){" ++ show f ++ ",{" ++ args ++ "}},false)"
  Enter -> "apply(" ++ args ++ ")"
  where
    vs = map ident xs
    args = intercalate "," vs
    make token k f = "make(" ++ token ++ "," ++ show k ++ "," ++ show f ++ "," ++ show (length xs) ++ "," ++ (if null xs then "NULL" else "(V[]){" ++ args ++ "}") ++ ")"

condition :: Id -> Guard -> String
condition x gs = intercalate " && " (map test gs)
  where
    test (path, t) =
      let v = foldl (\s i -> "field(" ++ s ++ "," ++ show i ++ ")") (ident x) path
       in case t of
            Tag k -> "tagof(" ++ v ++ ")==" ++ show k
            Equals (Str s) -> "same(" ++ v ++ "," ++ quoted s ++ ")"
            Equals l -> v ++ "==" ++ lit l

slot :: Int -> String
slot i = "frame->args[" ++ show i ++ "]"

code :: Code -> [String]
code = \case
  Let x a xs b -> ("V " ++ ident x ++ " = " ++ action a xs ++ ";") : code b
  Inc x b -> ("retain(" ++ ident x ++ ");") : code b
  Dec x b -> ("release(" ++ ident x ++ ");") : code b
  Reset x n b -> ("Obj *token_" ++ ident x ++ " = reset(" ++ ident x ++ "," ++ show n ++ ");") : code b
  Return x -> ["return " ++ ident x ++ ";"]
  Tail (Direct f) xs -> ["frame->fn = " ++ show f ++ ";"] ++ [slot i ++ " = " ++ ident x ++ ";" | (i, x) <- zip [0 ..] xs] ++ ["return 0;"]
  Tail _ xs -> ["return enter(frame," ++ intercalate "," (map ident xs) ++ ");"]
  Branch x gs a b -> ["if (" ++ condition x gs ++ ") {"] ++ indent (code a) ++ ["} else {"] ++ indent (code b) ++ ["}"]
  Join j a b -> ["V " ++ ident j ++ ";", "{"] ++ indent (code a) ++ ["}", "join_" ++ ident j ++ ": ;"] ++ code b
  Jump j x _ -> [ident j ++ " = " ++ ident x ++ "; goto join_" ++ ident j ++ ";"]
  Abort -> ["panic(\"match failure\");"]

indent :: [String] -> [String]
indent = map ("  " ++)

generate :: T.Text -> Bool -> (Modes, Program) -> T.Text
generate runtime stats (table, fs) =
  T.pack (unlines ["#define SLOTS " ++ show (maximum (1 : [length ps | Function _ ps _ <- fs])), "#define STATS " ++ if stats then "1" else "0"])
    <> runtime
    <> T.pack
      ( unlines $
          ["", "static size_t arity(int fn) {", "  switch(fn) {"]
            ++ ["    case " ++ show f ++ ": return " ++ show (length ps) ++ ";" | Function f ps _ <- fs]
            ++ ["    default: panic(\"bad function\");", "  }", "}"]
            ++ concatMap function fs
            ++ ["static V run(Frame *frame,bool owned) {", "  for (;;) {", "    V result;", "    switch(frame->fn) {"]
            ++ indent (indent (concatMap dispatch fs))
            ++ ["    default: panic(\"bad call\");", "    }", "    if (result) return result;", "    owned = true;", "  }", "}"]
      )
  where
    function (Function f ps b) = ["static V " ++ fn f ++ "(Frame *frame) {"] ++ indent (["V " ++ ident p ++ " = " ++ slot i ++ ";" | (i, p) <- zip [0 ..] ps] ++ code b) ++ ["}"]
    dispatch (Function f _ _) =
      let borrowed = [i | (i, False) <- zip [0 ..] (M.findWithDefault [] f table)]
       in ["case " ++ show f ++ ": {"] ++ indent (["V saved" ++ show i ++ " = " ++ slot i ++ ";" | i <- borrowed] ++ ["result = " ++ fn f ++ "(frame);"] ++ ["if (owned) release(saved" ++ show i ++ ");" | i <- borrowed] ++ ["break;"]) ++ ["}"]
