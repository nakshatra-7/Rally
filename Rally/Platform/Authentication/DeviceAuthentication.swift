import LocalAuthentication

enum DeviceAuthentication {
    static func verify(reason: String) async throws -> Bool {
        try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    }
}
