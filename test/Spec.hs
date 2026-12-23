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
import Discovery qualified as D
import GHC.IO.Handle (hDuplicate, hDuplicateTo)
import Interpreter
import Lib
import Modules qualified as Mod
import Ownership
import Syntax
import System.Directory
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO
import System.IO.Error (tryIOError)
import System.IO.Temp (withSystemTempDirectory)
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
    ("fun swap n a b = if n=0 then a ^ b else swap (n-1) b a val _ = print (swap 11 \"a\" \"b\")", "ba"),
    ("fun finish x = x ^ \"!\" fun mixed n a b = if n=0 then finish a else mixed (n-1) b a val _ = print (mixed 5 \"a\" \"b\")", "b!"),
    ("fun dup n a b = if n=0 then a ^ b else dup (n-1) b b val _ = print (dup 3 \"x\" \"y\")", "yy"),
    ("fun nested ((x::_)::_) = x val s = nested [[\"escaped\"]] val _ = print s", "escaped"),
    ("fun walk xs n = case xs of [] => n | ys::rest => walk rest (size (hd ys)+n) val _ = printInt (walk [[\"ab\"],[\"c\"]] 0)", "3"),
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

-- The same generated object must work with either allocator. Only the
-- library knows whether statistics are enabled.
checkSeparate :: Core -> IO ()
checkSeparate c = temporary $ \src -> temporary $ \unit -> temporary $ \out -> do
  either fail (T.writeFile src) (nativeUnit defaults c)
  cc <- fromMaybe "cc" <$> lookupEnv "CC"
  callProcess cc ["-std=c11", "-Iruntime", "-x", "c", "-c", src, "-o", unit]
  expected <- runNative defaults c
  forM_ [Slab, Malloc] $ \allocator -> do
    callProcess cc (allocatorFlags allocator ++ ["-std=c11", "-DALML_STATS=1", unit, "runtime/main.c", "runtime/lib.c", "-o", out])
    (status, result, stats) <- readProcessWithExitCode out ["arg"] ""
    assert (status == ExitSuccess && (result, stats) == expected) (show (status, result, stats))

