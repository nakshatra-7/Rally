import AppIntents
import SwiftData

enum AlertSource: String, AppEnum {
    case sms = "SMS"
    case email = "Email"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Alert source"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [.sms: "SMS", .email: "Email"]
}

struct RecordBankAlert: AppIntent {
    static var title: LocalizedStringResource = "Record Bank Alert"
    static var description = IntentDescription("Import a single bank SMS or email into Rally on this iPhone.")
    static var openAppWhenRun = false

    @Parameter(title: "Alert text") var text: String
    @Parameter(title: "Source") var origin: AlertSource?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let container = Ledger.container else { throw LedgerError.unavailable }
        let result = try Ledger.capture(text, source: origin?.rawValue ?? "Shortcuts", in: container.mainContext)
        return .result(value: result)
    }
}
