module Backend (generate) where

import CPS
import Core (Id)
import Data.Char (ord)
import Data.IntMap.Strict qualified as M
import Data.IntSet qualified as S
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
lit (Str s) = "alml_text(" ++ quoted s ++ ")"

primitive :: Name -> [String] -> String
primitive n xs = case (n, xs) of
  ("~", [a]) -> "num(0-(uint64_t)integer(" ++ a ++ "))"
  ("Int.toString", [a]) -> "alml_intstr(" ++ a ++ ")"
  ("size", [a]) -> "num(len(" ++ a ++ "))"
  ("ord", [a]) -> a
  ("chr", [a]) -> "alml_character(" ++ a ++ ")"
  ("str", [a]) -> "alml_singleton(" ++ a ++ ")"
  ("String.sub", [a]) -> "alml_sub(" ++ a ++ ")"
  ("print", [a]) -> "alml_output(stdout," ++ a ++ ")"
  ("readFile", [a]) -> "alml_input(alml_open(" ++ a ++ ",\"rb\"))"
  ("writeFile", [a]) -> "alml_output(alml_open(field(" ++ a ++ ",0),\"wb\"),field(" ++ a ++ ",1))"
  ("readLine", _) -> "alml_input(stdin)"
  ("CommandLine.arguments", _) -> "alml_arguments()"
  ("^", [a, b]) -> "alml_concat(" ++ a ++ "," ++ b ++ ")"
  ("div", [a, b]) -> "alml_divide(" ++ a ++ "," ++ b ++ ",false)"
  ("mod", [a, b]) -> "alml_divide(" ++ a ++ "," ++ b ++ ",true)"
  (_, [a, b]) ->
    let op = case n of "=" -> "=="; "<>" -> "!="; _ -> T.unpack n
        cast = if n `elem` ["+", "-", "*"] then "(uint64_t)" else ""
     in "num(" ++ cast ++ "integer(" ++ a ++ ")" ++ op ++ cast ++ "integer(" ++ b ++ "))"
  _ -> "invalid_primitive()"

data Layout = Layout {direct :: S.IntSet, immediate :: S.IntSet}

-- Only transfers through the dispatcher need a mutable caller frame.
data Exit = Dispatch | LocalLoop deriving (Eq)

exits :: Code -> [Exit]
exits = \case
  Let _ _ _ b -> exits b
  Inc _ b -> exits b
  Dec _ b -> exits b
  Reset _ _ b -> exits b
  Branch _ _ a b -> exits a ++ exits b
  Join _ a b -> exits a ++ exits b
  Tail {} -> [Dispatch]
  Loop {} -> [LocalLoop]
  Return _ -> []
  Jump {} -> []
  Abort -> []

action :: Layout -> Action -> [Id] -> String
action layout a xs = case a of
  Lit l -> lit l
  Field j -> "field(" ++ args ++ "," ++ show j ++ ")"
  Build k -> make "NULL" k 0
  Rebuild x k -> make ("token_" ++ ident x) k 0
  Close f -> make "NULL" (-1) f
  Builtin n -> primitive n vs
  Direct f | S.member f (direct layout) -> fn f ++ "(" ++ args ++ ")"
  Direct f | null xs -> "run(&(Frame){.fn=" ++ show f ++ "},false)"
  Direct f -> "run(&(Frame){" ++ show f ++ ",{" ++ args ++ "}},false)"
  Enter -> "apply(" ++ args ++ ")"
  where
    vs = map ident xs
    args = intercalate "," vs
    make token k f = "alml_make(" ++ token ++ "," ++ show k ++ "," ++ show f ++ "," ++ show (length xs) ++ "," ++ (if null xs then "NULL" else "(V[]){" ++ args ++ "}") ++ ")"

condition :: Id -> Guard -> String
condition x gs = intercalate " && " (map test gs)
  where
    test (path, t) =
      let v = foldl (\s i -> "field(" ++ s ++ "," ++ show i ++ ")") (ident x) path
       in case t of
            Tag k -> "tagof(" ++ v ++ ")==" ++ show k
            Equals (Str s) -> "alml_same(" ++ v ++ "," ++ quoted s ++ ")"
            Equals l -> v ++ "==" ++ lit l

slot :: Int -> String
slot i = "frame->args[" ++ show i ++ "]"

