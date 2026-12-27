import Foundation

protocol MatchablePayment {
    var id: UUID { get }
    var kind: Kind { get }
    var amount: Paise { get }
    var importedAmount: Paise? { get }
    var alertType: String? { get }
    var previousType: String? { get }
    var wallet: String { get }
    var linkedAccountID: UUID? { get }
    var name: String { get }
    var payeeID: String { get }
    var reference: String { get }
    var originalReference: String { get }
    var orderID: String { get }
    var date: Date { get }
    var recordedAt: Date? { get }
}

extension MatchablePayment {
    // The bank event stays stable even when a user reclassifies the entry.
    var event: Kind { (alertType ?? previousType).flatMap(Kind.init(rawValue:)) ?? kind }
    var isCredit: Bool { event == .credit || event.isReturn }
    var isDebit: Bool { [.purchase, .unclear, .transfer].contains(event) }

    func compatible(with other: Self, accountID: UUID?) -> Bool {
        guard id != other.id, (importedAmount ?? amount) == other.amount,
              event == other.event || (isDebit && other.isDebit) || (isCredit && other.isCredit),
              wallet.isEmpty || other.wallet.isEmpty || wallet == other.wallet || (accountID != nil && linkedAccountID == accountID),
              linkedAccountID == nil || accountID == nil || linkedAccountID == accountID,
              payeeID.isEmpty || other.payeeID.isEmpty || payeeID == other.payeeID,
              originalReference.isEmpty || other.originalReference.isEmpty || originalReference == other.originalReference,
              orderID.isEmpty || other.orderID.isEmpty || orderID == other.orderID else { return false }
        return reference.isEmpty || other.reference.isEmpty || reference == other.reference
    }

    func resembles(_ other: Self) -> Bool {
        let sameParty = name.lowercased() == other.name.lowercased() || (!payeeID.isEmpty && payeeID == other.payeeID)
            || (!orderID.isEmpty && orderID == other.orderID)
            || (!originalReference.isEmpty && originalReference == other.originalReference)
        let gap = abs(date.timeIntervalSince(other.date))
        let precise = ReportingCalendar.calendar.startOfDay(for: date) != date && ReportingCalendar.calendar.startOfDay(for: other.date) != other.date
        let arrivalGap = abs((recordedAt ?? date).timeIntervalSince(other.recordedAt ?? other.date))
        return sameParty && ((precise && gap < 300) || (gap < 86400 && arrivalGap < 300))
    }
}
