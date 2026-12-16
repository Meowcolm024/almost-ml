module CPS where

import Control.Monad (forM_)
import Control.Monad.State.Strict
import Core
import Data.IntMap.Strict qualified as M
import Data.IntSet qualified as S
import Syntax

data Options = Options {simplify :: Bool, inline :: Bool, borrow :: Bool, reuse :: Bool} deriving (Show)

defaults :: Options
defaults = Options True True True True

data Action = Lit Lit | Build Int | Field Int | Builtin Name | Close Id | Direct Id | Enter | Rebuild Id Int deriving (Show, Eq)

data Test = Tag Int | Equals Lit deriving (Show)

type Guard = [([Int], Test)]

data Code = Let Id Action [Id] Code | Branch Id Guard Code Code | Join Id Code Code | Jump Id Id S.IntSet | Return Id | Tail Action [Id] | Abort | Inc Id Code | Dec Id Code | Reset Id Int Code deriving (Show)

data Function = Function Id [Id] Code deriving (Show)

type Program = [Function]

type BuildM = State (Int, Program)

data Place = LocalVar Id | Known Id [Id] Int

type Scope = M.IntMap Place

type K = Id -> BuildM Code

unique :: BuildM Id
unique = do (i, fs) <- get; put (i - 1, fs); pure i

emit :: Action -> [Id] -> K -> BuildM Code
emit a xs k = do i <- unique; Let i a xs <$> k i

place :: Scope -> Id -> Place
place env i = M.findWithDefault (LocalVar i) i env

inputs :: Place -> [Id]
inputs (LocalVar i) = [i]
inputs (Known _ xs _) = xs

free :: Core -> S.IntSet
free (Core _ t) = case t of
  Ref i -> S.singleton i
  Const _ -> S.empty
  Op _ xs -> S.unions (map free xs)
  Pack _ xs -> S.unions (map free xs)
  Apply f x -> free f <> free x
  Lam i b -> S.delete i (free b)
  Rec fs b -> S.unions (free b : map (free . snd) fs) S.\\ S.fromList (map fst fs)
  Case e bs -> free e <> S.unions [free b S.\\ bound p | (p, b) <- bs]
  where
    bound (Capture i) = S.singleton i
    bound (Node _ ps) = S.unions (map bound ps)
    bound _ = S.empty

live :: Code -> S.IntSet
live = \case
  Let i _ xs b -> S.fromList xs <> S.delete i (live b)
  Branch i _ a b -> S.insert i (live a <> live b)
  Join i a b -> live a <> S.delete i (live b)
  Jump _ x xs -> S.insert x xs
  Return i -> S.singleton i
  Tail _ xs -> S.fromList xs
  Abort -> S.empty
  Inc i b -> S.insert i (live b)
  Dec i b -> S.insert i (live b)
  Reset i _ b -> S.insert i (live b)

-- Only coalesce arguments when the intervening match cannot fail.
splitLam :: Core -> ([Id], Core)
splitLam (Core _ (Lam i (Core _ (Case (Core _ (Ref j)) [(p, b)])))) | i == j, Just x <- arg p = let (xs, c) = splitLam b in (x : xs, c)
  where
    arg (Capture x) = Just x; arg Any = Just i; arg _ = Nothing
splitLam (Core _ (Lam i b)) = ([i], b)
splitLam b = ([], b)

tests :: Pattern -> Guard
tests (Is l) = [([], Equals l)]
tests (Node k ps) = [([], Tag k) | k /= 0] ++ [(i : path, t) | (i, p) <- zip [0 ..] ps, (path, t) <- tests p]
tests _ = []

project :: Scope -> Id -> Pattern -> (Scope -> BuildM Code) -> BuildM Code
project env x (Capture i) k = k (M.insert i (LocalVar x) env)
project env x (Node _ ps) k = foldr step k (zip [0 ..] ps) env
  where
    step (_, Any) next s = next s
    step (_, Is _) next s = next s
    step (j, p) next s = emit (Field j) [x] (\v -> project s v p next)
project env _ _ k = k env

-- If every exit calls the same non-recursive local function, pass the
-- selected argument to one local continuation instead of allocating it.
tailArguments :: Id -> Core -> Maybe Core
tailArguments f (Core _ (Apply (Core _ (Ref g)) x))
  | f == g, S.notMember f (free x) = Just x
tailArguments f (Core _ (Case x arms))
  | S.notMember f (free x) = do
      bs <- traverse (traverse (tailArguments f)) arms
      case bs of
        (_, b) : _ -> pure (Core (typeOf b) (Case x bs))
        [] -> Nothing
tailArguments _ _ = Nothing

reachable :: Program -> Program
reachable fs = [fun | fun@(Function f _ _) <- fs, S.member f used]
  where
    edges = M.fromList [(f, refs b) | Function f _ b <- fs]
    used = visit S.empty [0]
    visit seen [] = seen
    visit seen (i : is)
      | S.member i seen = visit seen is
      | otherwise = visit (S.insert i seen) (M.findWithDefault [] i edges ++ is)
    refs (Let _ a _ b) = case a of
      Close i -> i : refs b
      Direct i -> i : refs b
      _ -> refs b
    refs (Branch _ _ a b) = refs a ++ refs b
    refs (Join _ a b) = refs a ++ refs b
    refs _ = []

