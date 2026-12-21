module Discovery where

import Control.Monad (foldM)
import Data.List (nub)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Paths_almost_ml (getDataFileName)
import Syntax
import System.Directory (doesFileExist)
import System.FilePath (takeBaseName, takeDirectory, (<.>), (</>))

data Search = Search [FilePath] (Maybe FilePath)

data Source = Source {sourceName :: Name, roots :: [FilePath], body :: [Decl], result :: Expr}

-- A file contributes only the names that are free at its declaration site.
-- Resolve the first component of a path, preserving first-use order.
dependencies :: [Decl] -> Expr -> [Name]
dependencies ds e = nub (decls [] ds (refs e))
  where
    root = T.takeWhile (/= '.')
    qualified n = [root n | T.any (== '.') n]
    types (Named n ts) = qualified n ++ concatMap types ts
    types (Param _) = []
    patterns (ConP n ps) = qualified n ++ concatMap patterns ps
    patterns (Typed p t) = patterns p ++ types t
    patterns (TupleP ps) = concatMap patterns ps
    patterns _ = []
    refs (Var n) = qualified n
    refs (Literal _) = []
    refs (App a b) = refs a ++ refs b
    refs (Lambda p x) = patterns p ++ refs x
    refs (Tuple xs) = concatMap refs xs
    refs (Prim _ xs) = concatMap refs xs
    refs (Match x arms) = refs x ++ concat [patterns p ++ refs b | (p, b) <- arms]
    refs (Ann x t) = refs x ++ types t
    refs (Local inner x) = decls [] inner (refs x)
    signature (NamedSig _) = []
    signature (Specs specs) = specRefs [] specs
    specRefs _ [] = []
    specRefs bound (item : rest) =
      let introduced = case item of StructSpec n _ -> [n]; _ -> []
       in filter (not . flip elem bound) (spec item) ++ specRefs (introduced ++ bound) rest
    spec (ValueSpec _ t) = types t
    spec (TypeSpec _ _ t) = maybe [] types t
    spec (DataSpec _ _ cs) = concat [types t | (_, Just t) <- cs]
    spec (StructSpec _ sg) = signature sg
    decls bound [] end = filter (not . flip elem bound) end
    decls bound (d : rest) end =
      let (used, defined) = case d of
            Val p x -> (patterns p ++ refs x, [])
            Fun fs -> (concat [concatMap patterns ps ++ refs x | (_, ps, x) <- fs], [])
            Data groups -> (concat [types t | (_, _, cs) <- groups, (_, Just t) <- cs], [])
            Alias _ _ t -> (types t, [])
            Structure n sg rhs -> (maybe [] signature sg ++ either (pure . root) (\inner -> decls [] inner []) rhs, [n])
            Signature _ sg -> (signature sg, [])
            Unpack _ inner -> (decls [] inner [], [])
            Open ns -> (map root ns, [])
       in filter (not . flip elem bound) used ++ decls (defined ++ bound) rest end

readProgram :: FilePath -> Text -> IO ([Decl], Expr)
readProgram path input = case parseProgram path input of
  Left err -> fail err
  Right (Local ds e) -> pure (ds, e)
  Right _ -> fail "expected program"

loadSource :: Search -> FilePath -> Text -> IO Source
loadSource (Search dirs override) path input = do
  lib <- maybe (getDataFileName "library") pure override
  (ds, e) <- readProgram path input
  pure (Source (T.pack (takeBaseName path)) (nub (takeDirectory path : dirs ++ [lib])) ds e)

-- Either a file of declarations or a single explicitly named structure.
moduleBody :: Name -> FilePath -> Text -> IO [Decl]
moduleBody n path input = do
  if validName n then pure () else fail ("invalid module name " ++ T.unpack n)
  readProgram path input >>= \case
    (ds, Literal U) -> case reverse ds of
      Structure m _ _ : signatures | n == m, all isSig signatures -> pure [Unpack n ds]
      _ -> pure ds
    _ -> fail (path ++ ": module files must contain declarations")
  where
    isSig Signature {} = True
    isSig _ = False

findModule :: [FilePath] -> [String] -> Name -> IO (Maybe FilePath)
findModule dirs extensions n = search [dir </> T.unpack n <.> ext | dir <- dirs, ext <- extensions]
  where
    search [] = pure Nothing
    search (p : ps) = doesFileExist p >>= \ok -> if ok then pure (Just p) else search ps

-- DFS postorder initializes a diamond's shared dependency exactly once.
discover :: (Name -> IO (Maybe ([Name], a))) -> [Name] -> IO [(Name, a)]
discover load names = reverse <$> foldM (visit []) [] names
  where
    visit stack done n
      | n `elem` map fst done = pure done
      | n `elem` stack = fail ("cyclic module dependency: " ++ T.unpack (T.intercalate " -> " (reverse (n : stack))))
      | otherwise =
          load n >>= \case
            Nothing | n == preludeName -> fail "missing Prelude module"
            Nothing -> pure done
            Just (deps, item) -> do
              prior <- foldM (visit (n : stack)) done deps
              pure ((n, item) : prior)

preludeName :: Name
preludeName = "Prelude"

unitDeps :: Name -> [Decl] -> Expr -> [Name]
unitDeps home ds e = dependencies ([Open [preludeName] | home /= preludeName] ++ ds) e

wholeSource :: Source -> IO Expr
wholeSource (Source home dirs ds e) = do
  let load n =
        findModule dirs ["ml", "sml"] n
          >>= traverse
            ( \file -> do
                inner <- T.readFile file >>= moduleBody n file
                pure (unitDeps n inner (Literal U), Structure n Nothing (Right inner))
            )
  modules <- discover load (unitDeps home ds e)
  -- Open in the surrounding scope, outside each structure's exports.
  let introduce (n, d) = d : [Open [n] | n == preludeName]
  pure (Local (concatMap introduce modules ++ ds) e)
