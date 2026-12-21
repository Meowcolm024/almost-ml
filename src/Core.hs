module Core where

import Control.Monad
import Control.Monad.State.Strict
import Data.Map.Strict qualified as M
import Data.Set qualified as S
import Data.Text qualified as T
import Syntax

type Id = Int

data Type = TV Id | TC Name [Type] deriving (Show, Read, Eq)

data Pattern = Any | Capture Id | Is Lit | Node Int [Pattern] | WholePayload Int Int Id deriving (Show, Read)

data Core = Core Type Term deriving (Show, Read)

data Term = Ref Id | Const Lit | Op Name [Core] | Pack Int [Core] | Apply Core Core | Lam Id Core | Rec [(Id, Core)] Core | Case Core [(Pattern, Core)] deriving (Show, Read)

data Binding = Variable Id | ValueConstructor Int Bool | Constructor Int Int | Primitive Name deriving (Show, Read)

data Scheme = Scheme [Id] Type Binding deriving (Show, Read)

type Env = M.Map Name Scheme

type Types = M.Map Name ([Id], Type)

type Sub = M.Map Id Type

type Check = StateT (Int, Sub, Name) (Either String)

fresh :: Check Id
fresh = do (i, s, u) <- get; put (i + 1, s, u); pure i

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
resolve t = gets (\(_, s, _) -> subst s t)

unify :: Type -> Type -> Check ()
unify a b = do
  x <- resolve a
  y <- resolve b
  case (x, y) of
    _ | x == y -> pure ()
    (TV i, t) | S.notMember i (ftv t) -> modify (\(k, s, u) -> (k, M.insert i t s, u))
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
    pure (replaceTypes (M.fromList (zip vs ts)) t, b)

-- Imported variables and their replacements use independent ID spaces.
replaceTypes :: Sub -> Type -> Type
replaceTypes sub t@(TV i) = M.findWithDefault t i sub
replaceTypes sub (TC n xs) = TC n (map (replaceTypes sub) xs)

distinct :: [Name] -> Check ()
distinct ns = unless (length ns == S.size (S.fromList ns)) (failure "duplicate binding")

extend :: Bool -> Env -> [(Name, Id, Type)] -> Check Env
extend poly env vars = do
  distinct [n | (n, _, _) <- vars]
  s <- gets (\(_, sub, _) -> sub)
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
      (Constructor k _, TC "->" [a, r], [p]) -> unify t r >> payload k a p
      (Constructor k _, TC "->" [a, r], [p, q]) -> unify t r >> payload k a (TupleP [p, q])
      (Constructor _ _, TC "->" _, _) -> failure "missing constructor argument"
      (Constructor k _, _, []) -> unify t u >> pure (Node k [], [])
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
      let construct k flatten = case t of
            TC "->" [a@(TC "*" fields), r] | flatten -> do
              ids <- mapM (const fresh) fields
              let parts = zipWith (\ty' j -> Core ty' (Ref j)) fields ids
                  arm = (Node 0 (map Capture ids), Core r (Pack k parts))
              pure (Lam i (Core r (Case (Core a (Ref i)) [arm])))
            TC "->" [a, r] -> pure (Lam i (Core r (Pack k [Core a (Ref i)])))
            _ -> pure (Pack k [])
      term <- case (b, t) of
        (Constructor k _, _) -> construct k True
        (ValueConstructor k flat, _) -> construct k flat
        (Variable j, _) -> pure (Ref j)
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
      | Just (Scheme _ (TC "->" [TC "*" _, _]) (Constructor k _)) <- M.lookup n env = do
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
    go (Local ds e) =
      fst
        <$> declarations
          (Bindings types env S.empty)
          ds
          ( \bs -> do
              let scope = overlay bs (Bindings types env S.empty)
              (,()) <$> infer (typeNames scope) (valueNames scope) e
          )

-- Flat qualified keys retain lexical shadowing. A new structure replaces
-- the complete old namespace, even when the new structure is empty.
data Bindings = Bindings {typeNames :: Types, valueNames :: Env, structures :: S.Set Name} deriving (Show, Read)

emptyBindings :: Bindings
emptyBindings = Bindings M.empty M.empty S.empty

