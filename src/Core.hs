module Core where

import Control.Monad
import Control.Monad.State.Strict
import Data.Map.Strict qualified as M
import Data.Set qualified as S
import Data.Text qualified as T
import Syntax

type Id = Int

data Type = TV Id | TC Name [Type] deriving (Show, Eq)

data Pattern = Any | Capture Id | Is Lit | Node Int [Pattern] | WholePayload Int Int Id deriving (Show)

data Core = Core Type Term deriving (Show)

data Term = Ref Id | Const Lit | Op Name [Core] | Pack Int [Core] | Apply Core Core | Lam Id Core | Rec [(Id, Core)] Core | Case Core [(Pattern, Core)] deriving (Show)

data Binding = Variable Id | Constructor Int | Primitive Name

data Scheme = Scheme [Id] Type Binding

type Env = M.Map Name Scheme

type Types = M.Map Name ([Id], Type)

type Sub = M.Map Id Type

type Check = StateT (Int, Sub) (Either String)

fresh :: Check Id
fresh = do (i, s) <- get; put (i + 1, s); pure i

new :: Check Type
new = TV <$> fresh

failure :: String -> Check a
failure = lift . Left

ftv :: Type -> S.Set Id
ftv (TV i) = S.singleton i
ftv (TC _ xs) = S.unions (map ftv xs)

subst :: Sub -> Type -> Type
subst s t@(TV i) = maybe t (subst s) (M.lookup i s)
subst s (TC n xs) = TC n (map (subst s) xs)

resolve :: Type -> Check Type
resolve t = gets (\(_, s) -> subst s t)

unify :: Type -> Type -> Check ()
unify a b = do
  x <- resolve a
  y <- resolve b
  case (x, y) of
    _ | x == y -> pure ()
    (TV i, t) | S.notMember i (ftv t) -> modify (\(k, s) -> (k, M.insert i t s))
    (_, TV _) | TC {} <- x -> unify y x
    (TC n xs, TC m ys) | n == m && length xs == length ys -> zipWithM_ unify xs ys
    _ -> failure ("cannot unify " ++ show x ++ " with " ++ show y)

arrow :: Type -> Type -> Type
arrow a b = TC "->" [a, b]

base :: Name -> Type
base n = TC n []

litType :: Lit -> Type
litType = base . \case I _ -> "int"; B _ -> "bool"; Ch _ -> "char"; Str _ -> "string"; U -> "unit"

typeOf :: Core -> Type
typeOf (Core t _) = t

instantiate :: Env -> Name -> Check (Type, Binding)
instantiate env n = case M.lookup n env of
  Nothing -> failure ("unknown name " ++ T.unpack n)
  Just (Scheme vs t b) -> do
    ts <- mapM (const new) vs
    pure (subst (M.fromList (zip vs ts)) t, b)

distinct :: [Name] -> Check ()
distinct ns = unless (length ns == S.size (S.fromList ns)) (failure "duplicate binding")

extend :: Bool -> Env -> [(Name, Id, Type)] -> Check Env
extend poly env vars = do
  distinct [n | (n, _, _) <- vars]
  s <- gets snd
  let fixed = S.unions [ftv (subst (foldr M.delete s vs) t) S.\\ S.fromList vs | Scheme vs t _ <- M.elems env]
      scheme (n, i, t) = let u = subst s t in (n, Scheme (if poly then S.toList (ftv u S.\\ fixed) else []) u (Variable i))
  pure (M.union (M.fromList (map scheme vars)) env)

translate :: Types -> M.Map Name Type -> Ty -> Check Type
translate types params = go
  where
    go (Param n) = maybe (failure "unbound type parameter") pure (M.lookup n params)
    go (Named n ts) = do
      xs <- mapM go ts
      case M.lookup n types of
        _ | n == "*" || n == "->" -> pure (TC n xs)
        Just (vs, t) | length vs == length xs -> do
          let paramsById = M.fromList (zip vs xs)
              replace v@(TV i) = M.findWithDefault v i paramsById
              replace (TC k args) = TC k (map replace args)
          pure (replace t)
        _ -> failure ("invalid type " ++ T.unpack n)

