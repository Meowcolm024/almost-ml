module Modules where

import Backend qualified as B
import CPS
import Control.Monad (foldM, forM, forM_, unless, when)
import Control.Monad.State.Strict (State, evalState, get, modify, runStateT)
import Core
import Data.IntMap.Strict qualified as IM
import Data.IntSet qualified as IS
import Data.List (union)
import Data.Map.Strict qualified as M
import Data.Maybe (fromMaybe)
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Discovery qualified as D
import Lib (Allocator, allocatorFlags, allocatorHeader, statsHeader, statsValue)
import Ownership (ownershipWithImports)
import Paths_almost_ml (getDataFileName)
import Syntax (Decl, Expr, Lit (U), Name)
import Syntax qualified
import System.Directory (copyFile, createDirectoryIfMissing, doesPathExist, listDirectory)
import System.Environment (lookupEnv)
import System.FilePath
import System.IO.Temp (withSystemTempDirectory)
import System.Process (callProcess)
import Text.Read (readMaybe)

-- An unfolding carries its original ID range even through a re-export.
data Unfolding = Unfolding Id Int Core deriving (Read, Show)

-- The export list is also the physical layout of the module root. The
-- empty mode vector denotes a value accessed through its slot.
data Export = Export Id [Bool] (Maybe Unfolding) deriving (Read, Show)

data Interface = Interface {unitName :: Name, requirements :: [Name], public :: Bindings, entries :: [Export], frameSlots :: Int} deriving (Read, Show)

data Import = Import Id Name Int Export

importUnit :: Interface -> Check (Bindings, [Import])
importUnit iface = do
  items <- forM (zip [0 ..] (entries iface)) $ \(slot, e) -> do
    i <- fresh
    pure (Import i (unitName iface) slot e)
  let ids = IM.fromList [(old, i) | Import i _ _ (Export old _ _) <- items]
      rename (Scheme vs t (Variable i)) = case IM.lookup i ids of
        Just j -> pure (Scheme vs t (Variable j))
        Nothing -> failure "invalid interface slot"
      rename other = pure other
      bs = public iface
  env <- traverse rename (valueNames bs)
  -- Open Prelude in the initial scope only, so other modules do not
  -- implicitly re-export its members.
  let members = bs {valueNames = env}
      qualified = qualify (unitName iface) members
      visible = if unitName iface == D.preludeName then overlay members qualified else qualified
  pure (visible, items)

