module Ownership where

import CPS
import Control.Monad (foldM, unless)
import Core (Id)
import Data.IntMap.Strict qualified as M
import Data.IntSet qualified as S
import Data.List (mapAccumL)

-- True means the callee takes one owned reference.
type Modes = M.IntMap [Bool]

modes :: Modes -> Action -> [Id] -> [Bool]
modes table op xs = case op of
  Direct f -> M.findWithDefault owned f table
  Field _ -> borrowed
  Builtin _ -> borrowed
  _ -> owned
  where
    owned = map (const True) xs; borrowed = map (const False) xs

prepare :: Options -> Id -> Code -> Code
prepare opts f = go
  where
    go (Let i (Direct g) xs (Return j)) | directCalls opts, f == g, i == j = Loop xs
    go (Let i a xs (Return j)) | i == j, call a = Tail a xs
    go (Let i a xs b) =
      let body = go b
       in Let i a xs $ case (a, xs) of
            (Field j, [x]) | reuse opts -> reserve x (j + 1) body
            _ -> body
    go (Branch x gs a b) = Branch x gs (go a) (go b)
    go (Join j a b) = Join j (go a) (go b)
    go other = other
    call (Direct _) = True
    call Enter = True
    call _ = False
    -- Keep reset at the start of the straight-line prefix so recursive
    -- calls can reuse children. At a split, start a fresh search per arm.
    -- A path without a rebuild never acquires a token. Stop at joins.
    -- The projected slot gives a lower bound on the parent's width.
    reserve x minWidth = search id
      where
        search prefix code = case code of
          Let i (Build k) xs b
            | length xs >= minWidth,
              S.notMember x (live code) ->
                Reset x (length xs) (prefix (Let i (Rebuild x k) xs b))
          Let i a xs b | x `notElem` xs -> search (prefix . Let i a xs) b
          Reset y n b | x /= y -> search (prefix . Reset y n) b
          Branch y gs a b
            | branchReuse opts ->
                prefix (Branch y gs (search id a) (search id b))
          _ -> prefix code

-- Projection IDs are fresh. Only descendants of caller-protected arguments
-- can remain borrowed across a local jump.
borrowedIds :: Modes -> Function -> S.IntSet
borrowedIds table (Function f ps body) = go roots body
  where
    roots = S.fromList [p | (p, False) <- zip ps (M.findWithDefault [] f table)]
    go bs (Let i (Field _) [x] b) | S.member x bs = go (S.insert i bs) b
    go bs (Let _ _ _ b) = go bs b
    go bs (Reset _ _ b) = go bs b
    go bs (Branch _ _ a b) = go bs a <> go bs b
    go bs (Join _ a b) = go bs a <> go bs b
    go bs _ = bs

inferModes :: Options -> Modes -> Program -> Modes
inferModes opts imports fs
  | not (borrow opts) = initial True
  | otherwise = loop needs reusable
  where
    initial owned = imports <> M.fromList [(f, map (const owned) ps) | Function f ps _ <- fs]
    loop demand table =
      let inferred = M.fromList [(f, [S.member p used | p <- ps]) | fun@(Function f ps _) <- fs, let used = demand table fun]
          next = M.unionWith (zipWith (||)) table inferred
       in if table == next then table else loop demand next
    -- Borrowing the parent keeps a second reference to its projected
    -- child alive throughout the call. Propagate reset demand first so
    -- unrelated owned uses (e.g. returning a field) don't force ownership.
    reusable = if reuse opts then loop resets (initial False) else initial False
    resets table (Function self _ body) = go body
      where
        targets f xs = S.fromList [x | (x, True) <- zip xs (M.findWithDefault [] f table)]
        go (Reset x _ b) = S.insert x (go b)
        go (Let i (Field _) [x] b) =
          let used = go b in if S.member i used then S.insert x used else used
        go (Let _ (Direct f) xs b) = targets f xs <> go b
        go (Let _ _ _ b) = go b
        go (Tail (Direct f) xs) = targets f xs
        go (Loop xs) = targets self xs
        go (Branch _ _ a b) = go a <> go b
        go (Join _ a b) = go a <> go b
        go _ = S.empty
    needs table fun@(Function _ ps body) = go body
      where
        borrowed = borrowedIds table fun
        go (Let _ a xs b) = S.fromList [x | (x, True) <- zip xs (modes table a xs)] <> go b
        go (Branch _ _ a b) = go a <> go b
        go (Join _ a b) = go a <> go b
        go (Reset x _ b) = S.insert x (go b)
        go (Jump _ x _) = S.singleton x
        go (Return x) = S.singleton x
        go (Tail _ xs) = S.fromList xs
        -- A fresh loop argument cannot borrow from the previous iteration.
        go (Loop xs) = S.fromList [p | (p, x) <- zip ps xs, S.notMember x borrowed]
        go _ = S.empty

