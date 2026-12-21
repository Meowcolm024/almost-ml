func partition(_ p: (Int) -> Bool, _ xs: Cons?) -> (Cons?, Cons?) {
    var rest = xs
    var lo: Cons?, hi: Cons?
    while let node = rest {
        if p(node.head) {
            lo = Cons(node.head, lo)
        } else {
            hi = Cons(node.head, hi)
        }
        rest = node.tail
    }
    return (lo, hi)
}

func sort(_ xs: Cons?, _ acc: Cons?) -> Cons? {
    var rest = xs
    var result = acc
    while let node = rest {
        let pivot = node.head
        let (lo, hi) = partition({ $0 < pivot }, node.tail)
        result = Cons(pivot, sort(hi, result))
        rest = lo
    }
    return result
}

print(checksum(sort(generateList(50_000, 1), nil)))
