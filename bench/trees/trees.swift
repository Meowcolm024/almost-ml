enum Tree {
    case leaf(Int)
    indirect case fork(Tree, Tree)
}

func build(_ depth: Int, _ n: Int) -> Tree {
    if depth == 0 { return .leaf(n) }
    return .fork(build(depth - 1, 2 * n), build(depth - 1, 2 * n + 1))
}

func bump(_ tree: Tree) -> Tree {
    switch tree {
    case .leaf(let n): return .leaf(n + 1)
    case .fork(let l, let r): return .fork(bump(l), bump(r))
    }
}

func sum(_ tree: Tree) -> Int {
    switch tree {
    case .leaf(let n): return n
    case .fork(let l, let r): return sum(l) + sum(r)
    }
}

print(sum(bump(build(17, 0))))
