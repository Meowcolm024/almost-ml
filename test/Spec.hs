module Main where

import CPS
import Control.Exception (bracket, finally)
import Control.Monad (forM_, unless, when)
import Core
import Data.Either (isLeft)
import Data.IntMap.Strict qualified as M
import Data.List (isInfixOf)
import Data.Maybe (fromMaybe)
import Data.Text qualified as T
import Data.Text.IO qualified as T
import GHC.IO.Handle (hDuplicate, hDuplicateTo)
import Interpreter
import Lib
import Ownership
import Syntax
import System.Directory
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.IO
import System.Process

assert :: Bool -> String -> IO ()
assert ok why = unless ok (fail why)

temporary :: (FilePath -> IO a) -> IO a
temporary use = do
  tmp <- getTemporaryDirectory
  let create = do (path, h) <- openTempFile tmp "alml-test"; hClose h; pure path
  bracket create removeFile use

capture :: IO () -> IO String
capture io = temporary $ \path -> do
  bracket (hDuplicate stdout) hClose $ \original ->
    withFile path WriteMode $ \h -> do
      hDuplicateTo h stdout
      io `finally` hDuplicateTo original stdout
  T.unpack <$> T.readFile path

examples :: [(T.Text, String)]
examples =
  [ ("val id2 = fn x => x val (n,b) = (id2 (1+2*3),id2 true) val _ = if b then printInt n else printInt 0", "7"),
    ("fun even n = if n=0 then true else odd (n-1) and odd n = if n=0 then false else even (n-1) val _ = if even 12 then print \"yes\" else print \"no\"", "yes"),
    ("datatype 'a tree = Leaf of 'a | Node of 'a forest and 'a forest = Empty | More of 'a tree * 'a forest type item = int tree val a : item = Node (More (Leaf 9, Empty)) val _ = case a of Node (More (Leaf n, Empty)) => printInt n | _ => printInt 0", "9"),
    ("fun add x y = x+y val f = add 3 fun go g = let val h = fn x => f (g x) in h 5 end val _ = printInt (go (add 2))", "10"),
    ("fun say n = (printInt n; n) val pair = (say 1,say 2) val _ = if false andalso say 9=9 then print \"bad\" else printInt (fst pair)", "121"),
    ("fun change xs = case xs of [] => [] | x::ys => (x+1)::ys val xs = [1,2] val ys = change xs val _ = printInt (hd xs + hd (change ys))", "4"),
    ("fun first (x,_) = x fun twice x = (x,x) val pair = twice \"ok\" val _ = print (first pair ^ snd pair)", "okok"),
    ("fun f xs = case xs of [] => 0 | a::bs => a + f bs val _ = printInt (f (map (fn x => x*x) [1,2,3]))", "14"),
    ("fun pick x = if x then SOME 1 else NONE val r = case pick true of SOME x => (if x=1 then x else 0) | NONE => 9 val _ = printInt (r+1)", "2"),
    ("val _ = (print (str (String.sub (\"abc\",1))); printInt (~7 div 3); printInt (~7 mod 3); print (hd (CommandLine.arguments ())))", "b~32arg"),
    ("fun choose a b x = let val r = if a then (if b then x else \"other\") else \"no\" in print (r ^ x) end val _ = choose true true \"ok\"", "okok"),
    ("fun withK (n:int) = let fun k x = printInt (x+n) in if n<2 then k 1 else k 2 end val _ = withK 4", "6"),
    ("val get = fn SOME x => x | NONE => 0 val _ = printInt (get (SOME 12))", "12"),
    ("datatype t = Triple of int * int * int fun get (Triple p) = p val make = Triple val pair = (1,2,3) val (a,b,c) = get (make pair) val _ = printInt (a+b+c)", "6"),
    ("datatype 'a box = Box of 'a fun unbox (Box v) = v val (x,y) = unbox (Box (2,3)) val _ = printInt (x+y+unbox (Box 4))", "9"),
    ("type pair = int * int datatype t = P of pair | Q of t * t fun pick (Q (P (0,a),P (b,_))) = a+b | pick _ = 0 val _ = printInt (pick (Q (P (0,4),P (5,1))))", "9"),
    ("fun apply f = f 6 fun inc n = n+1 val _ = printInt (apply inc)", "7"),
    ("fun apply f x = f x fun inc n = n+1 fun dec n = n-1 val _ = printInt (apply inc 2 + apply dec 1)", "3"),
    ("fun prepend s t x = s ^ t ^ x fun repeat f n x = if n=0 then x else repeat f (n-1) (f x) val _ = print (repeat (prepend \"a\" \"b\") 2 \"c\")", "ababc"),
    ("fun effect x = (printInt x; fn y => x+y) fun say n = (printInt n; n) val _ = printInt (effect 1 (say 2))", "123"),
    ("fun add a b = a+b fun save f = (f 2, f) val (n,g) = save (add 3) val _ = printInt (g n)", "8"),
    ("fun combine (x,y) z = x+y+z val part = combine (1,2) val _ = printInt (part 3 + part 4)", "13"),
    ("fun add a b = a+b val p=add 2 val x = if size \"a\"=1 then 4 else 5 val _ = printInt (p x)", "6"),
    ("fun twice x = (x,x) val (a,b) = twice 3 val (s,t) = twice \"ab\" val _ = if a=b then print (s^t) else print s", "abab"),
    ("fun fib n = if n<2 then n else fib (n-1) + fib (n-2) val _ = printInt (fib 12)", "144"),
    ("fun loop 0 = 1 | loop n = n * loop (n-1) val _ = printInt (loop 5)", "120"),
    -- The trailing NUL puts these strings on opposite sides of the slab cutoff.
    ("fun grow n s = if n=0 then s else grow (n-1) (s ^ \"a\") val s = grow 255 \"\" val _ = printInt (size s) val _ = print (s ^ \"b\")", "255" ++ replicate 255 'a' ++ "b")
  ]

