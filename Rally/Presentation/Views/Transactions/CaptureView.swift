import SwiftUI
import SwiftData

struct CaptureView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var close
    @State private var text = ""
    @State private var issue: String?
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Connect Shortcuts") {
                    Text("1. Open Shortcuts → Automation → + → Message. Choose your bank sender or a payment phrase such as “debited”.")
                    Text("2. Choose Run Immediately. Add “Record Bank Alert” from Rally.")
                    Text("3. Set Alert text to the incoming message’s Content. Set Source to SMS or Email to distinguish matching alerts.")
                }
                Section("Email capture") {
                    Text("For a Gmail account in Apple Mail, use a filtered Email automation for your bank. Pass the message body to Record Bank Alert and choose Email. Test the result before relying on it.")
                }
                Section {
                    TextField("Paste one payment alert", text: $text, axis: .vertical).lineLimit(4...10)
                    Button("Import payment") {
                        do {
                            result = try Ledger.capture(text, source: "Pasted alert", in: context)
                            text = ""
                        } catch { issue = error.localizedDescription }
                    }.disabled(text.clean.isEmpty)
                    if let result { Text(result).foregroundStyle(Color.jade) }
                } header: { Text("Try an alert") } footer: {
                    Text("Supports common INR card and UPI messages. If the alert date is missing or unrecognized, the app uses import time.")
                }
            }.navigationTitle("Bank alerts").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { close() } }.issue($issue)
        }
    }
}
