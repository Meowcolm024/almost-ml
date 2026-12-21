module Syntax where

import Control.Monad (guard, void)
import Control.Monad.Combinators.Expr
import Data.Char (isAlphaNum, isLetter, isUpper, ord)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as E
import Data.Void (Void)
import Text.Megaparsec
import Text.Megaparsec.Char
import Text.Megaparsec.Char.Lexer qualified as L

type Parser = Parsec Void Text

type Name = Text

data Lit = I Integer | B Bool | U | Ch Char | Str Text deriving (Show, Read, Eq, Ord)

data Pat = Wild | Bind Name | LitP Lit | TupleP [Pat] | ConP Name [Pat] | Typed Pat Ty deriving (Show)

data Ty = Param Name | Named Name [Ty] deriving (Show)

data Sig = NamedSig Name | Specs [Spec] deriving (Show)

data Spec = ValueSpec Name Ty | TypeSpec [Name] Name (Maybe Ty) | DataSpec [Name] Name [(Name, Maybe Ty)] | StructSpec Name Sig deriving (Show)

data Decl = Val Pat Expr | Fun [(Name, [Pat], Expr)] | Data [([Name], Name, [(Name, Maybe Ty)])] | Alias [Name] Name Ty | Structure Name (Maybe Sig) (Either Name [Decl]) | Signature Name Sig | Unpack Name [Decl] | Open [Name] deriving (Show)

data Expr = Var Name | Literal Lit | App Expr Expr | Lambda Pat Expr | Tuple [Expr] | Prim Name [Expr] | Match Expr [(Pat, Expr)] | Local [Decl] Expr | Ann Expr Ty deriving (Show)

spaceML :: Parser ()
spaceML = L.space space1 empty (L.skipBlockCommentNested "(*" "*)")

sym :: Text -> Parser Text
sym = L.symbol spaceML

identRest :: Parser Char
identRest = alphaNumChar <|> oneOf ("_'." :: String)

kw :: Text -> Parser ()
kw w = void (L.lexeme spaceML (try (string w <* notFollowedBy identRest)))

name :: Parser Name
name = L.lexeme spaceML $ try $ do
  n <- T.cons <$> (letterChar <|> char '_') <*> (T.pack <$> many identRest)
  guard (all validName (T.splitOn "." n))
  pure n

validName :: Name -> Bool
validName n = case T.uncons n of
  Just (c, rest) -> (isLetter c || c == '_') && T.all (\a -> isAlphaNum a || a == '_' || a == '\'') rest && not (elem n (T.words "val fun and datatype type of let in end case fn if then else true false div mod andalso orelse structure struct open signature sig functor _"))
  Nothing -> False

par :: Parser a -> Parser a
par = between (sym "(") (sym ")")

comma :: Parser a -> Parser [a]
comma p = sepBy p (sym ",")

quoted :: Parser String
quoted = L.lexeme spaceML (char '"' *> manyTill L.charLiteral (char '"'))

chainr1 :: Parser a -> Parser (a -> a -> a) -> Parser a
chainr1 item op = makeExprParser item [[InfixR op]]

param :: Parser Name
param = sym "'" *> shortName

shortName :: Parser Name
shortName = do
  n <- name
  guard (not (T.any (== '.') n))
  pure n

ty :: Parser Ty
ty = chainr1 productTy ((\a b -> Named "->" [a, b]) <$ sym "->")
  where
    productTy = collapse (Named "*") <$> sepBy1 simple (sym "*")
    simple = do
      t <- Param <$> param <|> flip Named [] <$> name <|> (par (comma ty) >>= \case [a] -> pure a; xs -> flip Named xs <$> name)
      foldl (\a n -> Named n [a]) t <$> many name

collapse :: ([a] -> a) -> [a] -> a
collapse _ [x] = x
collapse f xs = f xs

literal :: Parser Lit
literal = choice [B True <$ kw "true", B False <$ kw "false", Str . E.decodeLatin1 . E.encodeUtf8 . T.pack <$> quoted, sym "#" *> (quoted >>= \case [c] | ord c < 256 -> pure (Ch c); _ -> fail "expected one byte character"), try (I . wrapInt <$> (option id (negate <$ sym "~") <*> L.lexeme spaceML L.decimal))]

wrapInt :: Integer -> Integer
wrapInt x = (x + 2 ^ (62 :: Int)) `mod` 2 ^ (63 :: Int) - 2 ^ (62 :: Int)

pat :: Parser Pat
pat = chainr1 piece ((\a b -> ConP "::" [a, b]) <$ sym "::")
  where
    piece =
      atomP >>= \case
        ConP c [] -> ConP c <$> option [] ((: []) <$> atomP)
        p -> pure p

atomP :: Parser Pat
atomP = choice [Wild <$ kw "_", LitP <$> literal, par (collapse tuple <$> comma annotated), foldr (\a b -> ConP "::" [a, b]) (ConP "nil" []) <$> between (sym "[") (sym "]") (comma pat), classify <$> name]
  where
    annotated = do
      p <- pat
      option p (Typed p <$> (sym ":" *> ty))
    tuple [] = LitP U
    tuple xs = TupleP xs
    classify n
      | T.any (== '.') n || n == "nil" || maybe False (isUpper . fst) (T.uncons n) = ConP n []
      | otherwise = Bind n

