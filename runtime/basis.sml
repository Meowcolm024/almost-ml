datatype 'a option = NONE | SOME of 'a
fun id x = x
fun const x y = x
fun compose f g x = f (g x)
fun fst (x, _) = x
fun snd (_, y) = y
fun null xs = case xs of [] => true | _ => false
fun hd (x :: _) = x
fun tl (_ :: xs) = xs
fun map f xs = case xs of [] => [] | x :: ys => f x :: map f ys
fun append xs ys = case xs of [] => ys | x :: zs => x :: append zs ys
fun foldl f z xs = case xs of [] => z | x :: ys => foldl f (f (x,z)) ys
fun foldr f z xs = case xs of [] => z | x :: ys => f (x,foldr f z ys)
fun rev xs = foldl (fn (x,z) => x :: z) [] xs
fun length xs = foldl (fn (_,n) => n+1) 0 xs
fun filter f xs = case xs of [] => [] | x :: ys => if f x then x :: filter f ys else filter f ys
fun Option.map f x = case x of NONE => NONE | SOME a => SOME (f a)
fun printInt n = print (Int.toString n)
fun println s = print (s ^ "\n")
fun not b = if b then false else true
fun List.map f xs = map f xs
fun List.rev xs = rev xs
fun List.length xs = length xs
fun List.foldl f z xs = foldl f z xs
fun List.foldr f z xs = foldr f z xs
fun List.filter f xs = filter f xs
fun List.app f xs = case xs of [] => () | x::ys => (f x; List.app f ys)
fun Option.getOpt (value, fallback) = case value of NONE => fallback | SOME x => x
fun String.size s = size s
fun Char.ord c = ord c
fun Char.chr n = chr n
