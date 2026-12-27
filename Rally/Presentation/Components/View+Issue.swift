import SwiftUI

extension View {
    func issue(_ message: Binding<String?>) -> some View {
        alert("Couldn’t save", isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") { message.wrappedValue = nil }
        } message: { Text(message.wrappedValue ?? "") }
    }
}