conditional :: Expr -> Expr -> Expr -> Expr
conditional a b c = Match a [(LitP (B True), b), (Wild, c)]

expr :: Parser Expr
expr = do
  e <- makeExprParser term table
  option e (Ann e <$> (sym ":" *> ty))
  where
    binary op assoc = assoc (combine op <$ operator op)
    operator s
      | s `elem` T.words "div mod andalso orelse" = kw s
      | otherwise = void (L.lexeme spaceML (try (string s <* notFollowedBy (oneOf ("=><:" :: String)))))
    combine "::" a b = App (Var "::") (Tuple [a, b])
    combine "@" a b = App (App (Var "append") a) b
    combine "andalso" a b = conditional a b (Literal (B False))
    combine "orelse" a b = conditional a (Literal (B True)) b
    combine op a b = Prim op [a, b]
    table = [[Prefix ((\a -> Prim "~" [a]) <$ sym "~")], ops InfixL "* div mod", ops InfixL "+ - ^", ops InfixR ":: @", ops InfixN "<= >= <> = < >", ops InfixR "andalso", ops InfixR "orelse"]
    ops a = map (flip binary a) . T.words
    term =
      choice
        [ kw "if" *> (conditional <$> expr <*> (kw "then" *> expr) <*> (kw "else" *> expr)),
          kw "let" *> (Local <$> many coreDecl <*> (kw "in" *> sequenceE <* kw "end")),
          kw "fn" *> (lambda <$> arms),
          kw "case" *> (Match <$> expr <*> (kw "of" *> arms)),
          foldl App <$> atom <*> many atom
        ]
    arms = sepBy1 ((,) <$> pat <*> (sym "=>" *> expr)) (sym "|")
    lambda [(p, e)] = Lambda p e
    lambda bs = Lambda (Bind "$arg") (Match (Var "$arg") bs)
    atom = choice [Literal <$> literal, Var <$> name, par (collapse tuple <$> comma sequenceE), foldr (combine "::") (Var "nil") <$> between (sym "[") (sym "]") (comma expr)]
    tuple [] = Literal U
    tuple xs = Tuple xs

sequenceE :: Parser Expr
sequenceE = chainr1 expr ((\a b -> Local [Val Wild a] b) <$ sym ";")

decl :: Parser Decl
decl = choice [kw "signature" *> (Signature <$> shortName <*> (sym "=" *> signatureExpr)), kw "structure" *> structure, coreDecl] <* optional (sym ";")
  where
    structure = do
      n <- shortName
      before <- optional (sym ":" *> signatureExpr)
      void (sym "=")
      rhs <- (Right <$> (kw "struct" *> many decl <* kw "end")) <|> (Left <$> name)
      after <- optional (sym ":" *> signatureExpr)
      guard (null before || null after)
      pure (Structure n (before <|> after) rhs)

signatureExpr :: Parser Sig
signatureExpr = (NamedSig <$> shortName) <|> (Specs <$> (kw "sig" *> many (spec <* optional (sym ";")) <* kw "end"))
  where
    spec = choice [kw "datatype" *> (DataSpec <$> typeParameters <*> shortName <*> (sym "=" *> constructors)), kw "val" *> (ValueSpec <$> shortName <*> (sym ":" *> ty)), kw "type" *> (TypeSpec <$> typeParameters <*> shortName <*> optional (sym "=" *> ty)), kw "structure" *> (StructSpec <$> shortName <*> (sym ":" *> signatureExpr))]

typeParameters :: Parser [Name]
typeParameters = option [] (par (comma param) <|> (: []) <$> param)

constructors :: Parser [(Name, Maybe Ty)]
constructors = sepBy1 ((,) <$> shortName <*> optional (kw "of" *> ty)) (sym "|")

coreDecl :: Parser Decl
coreDecl = choice [kw "open" *> (Open <$> some name), kw "val" *> value, kw "fun" *> (Fun <$> sepBy1 function (kw "and")), kw "datatype" *> (Data <$> sepBy1 datatype (kw "and")), kw "type" *> (Alias <$> typeParameters <*> shortName <*> (sym "=" *> ty))] <* optional (sym ";")
  where
    datatype = (,,) <$> typeParameters <*> shortName <*> (sym "=" *> constructors)
    value = do
      p <- pat
      t <- optional (sym ":" *> ty)
      e <- sym "=" *> expr
      pure (Val p (maybe e (Ann e) t))
    function = do
      n <- shortName
      ps <- some atomP
      t <- optional (sym ":" *> ty)
      e <- sym "=" *> expr
      rest <- many (sym "|" *> ((,,) <$> name <*> some atomP <*> (sym "=" *> expr)))
      if null rest
        then pure (n, ps, maybe e (Ann e) t)
        else do
          let args = ["$" <> T.pack (show i) | i <- [1 .. length ps]]
          if any (\(m, qs, _) -> m /= n || length qs /= length ps) rest
            then fail "inconsistent function clauses"
            else
              pure (n, map Bind args, Match (Tuple (map Var args)) [(TupleP qs, b) | (_, qs, b) <- (n, ps, maybe e (Ann e) t) : rest])

parseProgram :: FilePath -> Text -> Either String Expr
parseProgram path input = either (Left . errorBundlePretty) Right (runParser (spaceML *> (Local <$> many decl <*> option (Literal U) sequenceE) <* eof) path input)