runNative :: Options -> Core -> IO (String, String)
runNative opts c = temporary $ \src -> temporary $ \out -> do
  native opts True c >>= either fail (T.writeFile src)
  cc <- fromMaybe "cc" <$> lookupEnv "CC"
  sanitize <- lookupEnv "ALML_SANITIZE"
  callProcess cc (["-x", "c", "-std=c11", src, "-o", out] ++ ["-fsanitize=address,undefined" | sanitize == Just "1"])
  (status, result, stats) <- readProcessWithExitCode out ["arg"] ""
  assert (status == ExitSuccess) (show status ++ stats)
  pure (result, stats)

main :: IO ()
main = do
  let parse = parseProgram "test"
      baseline = Options False False False False False False False False
      checked s = frontend "test" s >>= either fail pure
  case parse "(* (* nested *) *) 2+3*4" of
    Right (Local [] (Prim "+" [_, Prim "*" _])) -> pure ()
    bad -> fail (show bad)
  forM_ ["val = 3", "if true then 1", "(*", "fn => 1", "let val x=1 in x"] $ \s -> assert (isLeft (parse s)) (show s)
  forM_ ["fn x => x x", "1 + true", "fn f => (f 1,f false)", "val (x,x)=(1,2)", "if 0 then 1 else 2", "val a = missing", "fn x => let val g = x in (g true,g 1) end", "datatype t = A of int val x = A false"] $ \s -> do
    parsed <- either fail pure (parse s)
    assert (isLeft (check parsed)) ("expected type error " ++ show s)
  let invalid b = assert (isLeft (verify (M.singleton 0 [True]) (Function 0 [1] b))) "verifier accepted invalid program"
  invalid (Dec 1 (Return 1))
  invalid (Reset 1 1 (Let 2 (Lit U) [] (Return 2)))
  invalid (Let 2 (Rebuild 1 0) [1] (Return 2))
  invalid (Tail (Direct 0) [])
  invalid (Let 2 (Close 0) [1] (Return 2))
  -- Check emitted operations, since runtime counters ignore tagged values.
  fib <- checked "fun fib n = if n<2 then n else fib (n-1) + fib (n-2) val _ = fib 8"
  slab <- native defaults False fib >>= either fail pure
  malloc <- nativeWithAllocator Malloc defaults False fib >>= either fail pure
  assert ("take_slot(" `T.isInfixOf` slab && not ("take_slot(" `T.isInfixOf` malloc)) "allocator selection"
  let functionsOf opts c = do
        src <- native opts False c >>= either fail pure
        pure (fst (T.breakOn "static V run(Frame *frame,bool owned) {" (snd (T.breakOn "static V fn_" src))))
      noRC src = not (any (`T.isInfixOf` src) ["release(", "retain("])
  optimized <- functionsOf defaults fib
  generic <- functionsOf defaults {directCalls = False} fib
  counted <- functionsOf defaults {elideRC = False} fib
  assert (" = fn_" `T.isInfixOf` optimized && not ("run(" `T.isInfixOf` optimized) && noRC optimized) "recursive fast path"
  assert ("run(" `T.isInfixOf` generic && noRC generic) "dispatcher fallback"
  assert (not (noRC counted)) "disabled RC elimination"
  fields <- checked "fun get (b,c) = if b then ord c else 0 val _ = get (true,#\"a\")"
  projections <- functionsOf defaults fields
  assert ("field(" `T.isInfixOf` projections && not ("retain(field(" `T.isInfixOf` projections)) "immediate projections"
  -- Two dead parents rebuild in different arms, the third arm returns
  -- the original list, and keeping an alias forces a fallback allocation.
  -- The caller must release the outer cons before change sees its child.
  branched <-
    checked $
      T.unlines
        [ "fun change xs = case xs of [] => []",
          "  | x::ys => if x=0 then (x+1)::ys else if x=1 then (x+2)::ys else xs",
          "fun outer xss = case xss of [] => 0 | xs::_ => hd (change xs)",
          "val keep = [0]",
          "val _ = printInt (outer [[0]] + outer [[1]] + outer [[2]] + outer [keep] + hd keep)"
        ]
  forM_ [defaults, defaults {borrow = False}, defaults {branchReuse = False}, defaults {reuse = False}] $ \opts -> do
    (out, stats) <- runNative opts branched
    let counts = if reuse opts && branchReuse opts then "reuse=2 missed=1 " else "reuse=0 missed=0 "
    assert (out == "7" && counts `isInfixOf` stats) (show (opts, out, stats))
  -- Projecting the second field rules out a one-field rebuild.
  narrow <- checked "fun pack (_,x) = if x=0 then SOME x else NONE val _ = pack (1,0)"
  (_, narrowStats) <- runNative defaults narrow
  assert ("reuse=0 missed=0 " `isInfixOf` narrowStats) narrowStats
  -- A flat cons and a flat product constructor each allocate exactly once.
  -- No printing here, so the runtime counters only include the result.
  flat <- checked "datatype t = Pair of int * int [Pair (1,2)]"
  forM_ [baseline, defaults] $ \opts -> do
    (_, stats) <- runNative opts flat
    assert ("alloc=2 free=2 " `isInfixOf` stats) stats
  loop <- checked "fun add k x = k+x fun loop f n = if n=0 then 0 else f (loop f (n-1)) val _ = loop (add 1) 4"
  (_, fast) <- runNative defaults loop
  (_, slow) <- runNative defaults {analyzeArity = False} loop
  assert ("alloc=0 " `isInfixOf` fast && not ("alloc=0 " `isInfixOf` slow)) (fast ++ slow)
  forM_ examples $ \(s, expected) -> do
    c <- checked s
    result <- capture (interpret ["arg"] c)
    assert (result == expected) (show (s, result))
    forM_ [baseline, defaults] $ \opts -> do
      (out, stats) <- runNative opts c
      assert (out == result) (show (s, out, stats))
      whenReuse s opts stats
  deep <- checked "fun build n xs = if n=0 then xs else build (n-1) (n::xs) val xs=build 200000 [] val _=printInt (hd xs)"
  forM_ [baseline, defaults] $ \opts -> do
    (out, _) <- runNative opts deep
    assert (out == "1") "deep list"
  putStrLn ("Passed frontend, verifier, " ++ show (length examples) ++ " differential examples and deep list checks")
  where
    whenReuse s opts stats =
      when (reuse opts && "fun change" `T.isPrefixOf` s) $
        assert (not ("reuse=0 " `isInfixOf` stats || "missed=0 " `isInfixOf` stats)) stats
