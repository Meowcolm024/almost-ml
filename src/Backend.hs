module Backend (generate, generateModule, symbol, slots) where

import CPS
import Core (Id)
import Data.Char (isAlphaNum, isAscii, ord)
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

type External = M.IntMap (Name, Int)

data Layout = Layout {direct :: S.IntSet, immediate :: S.IntSet, external :: External}

symbol :: Name -> String
symbol n = "alml_mod_" ++ concatMap escape (T.unpack n)
  where
    escape c | isAscii c && isAlphaNum c = [c]
    escape c = "_" ++ show (ord c) ++ "_"

global :: (Name, Int) -> String
global (n, i) = "field(" ++ symbol n ++ "_values," ++ show i ++ ")"

exportName :: (Name, Int) -> String
exportName (n, i) = symbol n ++ "_call_" ++ show i

descriptor :: Id -> String
descriptor f = "desc_" ++ ident f

array :: [String] -> String
array [] = "NULL"
array xs = "(V[]){" ++ intercalate "," xs ++ "}"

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
  Build k -> make "NULL" k "NULL"
  Rebuild x k -> make ("token_" ++ ident x) k "NULL"
  Global n i -> "alml_retain(" ++ global (n, i) ++ ")"
  Close f
    | Just target <- M.lookup f (external layout) ->
        if null xs then "alml_retain(" ++ global target ++ ")" else "partial(" ++ global target ++ "," ++ show (length xs) ++ "," ++ array vs ++ ")"
  Close f -> make "NULL" (-1) ("&" ++ descriptor f)
  Builtin n -> primitive n vs
  Direct f | Just target <- M.lookup f (external layout) -> exportName target ++ "(" ++ args ++ ")"
  Direct f | S.member f (direct layout) -> fn f ++ "(" ++ args ++ ")"
  Direct f -> "invoke(&" ++ descriptor f ++ "," ++ array vs ++ ",false)"
  Enter -> "apply(" ++ args ++ ")"
  where
    vs = map ident xs
    args = intercalate "," vs
    make token k target = "alml_make(" ++ token ++ "," ++ show k ++ "," ++ target ++ "," ++ show (length xs) ++ "," ++ array vs ++ ")"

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
      Tail (Direct f) xs | Just target <- M.lookup f (external layout) -> ["return forward(frame," ++ global target ++ "," ++ array (map ident xs) ++ ");"]
      Tail (Direct f) xs -> ["frame->fn = &" ++ descriptor f ++ ";"] ++ [slot i ++ " = " ++ ident x ++ ";" | (i, x) <- zip [0 ..] xs] ++ ["return 0;"]
      Tail _ xs -> ["return enter(frame," ++ intercalate "," (map ident xs) ++ ");"]
      Branch x gs a b -> ["if (" ++ condition x gs ++ ") {"] ++ indent (go a) ++ ["} else {"] ++ indent (go b) ++ ["}"]
      Join j a b -> ["V " ++ ident j ++ ";", "{"] ++ indent (go a) ++ ["}", "join_" ++ ident j ++ ": ;"] ++ go b
      Jump j x _ -> [ident j ++ " = " ++ ident x ++ "; goto join_" ++ ident j ++ ";"]
      Abort -> ["alml_panic(\"match failure\");"]

indent :: [String] -> [String]
indent = map ("  " ++)

slots :: Program -> Int
slots fs = maximum (1 : [length ps | Function _ ps _ <- fs])

generate :: Bool -> S.IntSet -> (Modes, Program) -> T.Text
generate = generateModule Nothing [] M.empty []

-- Each exported wrapper supplies its closure's hidden captures. Its public
-- arguments follow the modes published in the interface.
generateModule :: Maybe Name -> [Name] -> External -> [(Int, Id, Int)] -> Bool -> S.IntSet -> (Modes, Program) -> T.Text
generateModule home deps imports exports enableDirect values (table, fs) =
  T.pack $
    unlines $
      header
        ++ ["#include \"program.h\""]
        ++ declarations
        ++ ["static V step(Frame *, bool);"]
        ++ ["static const AlmlFn " ++ descriptor f ++ " = {" ++ show f ++ "," ++ show (length ps) ++ ",step};" | Function f ps _ <- fs]
        ++ [signature f ps ++ ";" | Function f ps _ <- fs, fast f]
        ++ concatMap function fs
        ++ [ "static V run(Frame *frame,bool owned) {",
             "  for (;;) {",
             "    V result = " ++ stepCall ++ "(frame,owned);",
             "    if (result) return result;",
             "    owned = true;",
             "  }",
             "}",
             "static V step(Frame *frame,bool owned) {",
             "  V result;",
             "  switch(frame->fn->id) {"
           ]
        ++ indent (concatMap dispatch fs)
        ++ ["  default: alml_panic(\"bad call\");", "  }", "  return result;", "}"]
        ++ entry
  where
    header = case home of
      Nothing -> ["#define ALML_SLOTS " ++ show (slots fs)]
      Just _ -> ["#include <stddef.h>", "extern const size_t alml_slots;", "#define ALML_SLOTS alml_slots"]
    stepCall = maybe "step" (const "frame->fn->step") home
    declarations =
      ["extern V " ++ symbol n ++ "_values;" | n <- deps]
        ++ ["extern V " ++ exportName target ++ "(" ++ intercalate "," (map (const "V") flags) ++ ");" | (f, target) <- M.toList imports, Just flags <- [M.lookup f table]]
    entry = case home of
      Nothing -> ["V alml_entry(void) { return invoke(&desc_v0,NULL,true); }"]
      Just n -> ["V " ++ symbol n ++ "_values;", "void " ++ symbol n ++ "_init(void) { " ++ symbol n ++ "_values = invoke(&desc_v0,NULL,true); }"] ++ concatMap (wrapper n) exports
    wrapper n (index, f, arity) =
      let flags = M.findWithDefault [] f table
          captures = take (length flags - arity) flags
          load i owned = let v = "field(" ++ global (n, index) ++ "," ++ show i ++ ")" in if owned then "alml_retain(" ++ v ++ ")" else v
          args = ["a" ++ show i | i <- [0 .. arity - 1]]
          actual = zipWith load [0 :: Int ..] captures ++ args
          call
            | Just target <- M.lookup f imports = exportName target ++ "(" ++ intercalate "," args ++ ")"
            | fast f = fn f ++ "(" ++ intercalate "," actual ++ ")"
            | otherwise = "invoke(&" ++ descriptor f ++ "," ++ array actual ++ ",false)"
       in ["V " ++ exportName (n, index) ++ "(" ++ intercalate "," (map ("V " ++) args) ++ ") {", "  return " ++ call ++ ";", "}"]
    layout = Layout (S.fromList [f | Function f _ b <- fs, enableDirect, Dispatch `notElem` exits b]) values imports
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
