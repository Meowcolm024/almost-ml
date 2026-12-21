// Immutable to clients. Drain uniquely owned tails iteratively so ARC
// doesn't need one stack frame per node when dropping a long list.
final class Cons {
    let head: Int
    private(set) var tail: Cons?

    init(_ head: Int, _ tail: Cons?) {
        self.head = head
        self.tail = tail
    }

    deinit {
        while isKnownUniquelyReferenced(&tail), let node = tail {
            tail = node.tail
            node.tail = nil
        }
    }
}

func build(_ n: Int) -> Cons? {
    var xs: Cons?
    for x in stride(from: n, through: 1, by: -1) {
        xs = Cons(x, xs)
    }
    return xs
}

func generateList(_ n: Int, _ seed: Int) -> Cons? {
    var s = seed
    var xs: Cons?
    for _ in 0..<n {
        s = s * 48271 % 2147483647
        xs = Cons(s % 10000, xs)
    }
    return xs
}

func checksum(_ xs: Cons?) -> Int {
    var rest = xs
    var h = 0
    while let node = rest {
        h = (h * 31 + node.head) % 1_000_000_007
        rest = node.tail
    }
    return h
}
