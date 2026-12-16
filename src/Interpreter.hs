module Interpreter where

import Core
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as C
import Data.Char (chr, ord)
import Data.IntMap.Lazy qualified as M
import Data.Text qualified as T
import Data.Text.Encoding qualified as E
import Syntax
import System.IO (stdin)

data Value = Scalar Lit | Object Int [Value] | Closure Id Core Values

type Values = M.IntMap Value

matches :: Values -> Pattern -> Value -> Maybe Values
matches env Any _ = Just env
matches env (Capture i) v = Just (M.insert i v env)
matches env (Is l) (Scalar v) | l == v = Just env
matches env (WholePayload k _ i) (Object j vs) | k == j = Just (M.insert i (Object 0 vs) env)
matches env (Node k ps) (Object j vs) | k == j = foldl step (Just env) (zip ps vs)
  where
    step m (p, v) = m >>= \s -> matches s p v
matches _ _ _ = Nothing

interpret :: [String] -> Core -> IO ()
interpret args program = eval M.empty program >> pure ()
  where
    eval env (Core _ term) = case term of
      Const l -> pure (scalar l)
      Ref i -> maybe (fail "unbound core variable") pure (M.lookup i env)
      Pack k xs -> Object k <$> mapM (eval env) xs
      Op n xs -> mapM (eval env) xs >>= primitive args n
      Lam i b -> pure (Closure i b env)
      Apply f x -> do
        Closure i body saved <- eval env f
        v <- eval env x
        eval (M.insert i v saved) body
      Rec fs b -> let rec = M.union (M.fromList [(i, Closure j body rec) | (i, Core _ (Lam j body)) <- fs]) env in eval rec b
      Case x arms -> do
        v <- eval env x
        case [(s, b) | (p, b) <- arms, Just s <- [matches env p v]] of
          [] -> fail "match failure"
          (s, b) : _ -> eval s b

scalar :: Lit -> Value
scalar (I x) = Scalar (I (wrapInt x))
scalar x = Scalar x

primitive :: [String] -> Name -> [Value] -> IO Value
primitive args n vs = case (n, vs) of
  ("~", [Scalar (I a)]) -> number (-a)
  ("Int.toString", [Scalar (I a)]) -> string (T.replace "-" "~" (T.pack (show a)))
  ("ord", [Scalar (Ch c)]) -> number (toInteger (ord c))
  ("chr", [Scalar (I a)]) | a >= 0 && a < 256 -> pure (Scalar (Ch (chr (fromInteger a))))
  ("str", [Scalar (Ch c)]) -> string (T.singleton c)
  ("size", [Scalar (Str s)]) -> number (toInteger (T.length s))
  ("String.sub", [Object _ [Scalar (Str s), Scalar (I i)]]) | i >= 0 && i < toInteger (T.length s) -> pure (Scalar (Ch (T.index s (fromInteger i))))
  ("^", [Scalar (Str a), Scalar (Str b)]) -> string (a <> b)
  ("print", [Scalar (Str s)]) -> C.putStr (encode s) >> unit
  ("readLine", _) -> do
    let loop acc = do
          byte <- BS.hGet stdin 1
          case C.uncons byte of
            Nothing -> pure acc
            Just (c, _)
              | c == '\n' -> pure (c : acc)
              | otherwise -> loop (c : acc)
    loop [] >>= string . T.pack . reverse
  ("readFile", [Scalar (Str f)]) -> BS.readFile (T.unpack (E.decodeUtf8 (encode f))) >>= string . E.decodeLatin1
  ("writeFile", [Object _ [Scalar (Str f), Scalar (Str s)]]) -> BS.writeFile (T.unpack (E.decodeUtf8 (encode f))) (encode s) >> unit
  ("CommandLine.arguments", _) -> pure (foldr (\a b -> Object 2 [Scalar (Str (E.decodeLatin1 (E.encodeUtf8 (T.pack a)))), b]) (Object 1 []) args)
  (_, [Scalar (I a), Scalar (I b)]) -> case n of
    "+" -> number (a + b)
    "-" -> number (a - b)
    "*" -> number (a * b)
    "div" -> number (a `div` b)
    "mod" -> number (a `mod` b)
    "=" -> boolean (a == b)
    "<>" -> boolean (a /= b)
    "<" -> boolean (a < b)
    ">" -> boolean (a > b)
    "<=" -> boolean (a <= b)
    ">=" -> boolean (a >= b)
    _ -> bad
  _ -> bad
  where
    encode = C.pack . T.unpack
    unit = pure (Scalar U)
    string = pure . Scalar . Str
    boolean = pure . Scalar . B
    number x = pure $! scalar (I x)
    bad = fail ("invalid primitive arguments: " ++ T.unpack n)