insertRC :: Modes -> Function -> Function
insertRC table fun@(Function f params body) = Function f params (dropDead (S.fromList params) (live body) (go body))
  where
    borrowed = borrowedIds table fun
    dropDead before after b = foldr Dec b (S.toList (before S.\\ (after <> borrowed)))
    transfer keep xs b =
      let step seen x = (S.insert x seen, [x | S.member x seen])
          (_, extra) = mapAccumL step (borrowed <> keep) xs
       in foldr Inc b (concat extra)
    go (Let i op xs b) =
      let args = zip xs (modes table op xs)
          readsOnly = S.fromList [x | (x, False) <- args]
          moves = [x | (x, True) <- args]
          after = live b
          rest = dropDead (S.insert i readsOnly) after (go b)
          -- A field of an owned parent must survive its release or reset.
          result = case op of
            Field _ | S.notMember i borrowed -> Inc i rest
            _ -> rest
       in transfer (after <> readsOnly) moves (Let i op xs result)
    go branch@(Branch i gs a b) = let arm c = dropDead (live branch) (live c) (go c) in Branch i gs (arm a) (arm b)
    go (Join i a b) = Join i (go a) (dropDead (S.singleton i) (live b) (go b))
    go (Reset x size b) = Reset x size (go b)
    go j@(Jump _ x saved) = transfer saved [x] j
    go t@(Tail _ xs) = transfer S.empty xs t
    go t@(Loop xs) = transfer S.empty [x | (x, True) <- zip xs (modes table (Direct f) xs)] t
    go r@(Return x) = transfer S.empty [x] r
    go c = c

-- Symbolically execute the linear instructions. Every branch must
-- independently account for all owned slots at its exit.
verify :: Modes -> Function -> Either String ()
verify table (Function f ps body) = walk roots M.empty initial M.empty body
  where
    args = zip ps (M.findWithDefault [] f table)
    roots = S.fromList [x | (x, False) <- args]
    initial = M.fromList [(x, 1 :: Int) | (x, True) <- args]
    ensure cond why = unless cond (Left ("function " ++ show f ++ ": " ++ why))
    consume refs x = case M.lookup x refs of
      Nothing -> Left ("invalid transfer " ++ show x)
      Just 1 -> Right (M.delete x refs)
      Just n -> Right (M.insert x (n - 1) refs)
    walk borrowed labels refs tokens code =
      let next rs = walk borrowed labels rs tokens
          valid rs x = ensure (M.member x rs || S.member x borrowed) ("invalid read " ++ show x)
          exit xs saved = do
            remaining <- foldM consume refs xs
            ensure (M.null tokens && remaining == M.fromList [(x, 1) | x <- S.toList (saved S.\\ borrowed)]) "unbalanced exit"
       in case code of
            Inc x b -> valid refs x >> next (M.insertWith (+) x 1 refs) b
            Dec x b -> consume refs x >>= \rs -> next rs b
            Reset x n b -> do
              rs <- consume refs x
              ensure (M.notMember x tokens) "duplicate token"
              walk borrowed labels rs (M.insert x n tokens) b
            Let i a xs b -> do
              case a of
                Close g -> ensure (maybe False ((> length xs) . length) (M.lookup g table)) "invalid partial application"
                Direct g -> ensure (M.member g table) "unknown target"
                _ -> pure ()
              let flags = modes table a xs
              ensure (length flags == length xs) "arity mismatch"
              rs <- foldM consume refs [x | (x, True) <- zip xs flags]
              mapM_ (valid rs) [x | (x, False) <- zip xs flags]
              ts <- case a of
                Rebuild x _ -> ensure (M.lookup x tokens == Just (length xs)) "missing or incompatible token" >> pure (M.delete x tokens)
                _ -> pure tokens
              ensure (M.notMember i rs && S.notMember i borrowed) "duplicate result"
              case (a, xs) of
                (Field _, [x]) | S.member x borrowed -> walk (S.insert i borrowed) labels rs ts b
                (Field _, [_]) -> case b of
                  Inc j rest | i == j -> walk borrowed labels (M.insert i 1 rs) ts rest
                  _ -> Left "unprotected field projection"
                (Field _, _) -> Left "invalid projection"
                _ -> walk borrowed labels (M.insert i 1 rs) ts b
            Branch x _ a b -> valid refs x >> next refs a >> next refs b
            Join i a b -> do
              let saved = S.delete i (live b)
              ensure (M.null tokens) "token at join"
              walk borrowed (M.insert i saved labels) refs tokens a
              next (M.fromList [(x, 1) | x <- S.toList (S.insert i saved S.\\ borrowed)]) b
            Jump j x saved -> ensure (M.lookup j labels == Just saved) "invalid continuation" >> exit [x] saved
            Return x -> exit [x] S.empty
            Loop xs -> do
              ensure (length xs == length ps && length args == length ps) "loop arity mismatch"
              let loopArgs = zip xs (map snd args)
              ensure (all (\(x, owned) -> owned || S.member x borrowed) loopArgs) "unprotected loop argument"
              exit [x | (x, True) <- loopArgs] S.empty
            Tail (Direct g) xs -> do
              ensure (fmap length (M.lookup g table) == Just (length xs)) "tail call arity mismatch"
              exit xs S.empty
            Tail Enter [g, x] -> exit [g, x] S.empty
            Tail _ _ -> Left "invalid tail call"
            Abort -> pure ()

ownership :: Options -> Program -> Either String (Modes, Program)
ownership opts = ownershipWithImports opts M.empty

ownershipWithImports :: Options -> Modes -> Program -> Either String (Modes, Program)
ownershipWithImports opts imports fs = do
  let prepared = [Function f ps (prepare opts f b) | Function f ps b <- fs]
      table = inferModes opts imports prepared
      result = map (insertRC table) prepared
  mapM_ (verify table) result
  pure (table, result)
