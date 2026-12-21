func fib(_ n: Int) -> Int {
    var a = 0, b = 1
    for _ in 0..<n {
        (a, b) = (b, (a + b) % 1_000_000_007)
    }
    return a
}

print(fib(5_000_000))
