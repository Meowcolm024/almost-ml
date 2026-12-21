module Main where

import CPS
import Control.Monad (void)
import Data.Maybe (fromMaybe)
import Data.Text.IO qualified as T
import Discovery (Search (..))
import Interpreter
import Lib
import Modules qualified as M
import Options.Applicative qualified as O
import Ownership
import System.Exit (die)
import System.IO.Error (catchIOError)

data Mode = WholeProgram | Separate

data Command = Check | Interpret [String] | DumpCore | DumpCPS Options | DumpRC Options | Emit Allocator Options Bool FilePath Mode | Compile Allocator Options Bool FilePath Bool Mode | Module Options FilePath

modulePasses :: O.Parser Options
modulePasses = passes ((,) <$> enabled "cross-inline" "inlining of imported functions" <*> enabled "cross-specialize" "specialization of imported functions")

enabled :: String -> String -> O.Parser Bool
enabled n desc = O.flag True False (O.long ("no-" ++ n) <> O.help ("Disable " ++ desc))

passes :: O.Parser (Bool, Bool) -> O.Parser Options
passes cross =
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
    <*> cross
  where
    level "0" = Right False
    level "1" = Right True
    level _ = Left "expected -O0 or -O1"
    choose on arity inlining simplification borrowing recycling direct elide branches (inliningImports, specializingImports) =
      Options
        { simplify = on && simplification,
          inline = on && inlining,
          borrow = on && borrowing,
          reuse = on && recycling,
          analyzeArity = on && arity,
          directCalls = on && direct,
          elideRC = on && elide,
          branchReuse = on && recycling && branches,
          crossInline = on && inliningImports,
          crossSpecialize = on && specializingImports
        }

commands :: O.Parser (FilePath, Search, Command)
commands =
  O.hsubparser $
    mconcat
      [ sub "check" "Type-check the program" (pure Check),
        sub "interpret" "Execute using the reference interpreter" (Interpret <$> O.many (O.strArgument (O.metavar "ARG"))),
        sub "dump-core" "Show the typed core" (pure DumpCore),
        sub "dump-cps" "Show lifted functions and continuations" (DumpCPS <$> passes (pure (False, False))),
        sub "dump-rc" "Show verified reference-counted code" (DumpRC <$> passes (pure (False, False))),
        sub "emit-c" "Write a C build directory" (Emit <$> allocator <*> modulePasses <*> stats <*> directory <*> mode),
        sub "module" "Build an importable object and interface" (Module <$> modulePasses <*> O.strOption (O.short 'o' <> O.metavar "DIR" <> O.value "." <> O.help "Module output directory")),
        sub "compile" "Build an executable with CC" (Compile <$> allocator <*> modulePasses <*> stats <*> (fromMaybe "a.out" <$> O.optional output) <*> O.switch (O.long "sanitize" <> O.help "Enable address and undefined behavior sanitizers") <*> mode)
      ]
  where
    directory = O.strOption (O.short 'o' <> O.long "output" <> O.metavar "DIR" <> O.help "C output directory")
    mode = O.flag Separate WholeProgram (O.long "whole-program" <> O.help "Optimize all source files together")
    search = Search <$> O.many (O.strOption (O.short 'I' <> O.metavar "DIR" <> O.help "Add module search directory")) <*> O.optional (O.strOption (O.long "library" <> O.metavar "DIR" <> O.help "Replace bundled library directory"))
    sub n desc p = O.command n (O.info ((,,) <$> O.strArgument (O.metavar "FILE") <*> search <*> p) (O.progDesc desc))
    allocator = O.flag Slab Malloc (O.long "no-slab" <> O.help "Use malloc and free for every managed object")
    stats = O.switch (O.long "stats" <> O.help "Report runtime memory statistics to stderr")
    output = O.strOption (O.short 'o' <> O.long "output" <> O.metavar "PATH" <> O.help "Output path")

main :: IO ()
main = flip catchIOError (die . show) $ do
  (path, search, cmd) <- O.execParser (O.info (commands O.<**> O.helper) (O.fullDesc <> O.progDesc "Compile and run Almost ML programs"))
  let source = T.readFile path >>= frontendWith search path >>= either die pure
      gen c allocator opts stats = nativeWithAllocator allocator opts stats c >>= either die pure
  case cmd of
    Check -> M.build search defaults M.CheckOnly path >>= print
    Interpret args -> source >>= interpret args
    DumpCore -> source >>= print
    DumpCPS opts -> source >>= mapM_ print . lower opts
    DumpRC opts -> source >>= either die print . ownership opts . lower opts
    Emit allocator opts stats dir Separate -> void (M.build search opts (M.EmitC allocator stats dir) path)
    Emit allocator opts stats dir WholeProgram -> source >>= (\c -> gen c allocator opts stats) >>= M.emitStandalone dir
    Compile allocator opts stats output sanitize WholeProgram -> source >>= (\c -> gen c allocator opts stats) >>= compileC output sanitize
    Compile allocator opts stats output sanitize Separate -> void (M.build search opts (M.Executable allocator stats sanitize output) path)
    Module opts dir -> void (M.build search opts (M.Library dir) path)