checkModules :: IO ()
checkModules = withSystemTempDirectory "alml-module-tests" $ \dir -> do
  let src = dir </> "src"
      objects = dir </> "objects"
      client = dir </> "Client.sml"
      output = dir </> "client"
      search p = D.Search [p] Nothing
      checkError input = do
        result <- frontend client input
        assert (isLeft result) ("accepted " ++ show input)
  -- Only inc can be inlined. Only repeat needs a private specialization.
  let configurations = [defaults, defaults {crossInline = False}, defaults {crossSpecialize = False}, defaults {crossInline = False, crossSpecialize = False}]
  (defs, _) <- D.readProgram "Ops.ml" "fun inc x = x+1 fun repeat f n = if n=0 then 1 else f (repeat f (n-1))"
  (caller, final) <- D.readProgram "main.sml" "val r = Ops.inc (Ops.repeat (fn x => x+2) 2) val n = r+1"
  (iface, _, _) <- either fail pure (Mod.compileUnit defaults [] "Ops" defs Nothing)
  forM_ configurations $ \opts -> do
    (_, code, _) <- either fail pure (Mod.compileUnit opts [iface] "Main" caller (Just final))
    let calls slot = T.isInfixOf (" = alml_mod_Ops_call_" <> slot <> "(") code
    assert (calls "0" == not (crossInline opts)) ("unexpected inc call with " ++ show opts)
    assert (calls "1" == not (crossSpecialize opts)) ("unexpected repeat call with " ++ show opts)
  createDirectory src
  forM_
    [ "signature BAD = sig val x:missing end",
      "signature BAD = BAD",
      "structure A : sig datatype t = C end = struct datatype t = C | D end",
      "structure A : sig datatype t = C of int end = struct datatype t = C of string end",
      "structure A = struct val x = A.x end",
      "structure A = struct val x = B.x end structure B = struct val x=1 end",
      "structure A = struct val x=1 end structure A = struct end A.x",
      "structure A : sig end = struct val x=1 end A.x",
      "structure A : sig type t = int end = struct type t=bool end",
      "structure A : sig val x:int end = struct end",
      "structure A : sig val f:'a -> 'a end = struct fun f x = x+1 end",
      "structure A : sig val f:int -> int end = struct fun f x = x end A.f true",
      "structure A :> sig end = struct end",
      "structure A = struct datatype t = C end structure B = struct datatype t = C end val x : A.t = B.C"
    ]
    checkError
  -- A visible initialization effect detects repeated inclusion at each
  -- edge of the diamond. A nominal type checks sharing across interfaces.
  basis <- T.readFile "library/Prelude.ml"
  T.writeFile (src </> "Prelude.ml") (basis <> "\nval _ = print \"P\"\ndatatype token = Token of int\n")
  T.writeFile (src </> "Base.ml") $
    T.unlines
      [ "signature API = sig type t datatype 'a box = Box of 'a val add:t -> t -> t val greet:string -> string val id:'a -> 'a end",
        "structure Base : API = struct",
        "  type t = int datatype 'a box = Box of 'a val _ = print \"B\" val prefix = \"he\" ^ \"y\"",
        "  fun greet x = prefix ^ x fun add x y = x+y fun id x = x",
        "end"
      ]
  T.writeFile (src </> "Left.ml") "structure Inner = Base val _ = print \"L\" fun f x = Base.greet x"
  T.writeFile (src </> "Right.ml") "val n : token = Token (3 : Base.t) val _ = print \"R\""
  let input =
        T.unlines
          [ "structure Alias : sig structure Inner : sig type t val add:t -> t -> t end end = Left",
            "open Alias.Inner",
            "val Prelude.Token n = Right.n",
            "val Base.Box x = Base.Box (n : t)",
            "val part = add x",
            "val printInt = fn x => Prelude.printInt (x+1)",
            "val _ = printInt (part (Base.add 4 5))",
            "val _ = print (Left.f (Base.id \"!\"))",
            "val _ = Prelude.printInt (hd (List.map (Base.add 2) [4,5]))"
          ]
  T.writeFile client input
  whole <- frontendWith (search src) client input >>= either fail pure
  let expected = "PBLR13hey!6"
  actual <- capture (interpret [] whole)
  assert (actual == expected) actual
  (nativeOut, _) <- runNative defaults whole
  assert (nativeOut == expected) nativeOut
  let library file = Mod.build (search src) defaults (Mod.Library objects) (src </> file)
  mapM_ library ["Left.ml", "Right.ml"]
  forM_ ["Prelude.o", "Prelude.almi"] $ \file -> do
    present <- doesFileExist (objects </> file)
    assert present ("missing " ++ file)
  forM_ configurations $ \opts -> do
    let target = Mod.Executable Slab True False output
    _ <- Mod.build (search objects) opts target client
    (status, out, stats) <- readProcessWithExitCode output [] ""
    assert (status == ExitSuccess && out == expected) (show (opts, status, out, stats))
  let emitted = dir </> "emitted"
      emitDirectory root = Mod.build (search root) defaults (Mod.EmitC Malloc True emitted) client
  compiler <- fromMaybe "cc" <$> lookupEnv "CC"
  let runEmitted = do
        let command = (proc compiler ["-std=c11", "@inputs.rsp", "-o", output]) {cwd = Just emitted}
        (compiled, _, errors) <- readCreateProcessWithExitCode command ""
        assert (compiled == ExitSuccess) errors
        (status, out, stats) <- readProcessWithExitCode output [] ""
        assert (status == ExitSuccess && out == expected && "alloc=" `isInfixOf` stats) (show (out, stats))
        pure stats
  createDirectory emitted
  let existing = emitted </> "main.c"
  writeFile existing "user file"
  conflict <- tryIOError (emitDirectory src)
  preserved <- readFile existing
  assert (isLeft conflict && preserved == "user file") "overwrote an unrelated file"
  removeFile existing
  _ <- emitDirectory src
  sourceStats <- runEmitted
  let checkPrelude artifact = do
        artifacts <- lines <$> readFile (emitted </> "inputs.rsp")
        assert (filter (isInfixOf "alml_mod_Prelude.") artifacts == [artifact]) (show artifacts)
  checkPrelude "alml_mod_Prelude.c"
  _ <- emitDirectory objects
  objectStats <- runEmitted
  assert (sourceStats == objectStats) (show (sourceStats, objectStats))
  checkPrelude "alml_mod_Prelude.o"
  native defaults True whole >>= either fail (Mod.emitStandalone emitted)
  _ <- runEmitted
  _ <- emitDirectory src
  _ <- runEmitted
  let reject dirs = do
        result <- tryIOError (Mod.build (search dirs) defaults Mod.CheckOnly client)
        assert (isLeft result) "accepted invalid compiled module"
  T.writeFile client "Right.println"
  reject objects
  T.writeFile client "Base.prefix"
  reject objects
  T.writeFile (src </> "A.ml") "val x = B.x"
  T.writeFile (src </> "B.ml") "val x = A.x"
  T.writeFile client "A.x"
  reject src
  checkError "A.x"

