func revFilter(_ p: (Int) -> Bool, _ xs: Cons?) -> Cons? {
    var rest = xs
    var acc: Cons?
    while let node = rest {
        if p(node.head) { acc = Cons(node.head, acc) }
        rest = node.tail
    }
    return acc
}

func sort(_ xs: Cons?, _ acc: Cons?) -> Cons? {
    var rest = xs
    var result = acc
    while let node = rest {
        let pivot = node.head
        let lo = revFilter({ $0 < pivot }, node.tail)
        let hi = revFilter({ $0 >= pivot }, node.tail)
        result = Cons(pivot, sort(hi, result))
        rest = lo
    }
    return result
}

print(checksum(sort(generateList(50_000, 1), nil)))
