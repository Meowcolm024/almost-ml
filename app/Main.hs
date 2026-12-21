module Main where

import CPS
import Control.Exception (bracket)
import Core (typeOf)
import Data.Maybe (fromMaybe)
import Data.Text.IO qualified as T
import Interpreter
import Lib
import Options.Applicative qualified as O
import Ownership
import System.Directory (getTemporaryDirectory, removeFile)
import System.Environment (lookupEnv)
import System.Exit (die)
import System.IO (hClose, openTempFile)
import System.Process (callProcess)

data Command = Check | Interpret [String] | DumpCore | DumpCPS Options | DumpRC Options | Emit Options Bool (Maybe FilePath) | Compile Options Bool FilePath Bool

passes :: O.Parser Options
passes =
  choose
    <$> O.option (O.eitherReader level) (O.short 'O' <> O.metavar "0|1" <> O.value True <> O.help "Use -O0 to disable all optional ML optimizations")
    <*> enabled "arity" "specialization of known applications"
    <*> enabled "inline" "lambda inlining"
    <*> enabled "simplify" "CPS simplification"
    <*> enabled "borrow" "borrow inference"
    <*> enabled "reuse" "constructor reuse"
    <*> enabled "direct" "direct C calls for known functions"
    <*> enabled "elide-rc" "RC elimination for immediate values"
    <*> enabled "branch-reuse" "constructor reuse across branches"
  where
    level "0" = Right False
    level "1" = Right True
    level _ = Left "expected -O0 or -O1"
    enabled n desc = O.flag True False (O.long ("no-" ++ n) <> O.help ("Disable " ++ desc))
    choose on arity inlining simplification borrowing recycling direct elide branches =
      Options
        { simplify = on && simplification,
          inline = on && inlining,
          borrow = on && borrowing,
          reuse = on && recycling,
          analyzeArity = on && arity,
          directCalls = on && direct,
          elideRC = on && elide,
          branchReuse = on && recycling && branches
        }

commands :: O.Parser (FilePath, Command)
commands =
  O.hsubparser $
    mconcat
      [ sub "check" "Type-check the program" (pure Check),
        sub "interpret" "Execute using the reference interpreter" (Interpret <$> O.many (O.strArgument (O.metavar "ARG"))),
        sub "dump-core" "Show the typed core" (pure DumpCore),
        sub "dump-cps" "Show lifted functions and continuations" (DumpCPS <$> passes),
        sub "dump-rc" "Show verified reference-counted code" (DumpRC <$> passes),
        sub "emit-c" "Write standalone C to a file or stdout" (Emit <$> passes <*> stats <*> O.optional output),
        sub "compile" "Build an executable with CC" (Compile <$> passes <*> stats <*> (fromMaybe "a.out" <$> O.optional output) <*> O.switch (O.long "sanitize" <> O.help "Enable address and undefined behavior sanitizers"))
      ]
  where
    sub n desc p = O.command n (O.info ((,) <$> O.strArgument (O.metavar "FILE") <*> p) (O.progDesc desc))
    stats = O.switch (O.long "stats" <> O.help "Report runtime memory statistics to stderr")
    output = O.strOption (O.short 'o' <> O.long "output" <> O.metavar "PATH" <> O.help "Output path")

main :: IO ()
main = do
  (path, cmd) <- O.execParser (O.info (commands O.<**> O.helper) (O.fullDesc <> O.progDesc "Compile and run Almost ML programs"))
  c <- T.readFile path >>= frontend path >>= either die pure
  let gen opts stats = native opts stats c >>= either die pure
  case cmd of
    Check -> print (typeOf c)
    Interpret args -> interpret args c
    DumpCore -> print c
    DumpCPS opts -> mapM_ print (lower opts c)
    DumpRC opts -> either die print (ownership opts (lower opts c))
    Emit opts stats path' -> gen opts stats >>= maybe T.putStr T.writeFile path'
    Compile opts stats output sanitize -> do
      src <- gen opts stats
      cc <- fromMaybe "cc" <$> lookupEnv "CC"
      tmp <- getTemporaryDirectory
      bracket (openTempFile tmp "alml.c") (removeFile . fst) $ \(file, h) -> do
        T.hPutStr h src
        hClose h
        callProcess cc (["-std=c11", "-O3", "-x", "c", file, "-o", output] ++ ["-fsanitize=address,undefined" | sanitize])