patternOf :: Types -> Env -> Type -> Pat -> Check (Pattern, [(Name, Id, Type)])
patternOf types env t = \case
  Typed p annotation -> do
    translate types M.empty annotation >>= unify t
    patternOf types env t p
  Wild -> pure (Any, [])
  Bind n -> do i <- fresh; pure (Capture i, [(n, i, t)])
  LitP l -> unify t (litType l) >> pure (Is l, [])
  TupleP ps -> do
    ts <- mapM (const new) ps
    unify t (TC "*" ts)
    nodes 0 ts ps
  ConP n ps -> do
    (u, b) <- instantiate env n
    case (b, u, ps) of
      (Constructor k, TC "->" [a, r], [p]) -> unify t r >> payload k a p
      (Constructor k, TC "->" [a, r], [p, q]) -> unify t r >> payload k a (TupleP [p, q])
      (Constructor _, TC "->" _, _) -> failure "missing constructor argument"
      (Constructor k, _, []) -> unify t u >> pure (Node k [], [])
      _ -> failure ("invalid constructor pattern " ++ show n)
  where
    -- Decide layout from the declared argument before unification. A generic
    -- constructor like SOME always has one slot, even at a product type.
    payload k a@(TC "*" fields) p = do
      (q, vars) <- patternOf types env a p
      case q of
        Node 0 parts -> pure (Node k parts, vars)
        Capture i -> pure (WholePayload k (length fields) i, vars)
        Any -> pure (Node k (map (const Any) fields), vars)
        _ -> failure "invalid product pattern"
    payload k a p = nodes k [a] [p]
    nodes k ts ps = do
      pairs <- zipWithM (patternOf types env) ts ps
      pure (Node k (map fst pairs), concatMap snd pairs)

