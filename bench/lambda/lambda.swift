enum Term {
    case variable(Int)
    indirect case lam(Term)
    indirect case app(Term, Term)
}

func generate(_ depth: Int, _ scope: Int, _ seed: Int) -> Term {
    let s = seed * 48271 % 2147483647
    let tag = s % 6
    if scope > 0 && (depth <= 0 || tag == 0) {
        return .variable((s / 6) % scope)
    }
    if (scope == 0 && depth <= 1) || tag < 3 {
        return .lam(generate(depth - 1, scope + 1, 2 * s))
    }
    return .app(generate(depth - 1, scope, 2 * s), generate(depth - 1, scope, 2 * s + 1))
}

typealias Renaming = (Int) -> Int
typealias Substitution = (Int) -> Term

func scons<T>(_ x: T, _ f: @escaping (Int) -> T) -> (Int) -> T {
    { i in i == 0 ? x : f(i - 1) }
}

func succ(_ i: Int) -> Int { i + 1 }

func upRen(_ xi: @escaping Renaming) -> Renaming {
    scons(0) { i in succ(xi(i)) }
}

func ren(_ xi: @escaping Renaming, _ t: Term) -> Term {
    switch t {
    case .variable(let i): return .variable(xi(i))
    case .lam(let b): return .lam(ren(upRen(xi), b))
    case .app(let f, let x): return .app(ren(xi, f), ren(xi, x))
    }
}

func up(_ sigma: @escaping Substitution) -> Substitution {
    scons(.variable(0)) { i in ren(succ, sigma(i)) }
}

func subst(_ sigma: @escaping Substitution, _ t: Term) -> Term {
    switch t {
    case .variable(let i): return sigma(i)
    case .lam(let b): return .lam(subst(up(sigma), b))
    case .app(let f, let x): return .app(subst(sigma, f), subst(sigma, x))
    }
}

func step(_ t: Term) -> Term? {
    switch t {
    case .variable: return nil
    case .lam(let b): return step(b).map(Term.lam)
    case .app(.lam(let b), let x): return subst(scons(x, Term.variable), b)
    case .app(let f, let x):
        if let g = step(f) { return .app(g, x) }
        return step(x).map { .app(f, $0) }
    }
}

func eval(_ fuel: Int, _ t: Term) -> Term {
    var current = t
    var remaining = fuel
    while remaining > 0, let next = step(current) {
        current = next
        remaining -= 1
    }
    return current
}

func mix(_ h: Int, _ n: Int) -> Int { (h * 31 + n) % 1_000_000_007 }

func digest(_ t: Term, _ seed: Int) -> Int {
    var current = t
    var h = seed
    while true {
        switch current {
        case .variable(let i): return mix(h, 3 + i)
        case .lam(let b):
            h = mix(h, 1)
            current = b
        case .app(let f, let x):
            h = digest(f, mix(h, 2))
            current = x
        }
    }
}

var h = 0
for n in (1...1000).reversed() {
    h = digest(eval(12, generate(8, 0, n)), h)
}
print(h)
