module Lib where

import Backend
import CPS
import Core
import Data.Text (Text)
import Data.Text.IO qualified as T
import Ownership
import Paths_almost_ml (getDataFileName)
import Syntax

frontend :: FilePath -> Text -> IO (Either String Core)
frontend path source = do
  basis <- getDataFileName "runtime/basis.sml" >>= T.readFile
  pure $ do
    preludeML <- parseProgram "basis.sml" basis
    program <- parseProgram path source
    case preludeML of Local ds _ -> check (Local ds program); _ -> Left "invalid basis"

native :: Options -> Bool -> Core -> IO (Either String Text)
native opts stats c = do
  rt <- getDataFileName "runtime/runtime.c" >>= T.readFile
  let (immediate, program) = lowerWithImmediates opts c
  pure (generate rt stats (directCalls opts) immediate <$> ownership opts program)