infer :: Types -> Env -> Expr -> Check Core
infer types env = go
  where
    go (Literal l) = pure (Core (litType l) (Const l))
    go (Var n) = do
      (t, b) <- instantiate env n
      i <- fresh
      term <- case (b, t) of
        (Constructor k, TC "->" [a@(TC "*" fields), r]) -> do
          ids <- mapM (const fresh) fields
          let parts = zipWith (\ty' j -> Core ty' (Ref j)) fields ids
              arm = (Node 0 (map Capture ids), Core r (Pack k parts))
          pure (Lam i (Core r (Case (Core a (Ref i)) [arm])))
        (Variable j, _) -> pure (Ref j)
        (Constructor k, TC "->" [a, r]) -> pure (Lam i (Core r (Pack k [Core a (Ref i)])))
        (Constructor k, _) -> pure (Pack k [])
        (Primitive op, TC "->" [a, r]) -> pure (Lam i (Core r (Op op [Core a (Ref i)])))
        (Primitive op, _) -> pure (Op op [])
      pure (Core t term)
    go (Ann e ty') = do
      c <- go e
      translate types M.empty ty' >>= unify (typeOf c)
      pure c
    go (Tuple es) = do cs <- mapM go es; pure (Core (TC "*" (map typeOf cs)) (Pack 0 cs))
    go (Prim op es) = do
      cs <- mapM go es
      let input = base (if op == "^" then "string" else "int")
      mapM_ (unify input . typeOf) cs
      pure (Core (if op `elem` ["=", "<>", "<", ">", "<=", ">="] then base "bool" else input) (Op op cs))
    -- The common constructor application needs no intermediate tuple,
    -- including when optional compiler passes are disabled.
    go (App (Var n) (Tuple es))
      | Just (Scheme _ (TC "->" [TC "*" _, _]) (Constructor k)) <- M.lookup n env = do
          (ctor, _) <- instantiate env n
          cs <- mapM go es
          r <- new
          unify ctor (arrow (TC "*" (map typeOf cs)) r)
          pure (Core r (Pack k cs))
    go (App a b) = do
      f <- go a
      x <- go b
      r <- new
      unify (typeOf f) (arrow (typeOf x) r)
      pure (Core r (Apply f x))
    go (Lambda p e) = do
      t <- new
      i <- fresh
      (q, vs) <- patternOf types env t p
      env' <- extend False env vs
      body <- infer types env' e
      let r = typeOf body
      pure (Core (arrow t r) (Lam i (Core r (Case (Core t (Ref i)) [(q, body)]))))
    go (Match e arms) = do
      c <- go e
      r <- new
      bs <- forM arms $ \(p, b) -> do
        (q, vs) <- patternOf types env (typeOf c) p
        env' <- extend False env vs
        d <- infer types env' b
        unify r (typeOf d)
        pure (q, d)
      pure (Core r (Case c bs))
    go (Local [] e) = go e
    go (Local (d : ds) e) = do
      let next ts vs = infer ts vs (Local ds e)
      case d of
        Val p v -> do
          c <- go v
          (q, vs) <- patternOf types env (typeOf c) p
          env' <- extend True env vs
          b <- next types env'
          pure (Core (typeOf b) (Case c [(q, b)]))
        Fun fs -> do
          vs <- forM fs $ \(n, _, _) -> (n,,) <$> fresh <*> new
          localEnv <- extend False env vs
          defs <- forM (zip vs fs) $ \((_, i, t), (_, ps, b)) -> do
            c <- infer types localEnv (foldr Lambda b ps)
            unify t (typeOf c)
            pure (i, c)
          env' <- extend True env vs
          b <- next types env'
          pure (Core (typeOf b) (Rec defs b))
        Alias ps n rhs -> do
          distinct ps
          vs <- mapM (const fresh) ps
          t <- translate types (M.fromList (zip ps (map TV vs))) rhs
          next (M.insert n (vs, t) types) env
        Data groups -> do
          distinct [n | (_, n, _) <- groups]
          distinct [c | (_, _, cs) <- groups, (c, _) <- cs]
          defs <- forM groups $ \(ps, n, cs) -> do
            distinct ps
            vs <- mapM (const fresh) ps
            k <- fresh
            pure (ps, n, cs, vs, TC (n <> "#" <> T.pack (show k)) (map TV vs))
          let ts = M.union (M.fromList [(n, (vs, t)) | (_, n, _, vs, t) <- defs]) types
          entries <- forM defs $ \(ps, _, cs, vs, t) -> forM cs $ \(c, arg) -> do
            a <- traverse (translate ts (M.fromList (zip ps (map TV vs)))) arg
            k <- fresh
            pure (c, Scheme vs (maybe t (\x -> arrow x t) a) (Constructor k))
          next ts (M.union (M.fromList (concat entries)) env)

check :: Expr -> Either String Core
check e = do
  (c, (_, s)) <- runStateT (infer types env e) (10, M.empty)
  let zonk (Core t term) = Core (subst s t) $ case term of
        Case a bs -> Case (zonk a) [(p, zonk b) | (p, b) <- bs]
        Apply a b -> Apply (zonk a) (zonk b)
        Rec fs b -> Rec [(i, zonk f) | (i, f) <- fs] (zonk b)
        Lam i b -> Lam i (zonk b)
        Pack k xs -> Pack k (map zonk xs)
        Op n xs -> Op n (map zonk xs)
        x -> x
  pure (zonk c)
  where
    element = TV 0
    list x = TC "list" [x]
    types = M.fromList (("list", ([0], list element)) : [(n, ([], base n)) | n <- ["int", "bool", "unit", "string", "char"]])
    int = base "int"
    str = base "string"
    unit = base "unit"
    ch = base "char"
    env =
      M.fromList $
        [("nil", Scheme [0] (list element) (Constructor 1)), ("::", Scheme [0] (arrow (TC "*" [element, list element]) (list element)) (Constructor 2))]
          ++ [(n, Scheme [] (arrow x y) (Primitive n)) | (n, x, y) <- [("print", str, unit), ("Int.toString", int, str), ("size", str, int), ("ord", ch, int), ("chr", int, ch), ("str", ch, str), ("String.sub", TC "*" [str, int], ch), ("readFile", str, str), ("writeFile", TC "*" [str, str], unit), ("readLine", unit, str), ("CommandLine.arguments", unit, list str)]]
