import Foundation

enum AllocationMode: String, CaseIterable, Codable {
    case equal = "Equal"
    case exact = "Exact amounts"
    case percent = "Percentages"
    case weights = "Weights"
    case items = "By item"
}

struct BillLine: Identifiable, Codable {
    var id = UUID()
    var name = ""
    var amount = ""
    var participants: [Int]
}

struct BillRecipe: Codable {
    var mode: AllocationMode = .equal
    var inputs: [String]
    var lines: [BillLine] = []

    static func parseAmounts(_ inputs: [String]) -> [Paise]? {
        let amounts = inputs.map { value -> Paise in
            let text = value.clean
            if text.isEmpty || text.matches(#"^0+(?:\.0{1,2})?$"#) { return 0 }
            return Paise.parse(text) ?? -1
        }
        return amounts.contains(-1) ? nil : amounts
    }

    func split(_ total: Paise) -> [Paise]? {
        guard total > 0, !inputs.isEmpty else { return nil }
        switch mode {
        case .equal:
            return Split.divide(total, weights: inputs.map { $0 == "1" ? 1 : 0 })
        case .exact, .percent:
            guard let amounts = Self.parseAmounts(inputs) else { return nil }
            if mode == .exact { return amounts.reduce(0, +) == total ? amounts : nil }
            guard amounts.reduce(0, +) == 10000 else { return nil }
            return Split.divide(total, weights: amounts)
        case .weights:
            let weights = inputs.map { $0.clean.isEmpty ? 0 : Int64($0.clean) ?? -1 }
            return Split.divide(total, weights: weights)
        case .items:
            var result = Array(repeating: Paise(0), count: inputs.count)
            var sum: Paise = 0
            for line in lines {
                guard !line.name.clean.isEmpty, let value = Paise.parse(line.amount),
                      let shares = Split.divide(value, weights: inputs.indices.map { line.participants.contains($0) ? 1 : 0 })
                else { return nil }
                for i in shares.indices { result[i] += shares[i] }
                sum += value
            }
            return sum == total ? result : nil
        }
    }
}
