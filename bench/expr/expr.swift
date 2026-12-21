enum Expr {
    case lit(Int)
    indirect case add(Expr, Expr)
    indirect case sub(Expr, Expr)
    indirect case ifz(Expr, Expr, Expr)
}

func generate(_ depth: Int, _ seed: Int) -> Expr {
    let s = seed * 48271 % 2147483647
    if depth <= 0 { return .lit(s % 5) }
    let a = generate(depth - 1, 3 * s)
    let b = generate(depth - 1, 3 * s + 1)
    switch s % 3 {
    case 0: return .add(a, b)
    case 1: return .sub(a, b)
    default: return .ifz(a, b, generate(depth - 1, 3 * s + 2))
    }
}

func eval(_ expr: Expr) -> Int {
    var current = expr
    while true {
        switch current {
        case .lit(let n): return n
        case .add(let a, let b): return eval(a) + eval(b)
        case .sub(let a, let b): return eval(a) - eval(b)
        case .ifz(let c, let t, let f): current = eval(c) == 0 ? t : f
        }
    }
}

print(eval(generate(15, 3)))
