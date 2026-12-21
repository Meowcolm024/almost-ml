fun map f x = case x of NONE => NONE | SOME a => SOME (f a)
fun getOpt (value, fallback) = case value of NONE => fallback | SOME x => x
