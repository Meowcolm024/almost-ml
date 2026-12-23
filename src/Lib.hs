module Lib where

import Backend
import CPS
import Control.Exception (bracket)
import Core
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Discovery (Search (..), loadSource, wholeSource)
import Ownership
import Paths_almost_ml (getDataFileName)
import System.Directory (getTemporaryDirectory, removeFile)
import System.Environment (lookupEnv)
import System.FilePath (takeFileName)
import System.IO (hClose, openTempFile)
import System.IO.Error (tryIOError)
import System.Process (callProcess)

frontend :: FilePath -> Text -> IO (Either String Core)
frontend = frontendWith (Search [] Nothing)

frontendWith :: Search -> FilePath -> Text -> IO (Either String Core)
frontendWith search path source = do
  resultOrError <- tryIOError (loadSource search path source >>= wholeSource)
  pure (either (Left . show) check resultOrError)

data Allocator = Slab | Malloc

native :: Options -> Bool -> Core -> IO (Either String Text)
native = nativeWithAllocator Slab

nativeUnit :: Options -> Core -> Either String Text
nativeUnit opts c =
  let (immediate, program) = lowerWithImmediates opts c
   in generate (directCalls opts) immediate <$> ownership opts program

allocatorHeader :: Allocator -> FilePath
allocatorHeader Slab = "runtime/allocator.h"
allocatorHeader Malloc = "runtime/allocator-no-slab.h"

allocatorFlags :: Allocator -> [String]
allocatorFlags allocator = ["-DALML_ALLOCATOR=\"" ++ takeFileName (allocatorHeader allocator) ++ "\""]

statsValue :: Bool -> String
statsValue enabled = if enabled then "1" else "0"

statsHeader :: Bool -> Text
statsHeader enabled = "#ifndef ALML_STATS\n#define ALML_STATS " <> T.pack (statsValue enabled) <> "\n#endif\n"

nativeWithAllocator :: Allocator -> Options -> Bool -> Core -> IO (Either String Text)
nativeWithAllocator allocator opts stats c = do
  -- Bundle the same translation units for standalone C and whole-program
  -- optimization. The common header appears once, before all its users.
  let readSource path = getDataFileName path >>= T.readFile
  allocatorCode <- readSource (allocatorHeader allocator)
  sources <- mapM readSource ["runtime/runtime.h", "runtime/lib.c", "runtime/main.c"]
  programHeader <- readSource "runtime/program.h"
  let bundle unit =
        let program = T.replace "#include \"program.h\"" programHeader unit
            flags = ["#define ALML_RUNTIME_IMPL", statsHeader stats]
            combined = T.replace "#include ALML_ALLOCATOR" allocatorCode (T.unlines (flags ++ sources ++ [program]))
         in T.replace "#include \"runtime.h\"" "" combined
  pure (bundle <$> nativeUnit opts c)

compileC :: FilePath -> Bool -> Text -> IO ()
compileC output sanitize src = do
  cc <- fromMaybe "cc" <$> lookupEnv "CC"
  tmp <- getTemporaryDirectory
  bracket (openTempFile tmp "alml.c") (removeFile . fst) $ \(file, h) -> do
    T.hPutStr h src
    hClose h
    callProcess cc (["-std=c11", "-O3", "-x", "c", file, "-o", output] ++ ["-fsanitize=address,undefined" | sanitize])