code :: Layout -> [Id] -> Code -> [String]
code layout ps = go
  where
    go = \case
      Let x a xs b -> ("V " ++ ident x ++ " = " ++ action layout a xs ++ ";") : go b
      Inc x b | S.member x (immediate layout) -> go b
      Dec x b | S.member x (immediate layout) -> go b
      Inc x b -> ("alml_retain(" ++ ident x ++ ");") : go b
      Dec x b -> ("alml_release(" ++ ident x ++ ");") : go b
      Reset x n b -> ("Obj *token_" ++ ident x ++ " = alml_reset(" ++ ident x ++ "," ++ show n ++ ");") : go b
      Return x -> ["return " ++ ident x ++ ";"]
      Loop xs ->
        let moves = [(ident p, ident x) | (p, x) <- zip ps xs, p /= x]
            save = ["V next_" ++ p ++ " = " ++ x ++ ";" | (p, x) <- moves]
            assign = [p ++ " = next_" ++ p ++ ";" | (p, _) <- moves]
         in ["{"] ++ indent (save ++ assign ++ ["goto loop;"]) ++ ["}"]
      Tail (Direct f) xs -> ["frame->fn = " ++ show f ++ ";"] ++ [slot i ++ " = " ++ ident x ++ ";" | (i, x) <- zip [0 ..] xs] ++ ["return 0;"]
      Tail _ xs -> ["return enter(frame," ++ intercalate "," (map ident xs) ++ ");"]
      Branch x gs a b -> ["if (" ++ condition x gs ++ ") {"] ++ indent (go a) ++ ["} else {"] ++ indent (go b) ++ ["}"]
      Join j a b -> ["V " ++ ident j ++ ";", "{"] ++ indent (go a) ++ ["}", "join_" ++ ident j ++ ": ;"] ++ go b
      Jump j x _ -> [ident j ++ " = " ++ ident x ++ "; goto join_" ++ ident j ++ ";"]
      Abort -> ["alml_panic(\"match failure\");"]

indent :: [String] -> [String]
indent = map ("  " ++)

generate :: Bool -> S.IntSet -> (Modes, Program) -> T.Text
generate enableDirect values (table, fs) =
  T.pack
    ( unlines $
        ["#define ALML_SLOTS " ++ show (maximum (1 : [length ps | Function _ ps _ <- fs])), "#include \"program.h\"", "", "static size_t arity(int fn) {", "  switch(fn) {"]
          ++ ["    case " ++ show f ++ ": return " ++ show (length ps) ++ ";" | Function f ps _ <- fs]
          ++ ["    default: alml_panic(\"bad function\");", "  }", "}"]
          ++ [signature f ps ++ ";" | Function f ps _ <- fs, fast f]
          ++ concatMap function fs
          ++ ["static V run(Frame *frame,bool owned) {", "  for (;;) {", "    V result;", "    switch(frame->fn) {"]
          ++ indent (indent (concatMap dispatch fs))
          ++ ["    default: alml_panic(\"bad call\");", "    }", "    if (result) return result;", "    owned = true;", "  }", "}", "", "V alml_entry(void) {", "  Frame frame = {0};", "  return run(&frame, true);", "}"]
    )
  where
    layout = Layout (S.fromList [f | Function f _ b <- fs, enableDirect, Dispatch `notElem` exits b]) values
    fast f = S.member f (direct layout)
    signature f ps =
      let params
            | not (fast f) = "Frame *frame"
            | null ps = "void"
            | otherwise = intercalate "," ["V " ++ ident p | p <- ps]
       in "static V " ++ fn f ++ "(" ++ params ++ ")"
    function (Function f ps b) =
      let loads = ["V " ++ ident p ++ " = " ++ slot i ++ ";" | not (fast f), (i, p) <- zip [0 ..] ps]
          label = ["loop: ;" | LocalLoop `elem` exits b]
       in [signature f ps ++ " {"] ++ indent (loads ++ label ++ code layout ps b) ++ ["}"]
    dispatch (Function f ps _) =
      let args = if fast f then intercalate "," (map slot [0 .. length ps - 1]) else "frame"
          borrowed = [i | (i, (p, False)) <- zip [0 ..] (zip ps (M.findWithDefault [] f table)), S.notMember p values]
       in ["case " ++ show f ++ ": {"] ++ indent (["V saved" ++ show i ++ " = " ++ slot i ++ ";" | i <- borrowed] ++ ["result = " ++ fn f ++ "(" ++ args ++ ");"] ++ ["if (owned) alml_release(saved" ++ show i ++ ");" | i <- borrowed] ++ ["break;"]) ++ ["}"]
