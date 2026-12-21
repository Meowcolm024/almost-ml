func transform(_ f: (Int) -> Int, _ xs: Cons?) -> Cons? {
    var rest = xs
    var acc: Cons?
    while let node = rest {
        acc = Cons(f(node.head), acc)
        rest = node.tail
    }
    return acc
}

func add(_ k: Int) -> (Int) -> Int { { x in x + k } }

func sum(_ xs: Cons?) -> Int {
    var rest = xs
    var acc = 0
    while let node = rest {
        acc += node.head
        rest = node.tail
    }
    return acc
}

print(sum(transform(add(4), transform(add(3), build(250_000)))))