lower :: Options -> Core -> Program
lower opts root = let (body, (_, fs)) = runState (compile M.empty root (pure . Return)) (-1, []) in reachable (Function 0 [] (opt body) : fs)
  where
    opt = if simplify opts then optimize else id
    compile :: Scope -> Core -> K -> BuildM Code
    compile env c@(Core _ term) k = case term of
      Ref i -> case place env i of
        LocalVar x -> k x
        Known f caps _ -> emit (Close f) caps k
      Const l -> emit (Lit l) [] k
      Pack tag es -> args es (\xs -> emit (Build tag) xs k)
      Op n es -> args es (\xs -> emit (Builtin n) xs k)
      Lam {} -> do
        f <- unique
        let caps = captures (free c)
        define env caps (f, c)
        emit (Close f) caps k
      Rec [(f, v)] b
        | inline opts,
          S.notMember f (free v),
          Just arg <- tailArguments f b ->
            go (Core (typeOf b) (Apply v arg)) k
      Rec fs b -> do
        let caps = captures (S.unions (map (free . snd) fs) S.\\ S.fromList (map fst fs))
            scope = M.union (M.fromList [(f, Known f caps (length (fst (splitLam v)))) | (f, v) <- fs]) env
        forM_ fs (define scope caps)
        compile scope b k
      Apply (Core _ (Lam i b)) a | inline opts -> go a (\v -> compile (M.insert i (LocalVar v) env) b k)
      Apply f a -> case spine c [] of
        (i, es) | Just (Known target caps arity) <- M.lookup i env, length es == arity -> args es (\xs -> emit (Direct target) (caps ++ xs) k)
        _ -> go f (\v -> go a (\x -> emit Enter [v, x] k))
      Case e arms -> go e $ \v -> do
        let arm next (p, b) rest = do
              yes <- project env v p (\s -> compile s b next)
              case tests p of
                [] -> pure yes
                gs -> Branch v gs yes <$> rest
            select next = foldr (arm next) (pure Abort) arms
        case arms of
          [_] -> select k
          _ -> do
            j <- unique
            cont <- k j
            case cont of
              Return x | x == j -> select k
              _ -> do
                let saved = S.delete j (live cont)
                body <- select (\x -> pure (Jump j x saved))
                pure (Join j body cont)
      where
        go = compile env
        args [] next = next []
        args (a : as) next = go a (\x -> args as (next . (x :)))
        captures ids = S.toList (S.fromList (concatMap (inputs . place env) (S.toList ids)))
        define scope caps (f, v) = do
          let (params, b) = splitLam v
          body <- compile scope b (pure . Return)
          modify (\(i, fs) -> (i, Function f (caps ++ params) (opt body) : fs))
        spine (Core _ (Apply f a)) es = spine f (a : es)
        spine (Core _ (Ref i)) es = (i, es)
        spine _ _ = (0, [])

-- Track pure definitions and substitute known projections. Calls and
-- primitives may diverge or raise a runtime fault even with dead results.
optimize :: Code -> Code
optimize = go M.empty M.empty
  where
    go defs aliases code =
      let sub i = M.findWithDefault i i aliases
          recur = go defs aliases
          decide i ([], Tag k) | Just (Build j, _) <- M.lookup i defs = Just (j == k)
          decide i ([], Equals l) | Just (Lit m, _) <- M.lookup i defs = Just (l == m)
          decide i (j : js, t) | Just (Build _, xs) <- M.lookup i defs, x : _ <- drop j xs = decide x (js, t)
          decide _ _ = Nothing
       in case code of
            Let i a xs b ->
              let ys = map sub xs
               in case (a, ys) of
                    (Field j, [x]) | Just (Build _, zs) <- M.lookup x defs, z : _ <- drop j zs -> go defs (M.insert i z aliases) b
                    _ ->
                      let body = go (M.insert i (a, ys) defs) aliases b
                       in if pureOp a && S.notMember i (live body) then body else Let i a ys body
            Branch x gs a b -> case traverse (decide (sub x)) gs of
              Just flags -> recur (if and flags then a else b)
              Nothing -> Branch (sub x) gs (recur a) (recur b)
            Join j a b ->
              let body = recur b; saved = S.delete j (live body)
               in case body of
                    Return i | i == j -> rewrite j Return (recur a)
                    _ -> Join j (rewrite j (\x -> Jump j x saved) (recur a)) body
            Jump j x xs -> Jump j (sub x) (S.map sub xs)
            Return x -> Return (sub x)
            other -> other
    pureOp (Builtin _) = False
    pureOp (Direct _) = False
    pureOp Enter = False
    pureOp _ = True
    rewrite j f = walk
      where
        walk (Jump n x _) | j == n = f x
        walk (Let i a xs b) = Let i a xs (walk b)
        walk (Branch x gs a b) = Branch x gs (walk a) (walk b)
        walk (Join n a b) =
          let cont = walk b
              saved = S.delete n (live cont)
           in Join n (rewrite n (\x -> Jump n x saved) (walk a)) cont
        walk b = b