overlay :: Bindings -> Bindings -> Bindings
overlay (Bindings ts vs ns) (Bindings ts' vs' ns') =
  let visible k = not (any (\n -> (n <> ".") `T.isPrefixOf` k) (S.toList ns))
      merge :: M.Map Name a -> M.Map Name a -> M.Map Name a
      merge a b = M.union a (M.filterWithKey (\k _ -> visible k) b)
   in Bindings (merge ts ts') (merge vs vs') (ns <> S.filter visible ns')

qualify :: Name -> Bindings -> Bindings
qualify n (Bindings ts vs ns) =
  let prefix x = n <> "." <> x
   in Bindings (M.mapKeys prefix ts) (M.mapKeys prefix vs) (S.insert n (S.map prefix ns))

contents :: Bindings -> Name -> Check Bindings
contents (Bindings ts vs ns) n = do
  let strip k = T.stripPrefix (n <> ".") k
      select :: M.Map Name a -> M.Map Name a
      select m = M.fromList [(k, v) | (q, v) <- M.toList m, Just k <- [strip q]]
      result = Bindings (select ts) (select vs) (S.fromList [k | q <- S.toList ns, Just k <- [strip q]])
  unless (S.member n ns || not (M.null (typeNames result) && M.null (valueNames result))) (failure ("unknown structure " ++ T.unpack n))
  pure result

declarations :: Bindings -> [Decl] -> (Bindings -> Check (Core, a)) -> Check (Core, a)
declarations = elaborate M.empty

type Signatures = M.Map Name (Maybe Bindings -> Check Bindings)

-- Resolve paths in the signature's lexical environment. Abstract specs
-- pick up the actual type function, so transparent matching creates no stamps.
contract :: Signatures -> Bindings -> Sig -> Maybe Bindings -> Check Bindings
contract sigs _ (NamedSig n) actual = case M.lookup n sigs of
  Nothing -> failure ("unknown signature " ++ T.unpack n)
  Just match -> match actual
contract sigs outer (Specs specs) actual = foldM step emptyBindings specs
  where
    required n = maybe (failure ("missing signature member " ++ T.unpack n)) pure
    unique n present = when present (failure ("duplicate specification " ++ T.unpack n))
    variables (Param n) = S.singleton n
    variables (Named _ xs) = S.unions (map variables xs)
    step exposed spec = do
      let scope = overlay exposed outer
      case spec of
        TypeSpec ps n rhs -> do
          distinct ps
          unique n (M.member n (typeNames exposed))
          vs <- mapM (const fresh) ps
          let parameters = M.fromList (zip ps (map TV vs))
          equation <- traverse (translate (typeNames scope) parameters) rhs
          t <- case actual of
            Nothing -> do
              stamp <- fresh
              pure (maybe (TC ("$spec" <> T.pack (show stamp)) (map TV vs)) id equation)
            Just bs -> do
              (ids, ty') <- required n (M.lookup n (typeNames bs))
              unless (length ps == length ids) (failure "signature type arity mismatch")
              let real = replaceTypes (M.fromList (zip ids (map TV vs))) ty'
              forM_ equation $ \expected -> unless (expected == real) (failure ("signature type mismatch: " ++ T.unpack n))
              pure real
          pure exposed {typeNames = M.insert n (vs, t) (typeNames exposed)}
        DataSpec ps n cs -> do
          distinct (map fst cs)
          withType <- step exposed (TypeSpec ps n Nothing)
          (vs, t) <- required n (M.lookup n (typeNames withType))
          let parameters = M.fromList (zip ps (map TV vs))
              ts = typeNames (overlay withType outer)
          members <- forM cs $ \(c, payload) -> do
            unique c (M.member c (valueNames exposed))
            arg <- traverse (translate ts parameters) payload
            let expected = maybe t (flip arrow t) arg
            tag <- case actual of
              Nothing -> fresh
              Just bs -> case M.lookup c (valueNames bs) of
                Just (Scheme ids ty' (Constructor k count))
                  | count == length cs,
                    length ids == length vs,
                    replaceTypes (M.fromList (zip ids (map TV vs))) ty' == expected ->
                      pure k
                _ -> failure ("signature constructor mismatch: " ++ T.unpack c)
            pure (c, Scheme vs expected (Constructor tag (length cs)))
          pure withType {valueNames = M.union (M.fromList members) (valueNames exposed)}
        ValueSpec n ty' -> do
          unique n (M.member n (valueNames exposed))
          let ps = S.toList (variables ty')
          vs <- mapM (const fresh) ps
          expected <- translate (typeNames scope) (M.fromList (zip ps (map TV vs))) ty'
          value <- case actual of
            Nothing -> Variable <$> fresh
            Just bs -> do
              (provided, binding) <- instantiate (valueNames bs) n
              -- Only the implementation may be instantiated during subsumption.
              let rigid i = base ("$rigid" <> T.pack (show i))
              unify provided (replaceTypes (M.fromList [(i, rigid i) | i <- vs]) expected)
              let flat = case provided of TC "->" [TC "*" _, _] -> True; _ -> False
              pure (case binding of Constructor k _ -> ValueConstructor k flat; other -> other)
          pure exposed {valueNames = M.insert n (Scheme vs expected value) (valueNames exposed)}
        StructSpec n sg -> do
          unique n (S.member n (structures exposed))
          inner <- traverse (flip contents n) actual >>= contract sigs scope sg
          pure (overlay (qualify n inner) exposed)

elaborate :: Signatures -> Bindings -> [Decl] -> (Bindings -> Check (Core, a)) -> Check (Core, a)
elaborate initial outer ds finish = walk initial emptyBindings ds
  where
    walk _ bs [] = finish bs
    walk sigs bs (d : rest) = do
      let scope@(Bindings types env _) = overlay bs outer
          next additions = walk sigs (overlay additions bs) rest
          members vars vs = emptyBindings {valueNames = M.restrictKeys vs (S.fromList [n | (n, _, _) <- vars])}
      case d of
        Val p v -> do
          c <- infer types env v
          (q, vs) <- patternOf types env (typeOf c) p
          env' <- extend True env vs
          let additions = members vs env'
          case (q, c) of
            (Capture _, Core _ (Ref j)) -> do
              let alias (Scheme ids t _) = Scheme ids t (Variable j)
              next additions {valueNames = M.map alias (valueNames additions)}
            _ -> do
              (b, out) <- next additions
              let term = case (q, c) of
                    (Capture i, Core _ Lam {}) -> Rec [(i, c)] b
                    _ -> Case c [(q, b)]
              pure (Core (typeOf b) term, out)
        Fun fs -> do
          vs <- forM fs $ \(n, _, _) -> (n,,) <$> fresh <*> new
          localEnv <- extend False env vs
          defs <- forM (zip vs fs) $ \((_, i, t), (_, ps, b)) -> do
            c <- infer types localEnv (foldr Lambda b ps)
            unify t (typeOf c)
            pure (i, c)
          env' <- extend True env vs
          (b, out) <- next (members vs env')
          pure (Core (typeOf b) (Rec defs b), out)
        Alias ps n rhs -> do
          distinct ps
          vs <- mapM (const fresh) ps
          t <- translate types (M.fromList (zip ps (map TV vs))) rhs
          next emptyBindings {typeNames = M.singleton n (vs, t)}
        Data groups -> do
          distinct [n | (_, n, _) <- groups]
          distinct [c | (_, _, cs) <- groups, (c, _) <- cs]
          defs <- forM groups $ \(ps, n, cs) -> do
            distinct ps
            vs <- mapM (const fresh) ps
            k <- fresh
            home <- gets (\(_, _, u) -> u)
            pure (ps, n, cs, vs, TC (home <> n <> "#" <> T.pack (show k)) (map TV vs))
          let ts = M.union (M.fromList [(n, (vs, t)) | (_, n, _, vs, t) <- defs]) types
          entries <- forM defs $ \(ps, _, cs, vs, t) -> forM cs $ \(c, arg) -> do
            a <- traverse (translate ts (M.fromList (zip ps (map TV vs)))) arg
            k <- fresh
            pure (c, Scheme vs (maybe t (\x -> arrow x t) a) (Constructor k (length cs)))
          next (Bindings (M.restrictKeys ts (S.fromList [n | (_, n, _) <- groups])) (M.fromList (concat entries)) S.empty)
        Signature n sg -> do
          let match = contract sigs scope sg
          void (match Nothing)
          walk (M.insert n match sigs) bs rest
        Structure n constraint rhs -> do
          let expose actual = maybe (pure actual) (\sg -> contract sigs scope sg (Just actual)) constraint >>= next . qualify n
          case rhs of
            Left source -> contents scope source >>= expose
            Right inner -> elaborate sigs scope inner expose
        Unpack n inner -> elaborate sigs scope inner (\allNames -> contents allNames n >>= next)
        Open names ->
          foldM
            ( \acc n -> do
                opened <- contents scope n
                pure (overlay opened acc)
            )
            emptyBindings
            names
            >>= next

check :: Expr -> Either String Core
check e = do
  (c, (_, s, _)) <- runStateT (infer (typeNames builtins) (valueNames builtins) e) (10, M.empty, "")
  pure (resolveCore s c)

resolveCore :: Sub -> Core -> Core
resolveCore s =
  let zonk (Core t term) = Core (subst s t) $ case term of
        Case a bs -> Case (zonk a) [(p, zonk b) | (p, b) <- bs]
        Apply a b -> Apply (zonk a) (zonk b)
        Rec fs b -> Rec [(i, zonk f) | (i, f) <- fs] (zonk b)
        Lam i b -> Lam i (zonk b)
        Pack k xs -> Pack k (map zonk xs)
        Op n xs -> Op n (map zonk xs)
        x -> x
   in zonk

builtins :: Bindings
builtins = Bindings types env S.empty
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
        [("nil", Scheme [0] (list element) (Constructor 1 2)), ("::", Scheme [0] (arrow (TC "*" [element, list element]) (list element)) (Constructor 2 2))]
          ++ [(n, Scheme [] (arrow x y) (Primitive (if n == "StringPrim.sub" then "String.sub" else n))) | (n, x, y) <- [("print", str, unit), ("Int.toString", int, str), ("size", str, int), ("ord", ch, int), ("chr", int, ch), ("str", ch, str), ("StringPrim.sub", TC "*" [str, int], ch), ("readFile", str, str), ("writeFile", TC "*" [str, str], unit), ("readLine", unit, str), ("CommandLine.arguments", unit, list str)]]
