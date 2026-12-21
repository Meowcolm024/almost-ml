module Main where

import CPS (Options (..), defaults)
import Control.Monad (filterM, forM, unless, void)
import Criterion.Main (Benchmark, bench, bgroup, defaultMain, env, nfIO)
import Data.List (sort)
import Data.Text.IO qualified as T
import Lib (Allocator (..), compileC, frontend, nativeWithAllocator)
import System.Directory (copyFile, createDirectoryIfMissing, doesDirectoryExist, listDirectory)
import System.Exit (ExitCode (..))
import System.FilePath (dropExtension, replaceExtension, takeExtension, takeFileName, (</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (callProcess, readProcessWithExitCode)
import System.Timeout (timeout)

configs :: [(String, Options)]
configs =
  [ ("all", defaults),
    ("no-branch-reuse", defaults {branchReuse = False}),
    ("no-reuse", defaults {reuse = False, branchReuse = False}),
    ("no-borrow", defaults {borrow = False}),
    ("no-arity", defaults {analyzeArity = False}),
    ("no-direct", defaults {directCalls = False}),
    ("no-elide-rc", defaults {elideRC = False}),
    ("no-inline", defaults {inline = False}),
    ("no-simplify", defaults {simplify = False}),
    ("rc", defaults {borrow = False, reuse = False, branchReuse = False})
  ]

run :: FilePath -> IO (String, String)
run exe = do
  result <- timeout 120000000 (readProcessWithExitCode exe [] "")
  case result of
    Nothing -> fail (exe ++ " timed out")
    Just (ExitFailure status, _, err) -> fail (exe ++ " exited with " ++ show status ++ "\n" ++ err)
    Just (ExitSuccess, out, err) -> pure (out, err)

checked :: String -> FilePath -> IO String
checked expected exe = do
  (out, err) <- run exe
  unless (out == expected) $
    fail (exe ++ " produced " ++ show out ++ ", expected " ++ show expected)
  pure err

workload :: FilePath -> FilePath -> Benchmark
workload tmp file =
  env reference $ \expected ->
    bgroup name $
      [ bench "ocaml" (nfIO (checked expected ocaml)),
        target expected "lean" buildLean,
        target expected "mlton" buildMLton,
        target expected "alml/no-slab" (buildML expected Malloc defaults)
      ]
        ++ [target expected ("alml/" ++ mode) (buildML expected Slab opts) | (mode, opts) <- configs]
  where
    name = dropExtension file
    source = "bench" </> file
    dir = tmp </> name
    ocaml = dir </> "ocaml"
    reference = do
      createDirectoryIfMissing True (dir </> "alml")
      let ml = dir </> replaceExtension (takeFileName file) "ml"
      copyFile (replaceExtension source "ml") ml
      callProcess "ocamlopt" ["-O3", ml, "-o", ocaml]
      (out, _) <- run ocaml
      putStrLn (name ++ " result " ++ show out)
      pure out
    -- Only compile selected targets. Compilation, statistics and the
    -- first correctness check run outside Criterion's timed action.
    target expected label build =
      let exe = dir </> label
          setup = build exe >> void (checked expected exe)
       in env setup $ \_ -> bench label (nfIO (checked expected exe))
    buildLean exe = do
      let c = exe ++ ".c"
      callProcess "lean" ["-c", c, replaceExtension source "lean"]
      callProcess "leanc" ["-O3", c, "-o", exe]
    buildMLton exe = do
      let sml = exe ++ ".sml"
      program <- T.readFile source
      T.writeFile sml ("fun println s = print (s ^ \"\\n\")\n" <> program)
      callProcess "mlton" ["-default-type", "int64", "-output", exe, sml]
    buildML expected allocator opts exe = do
      core <- T.readFile source >>= frontend source >>= either fail pure
      let compile stats path = nativeWithAllocator allocator opts stats core >>= either fail (compileC path False)
          instrumented = exe ++ "-stats"
      compile True instrumented
      report <- checked expected instrumented
      putStr (name ++ "/alml/" ++ takeFileName exe ++ " " ++ report)
      compile False exe

main :: IO ()
main = do
  dirs <- listDirectory "bench" >>= filterM (doesDirectoryExist . ("bench" </>))
  files <- forM dirs $ \dir -> do
    names <- listDirectory ("bench" </> dir)
    pure [dir </> file | file <- names, takeExtension file == ".sml"]
  withSystemTempDirectory "alml-bench" $ \tmp ->
    defaultMain (map (workload tmp) (sort (concat files)))
