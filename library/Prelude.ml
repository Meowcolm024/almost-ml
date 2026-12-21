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
fun printInt n = print (Int.toString n)
fun println s = print (s ^ "\n")
fun not b = if b then false else true
