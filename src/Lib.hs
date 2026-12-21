module Lib where

import Backend
import CPS
import Control.Exception (bracket)
import Core
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text.IO qualified as T
import Ownership
import Paths_almost_ml (getDataFileName)
import Syntax
import System.Directory (getTemporaryDirectory, removeFile)
import System.Environment (lookupEnv)
import System.IO (hClose, openTempFile)
import System.Process (callProcess)

frontend :: FilePath -> Text -> IO (Either String Core)
frontend path source = do
  basis <- getDataFileName "runtime/basis.sml" >>= T.readFile
  pure $ do
    preludeML <- parseProgram "basis.sml" basis
    program <- parseProgram path source
    case preludeML of Local ds _ -> check (Local ds program); _ -> Left "invalid basis"

data Allocator = Slab | Malloc

native :: Options -> Bool -> Core -> IO (Either String Text)
native = nativeWithAllocator Slab

nativeWithAllocator :: Allocator -> Options -> Bool -> Core -> IO (Either String Text)
nativeWithAllocator allocator opts stats c = do
  let path = case allocator of
        Slab -> "runtime/runtime.c"
        Malloc -> "runtime/runtime-no-slab.c"
  rt <- getDataFileName path >>= T.readFile
  let (immediate, program) = lowerWithImmediates opts c
  pure (generate rt stats (directCalls opts) immediate <$> ownership opts program)

compileC :: FilePath -> Bool -> Text -> IO ()
compileC output sanitize src = do
  cc <- fromMaybe "cc" <$> lookupEnv "CC"
  tmp <- getTemporaryDirectory
  bracket (openTempFile tmp "alml.c") (removeFile . fst) $ \(file, h) -> do
    T.hPutStr h src
    hClose h
    callProcess cc (["-std=c11", "-O3", "-x", "c", file, "-o", output] ++ ["-fsanitize=address,undefined" | sanitize])
