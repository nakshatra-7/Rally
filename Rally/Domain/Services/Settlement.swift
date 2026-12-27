import Foundation

struct MemberBalance {
    var opening: Paise = 0
    var paid: Paise = 0
    var share: Paise = 0
    var sent: Paise = 0
    var received: Paise = 0
    var closing: Paise { opening + paid - share + sent - received }
}

enum Split {
    // Each weight is bounded by the editor so multiplying by a paise amount fits Int64.
    static func divide(_ amount: Paise, weights: [Int64]) -> [Paise]? {
        guard amount > 0, amount <= .max / 10000, weights.allSatisfy({ (0...10000).contains($0) }) else { return nil }
        let total = weights.reduce(0, +)
        guard total > 0 else { return nil }
        var shares = weights.map { amount * $0 / total }
        let remainders = weights.map { amount * $0 % total }
        let priority = weights.indices.sorted {
            remainders[$0] == remainders[$1] ? $0 < $1 : remainders[$0] > remainders[$1]
        }
        for index in priority.prefix(Int(amount - shares.reduce(0, +))) { shares[index] += 1 }
        return shares
    }

    static func settle(_ balances: [Paise]) -> [Transfer] {
        var net = balances
        var result: [Transfer] = []
        while let low = net.min(), let high = net.max(), low < 0, high > 0,
              let from = net.firstIndex(of: low), let to = net.firstIndex(of: high) {
            let amount = min(-low, high)
            result.append(Transfer(from: from, to: to, amount: amount))
            net[from] += amount
            net[to] -= amount
        }
        return result
    }

    // A simplified repayment across a chain can leave a closed loop of pairwise debts.
    // Cancel only the common amount around each loop. Nobody's balance changes.
    static func directPlan(_ matrix: [[Paise]]) -> [Transfer] {
        var edges = matrix
        func findLoop() -> [Int]? {
            var done = Set<Int>()
            var path: [Int] = []
            func visit(_ i: Int) -> [Int]? {
                if let n = path.firstIndex(of: i) { return Array(path[n...]) + [i] }
                guard !done.contains(i) else { return nil }
                path.append(i)
                for j in edges.indices where edges[i][j] > 0 {
                    if let cycle = visit(j) { return cycle }
                }
                path.removeLast()
                done.insert(i)
                return nil
            }
            for i in edges.indices {
                if let loop = visit(i) { return loop }
            }
            return nil
        }
        while let loop = findLoop() {
            let pairs = zip(loop, loop.dropFirst())
            let reduction = pairs.map { edges[$0][$1] }.min()!
            for (from, to) in pairs {
                edges[from][to] -= reduction
                edges[to][from] += reduction
            }
        }
        var result: [Transfer] = []
        for i in edges.indices {
            for j in edges.indices where edges[i][j] > 0 {
                result.append(Transfer(from: i, to: j, amount: edges[i][j]))
            }
        }
        return result
    }
}
