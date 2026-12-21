func update(_ xs: Cons) -> Cons { Cons(xs.head + 1, xs.tail) }
func add(_ k: Int) -> (Int) -> Int { { x in k + x } }

func loop(_ n: Int, _ xs: Cons) -> Int {
    var current = xs
    var acc = 0
    for _ in 0..<n {
        let ys = update(current)
        let f = add(current.head)
        acc += f(ys.head)
        current = ys
    }
    return acc
}

if let xs = build(10_000) {
    print(loop(500_000, xs))
}