-- Rebase an unfolding into a disjoint range. Datatype tags remain in
-- their defining representation. Only term variables get new IDs.
clone :: Int -> Type -> Core -> Core
clone offset actual original = go original
  where
    match (TV i) t = M.singleton i t
    match (TC _ xs) (TC _ ys) = M.unions (zipWith match xs ys)
    match _ _ = M.empty
    substitution = match (typeOf original) actual
    shift = (+ offset)
    pattern' (Capture i) = Capture (shift i)
    pattern' (WholePayload k n i) = WholePayload k n (shift i)
    pattern' (Node k ps) = Node k (map pattern' ps)
    pattern' p = p
    go (Core t term) = Core (replaceTypes substitution t) $ case term of
      Ref i -> Ref (shift i)
      Const l -> Const l
      Op n xs -> Op n (map go xs)
      Pack k xs -> Pack k (map go xs)
      Apply f a -> Apply (go f) (go a)
      Lam i b -> Lam (shift i) (go b)
      Rec fs b -> Rec [(shift i, go v) | (i, v) <- fs] (go b)
      Case x arms -> Case (go x) [(pattern' p, go b) | (p, b) <- arms]

-- Visit the original call sites once. Never unfold a freshly inserted
-- recursive call. CPS then specializes callbacks and infers local modes.
optimizeImports :: Options -> [Import] -> Core -> State Int Core
optimizeImports opts _ c | not (crossInline opts || crossSpecialize opts) = pure c
optimizeImports opts imports root = go root
  where
    bodies = IM.fromList [(i, (limit, j, length flags, v)) | Import i _ _ (Export _ flags (Just (Unfolding j limit v))) <- imports]
    apply f (r, x) = Core r (Apply f x)
    bind (p, (_, x)) b = Core (typeOf b) (Case x [(Capture p, b)])
    spine (Core r (Apply f x)) args = spine f ((r, x) : args)
    spine f args = (f, args)
    go c@(Core t term) = case term of
      Apply {} -> do
        let (f, args) = spine c []
        xs <- mapM (traverse go) args
        case f of
          Core ty (Ref i)
            | Just (limit, j, arity, v) <- IM.lookup i bodies,
              length xs == arity -> do
                offset <- get
                modify (+ limit)
                let copy = clone offset ty v
                    (ps, b) = splitLam opts copy
                    localId = offset + j
                    call = foldl apply (Core ty (Ref localId)) xs
                if crossSpecialize opts && (typeOf v /= ty || higherOrder ty)
                  then pure (Core t (Rec [(localId, copy)] call))
                  else
                    if crossInline opts && IS.null (free v) && length ps == arity
                      then pure (foldr bind b (zip ps xs))
                      else pure (foldl apply f xs)
          _ -> flip (foldl apply) xs <$> go f
      Rec fs b -> Core t <$> (Rec <$> traverse (traverse go) fs <*> go b)
      Lam i b -> Core t . Lam i <$> go b
      Case x arms -> Core t <$> (Case <$> go x <*> traverse (traverse go) arms)
      Pack k xs -> Core t . Pack k <$> traverse go xs
      Op n xs -> Core t . Op n <$> traverse go xs
      _ -> pure c
    higherOrder (TC "->" [TC "->" _, _]) = True
    higherOrder (TC "->" [_, r]) = higherOrder r
    higherOrder _ = False

compileUnit :: Options -> [Interface] -> Name -> [Decl] -> Maybe Expr -> Either String (Interface, T.Text, Type)
compileUnit opts deps home ds final = do
  let checkUnit = do
        (names, items) <- unzip <$> mapM importUnit deps
        let outer = foldl (flip overlay) builtins names
        declarations outer ds $ \locals -> do
          let scope = overlay locals outer
              fields = IM.toAscList (IM.fromList [(i, t) | Scheme _ t (Variable i) <- M.elems (valueNames locals)])
              values = [Core t (Ref i) | (i, t) <- fields]
          case final of
            Nothing -> pure (Core (TC "*" (map typeOf values)) (Pack 0 values), (locals, map fst fields, concat items))
            Just e -> do
              result <- infer (typeNames scope) (valueNames scope) e
              pure (result, (emptyBindings, [], concat items))
  ((raw, (bs, ids, items)), (limit, s, _)) <- runStateT checkUnit (10, M.empty, home <> ".")
  let original = resolveCore s raw
      optimized = evalState (optimizeImports opts items original) limit
      scope = IM.fromList [(i, if null flags then Imported n slot else Known i [] (length flags)) | Import i n slot (Export _ flags _) <- items]
      modes = IM.fromList [(i, flags) | Import i _ _ (Export _ flags _) <- items, not (null flags)]
      targets = IM.fromList [(i, (n, slot)) | Import i n slot _ <- items, IM.member i modes]
      (immediate, program) = lowerWithImports opts scope optimized
  checked@(table, fs) <- ownershipWithImports opts modes program
  let definitions (Core _ (Rec group b)) = group ++ definitions b
      definitions (Core _ (Case _ [(_, b)])) = definitions b
      definitions _ = []
      defs = IM.fromList (definitions original)
      importedExports = IM.fromList [(i, Export i flags body) | Import i _ _ (Export _ flags body) <- items]
      export i
        | Just alias <- IM.lookup i importedExports = alias
        | Just v <- IM.lookup i defs,
          Just flags <- IM.lookup i table =
            let arity = length (fst (splitLam opts v))
                body = if IS.isSubsetOf (free v) (IS.singleton i) && null (drop 8192 (show v)) then Just (Unfolding i limit v) else Nothing
             in Export i (drop (length flags - arity) flags) body
        | otherwise = Export i [] Nothing
      exports = map export ids
      wrappers = [(slot, i, length flags) | (slot, Export i flags _) <- zip [0 ..] exports, not (null flags)]
      names = map unitName deps
      iface = Interface home names bs exports (B.slots fs)
      source = B.generateModule (Just home) names targets wrappers (directCalls opts) immediate checked
  pure (iface, source, typeOf original)

data Unit = Source [Decl] | Object Interface FilePath

loadGraph :: [FilePath] -> [Name] -> IO [(Name, Unit)]
loadGraph dirs = D.discover load
  where
    load n = D.findModule dirs ["almi", "ml", "sml"] n >>= traverse (readUnit n)
    readUnit n path
      | takeExtension path == ".almi" = do
          input <- T.readFile path
          case T.stripPrefix "ALML2\n" input >>= readMaybe . T.unpack of
            Just iface | unitName iface == n, all Syntax.validName (requirements iface), frameSlots iface > 0 -> pure (requirements iface, Object iface (replaceExtension path "o"))
            _ -> fail ("invalid module interface " ++ path)
      | otherwise = do
          ds <- T.readFile path >>= D.moduleBody n path
          pure (D.unitDeps n ds (Syntax.Literal U), Source ds)

cc :: Bool -> [FilePath] -> IO ()
cc sanitize args = do
  compiler <- fromMaybe "cc" <$> lookupEnv "CC"
  runtime <- getDataFileName "runtime"
  callProcess compiler (["-std=c11", "-O3", "-I", runtime] ++ ["-fsanitize=address,undefined" | sanitize] ++ args)

-- Stage all files before publishing. Only replace files listed in a prior
-- emission, so a project directory can safely contain unrelated C sources.
withEmission :: FilePath -> (FilePath -> IO a) -> IO a
withEmission dir generate = withSystemTempDirectory "alml-emit" $ \tmp -> do
  result <- generate tmp
  createDirectoryIfMissing True dir
  let manifest = dir </> ".alml-files"
  exists <- doesPathExist manifest
  previous <- if exists then map T.unpack . T.lines <$> T.readFile manifest else pure []
  files <- listDirectory tmp
  forM_ files $ \file -> do
    conflict <- doesPathExist (dir </> file)
    when (conflict && not (elem file previous)) (fail ("refusing to overwrite " ++ (dir </> file)))
  forM_ files $ \file -> copyFile (tmp </> file) (dir </> file)
  writeFile manifest (unlines (union files previous))
  pure result

-- Keep a precise list of inputs so rebuilding in the same directory
-- cannot link stale modules. All paths are relative to the output directory.
emitStandalone :: FilePath -> T.Text -> IO ()
emitStandalone output code = withEmission output $ \dir -> do
  T.writeFile (dir </> "program.c") code
  writeFile (dir </> "inputs.rsp") "program.c\n"

emitRuntime :: FilePath -> Allocator -> Bool -> [(Interface, FilePath)] -> IO ()
emitRuntime dir allocator stats units = do
  let copy src dest = getDataFileName src >>= \file -> copyFile file (dir </> dest)
  header <- getDataFileName "runtime/runtime.h" >>= T.readFile
  T.writeFile (dir </> "runtime.h") (statsHeader stats <> header)
  copy "runtime/program.h" "program.h"
  copy "runtime/main.c" "main.c"
  copy (allocatorHeader allocator) "allocator.h"
  copy "runtime/lib.c" "lib.c"
  writeFile (dir </> "entry.c") (linkEntry (map fst units))
  writeFile (dir </> "inputs.rsp") (unlines (["main.c", "lib.c", "entry.c"] ++ map snd units))

data Target = CheckOnly | Library FilePath | EmitC Allocator Bool FilePath | Executable Allocator Bool Bool FilePath

build :: D.Search -> Options -> Target -> FilePath -> IO Type
build search opts target path = do
  input <- T.readFile path
  D.Source name dirs ds result <- D.loadSource search path input
  let sanitize = case target of Executable _ _ flag _ -> flag; _ -> False
      statsFlags = case target of
        Executable _ stats _ _ -> ["-DALML_STATS=" ++ statsValue stats]
        _ -> []
      workspace action = case target of
        EmitC _ _ dir -> withEmission dir action
        Library dir -> createDirectoryIfMissing True dir >> action dir
        _ -> withSystemTempDirectory "alml" action
  (home, decls, end) <- case target of
    Library _ -> do
      inner <- D.moduleBody name path input
      pure (name, inner, Nothing)
    _ -> pure ("$Main", ds, Just result)
  let needs = D.unitDeps name decls (fromMaybe (Syntax.Literal U) end)
  graph <- loadGraph dirs needs
  when (home `elem` map fst graph) (fail "cyclic module dependency")
  workspace $ \dir -> do
    let compile built n inner final = do
          let required = case final of Just _ -> needs; Nothing -> D.unitDeps n inner (Syntax.Literal U)
              deps = [iface | (iface, _) <- built, unitName iface `elem` required]
              file ext = dir </> T.unpack n <.> ext
          (iface, src, t) <- either fail pure (compileUnit opts deps n inner final)
          artifact <- case target of
            CheckOnly -> pure (file "o")
            EmitC {} -> do
              let source = if n == "$Main" then "program.c" else B.symbol n <.> "c"
              T.writeFile (dir </> source) src
              pure source
            _ -> do
              withSystemTempDirectory "alml-c" $ \tmp -> do
                let source = tmp </> "module.c"
                T.writeFile source src
                cc sanitize (statsFlags ++ ["-c", source, "-o", file "o"])
              T.writeFile (file "almi") ("ALML2\n" <> T.pack (show iface))
              pure (file "o")
          pure ((iface, artifact), t)
        add built (n, item) = do
          unit <- case item of
            Object iface obj -> do
              unless (all (flip elem (map (unitName . fst) built)) (requirements iface)) (fail ("missing dependency of " ++ T.unpack n))
              case target of
                EmitC {} -> do
                  let dest = B.symbol n <.> "o"
                  copyFile obj (dir </> dest)
                  pure (iface, dest)
                _ -> pure (iface, obj)
            Source inner -> fst <$> compile built n inner Nothing
          pure (built ++ [unit])
    built <- foldM add [] graph
    (mainUnit, t) <- compile built home decls end
    case target of
      EmitC allocator stats _ -> emitRuntime dir allocator stats (built ++ [mainUnit])
      Executable allocator _ _ output -> do
        let units = built ++ [mainUnit]
            entry = dir </> "entry.c"
        writeFile entry (linkEntry (map fst units))
        files <- mapM getDataFileName ["runtime/main.c", "runtime/lib.c"]
        cc sanitize (allocatorFlags allocator ++ statsFlags ++ files ++ [entry] ++ map snd units ++ ["-o", output])
      _ -> pure ()
    pure t

linkEntry :: [Interface] -> String
linkEntry units =
  unlines $
    ["#include \"runtime.h\"", "const size_t alml_slots = " ++ show (maximum (1 : map frameSlots units)) ++ ";"]
      ++ ["extern V " ++ n ++ "_values; void " ++ n ++ "_init(void);" | n <- names]
      ++ ["V alml_entry(void) {"]
      ++ ["  " ++ n ++ "_init();" | n <- names]
      ++ ["  alml_release(" ++ n ++ "_values);" | n <- drop 1 (reverse names)]
      ++ ["  return " ++ B.symbol "$Main" ++ "_values;", "}"]
  where
    names = map (B.symbol . unitName) units