main :: IO ()
main = do
  checkModules
  let parse = parseProgram "test"
      baseline = Options False False False False False False False False False False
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
  invalid (Loop [])
  invalid (Let 2 (Field 0) [1] (Dec 1 (Return 2)))
  let invalidBorrow b = assert (isLeft (verify (M.singleton 0 [False]) (Function 0 [1] b))) "invalid borrow accepted"
  invalidBorrow (Let 2 (Field 0) [1] (Return 2))
  invalidBorrow (Let 2 (Build 1) [] (Dec 2 (Loop [2])))
  invalid (Let 2 (Close 0) [1] (Return 2))
  -- Check emitted operations, since runtime counters ignore tagged values.
  fib <- checked "fun fib n = if n<2 then n else fib (n-1) + fib (n-2) val _ = fib 8"
  slab <- native defaults False fib >>= either fail pure
  malloc <- nativeWithAllocator Malloc defaults False fib >>= either fail pure
  assert ("take_slot(" `T.isInfixOf` slab && not ("take_slot(" `T.isInfixOf` malloc)) "allocator selection"
  linked <- checked "fun repeat f x = f (f x) fun add a b = a ^ b val _ = print (repeat (add \"!\") (hd (CommandLine.arguments ())))"
  checkSeparate linked
  let functionsOf opts c = do
        src <- native opts False c >>= either fail pure
        pure (fst (T.breakOn "static V run(Frame *frame,bool owned) {" (snd (T.breakOn "static V fn_" src))))
      noRC src = not (any (`T.isInfixOf` src) ["release(", "retain("])
  optimized <- functionsOf defaults fib
  generic <- functionsOf defaults {directCalls = False} fib
  counted <- functionsOf defaults {elideRC = False} fib
  assert (" = fn_" `T.isInfixOf` optimized && not ("invoke(" `T.isInfixOf` optimized) && noRC optimized) "recursive fast path"
  assert ("invoke(" `T.isInfixOf` generic && noRC generic) "dispatcher fallback"
  assert (not (noRC counted)) "disabled RC elimination"
  fields <- checked "fun get (b,c) = if b then ord c else 0 val _ = get (true,#\"a\")"
  projections <- functionsOf defaults {borrow = False} fields
  assert ("field(" `T.isInfixOf` projections && not ("retain(" `T.isInfixOf` projections)) "immediate projections"
  traversal <- checked "fun sum xs n = case xs of [] => n | x::ys => sum ys (n+x) val _ = sum [1,2,3] 0"
  traversalCode <- functionsOf defaults traversal
  fallback <- functionsOf defaults {directCalls = False} traversal
  assert ("goto loop;" `T.isInfixOf` traversalCode && not ("invoke(" `T.isInfixOf` traversalCode)) "local self-tail jump"
  assert (not ("goto loop;" `T.isInfixOf` fallback) && "invoke(" `T.isInfixOf` fallback) "tail dispatcher fallback"
  (_, borrowedStats) <- runNative defaults traversal
  (_, ownedStats) <- runNative defaults {borrow = False} traversal
  assert ("retain=0 " `isInfixOf` borrowedStats && "retain=2 " `isInfixOf` ownedStats) (borrowedStats ++ ownedStats)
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
