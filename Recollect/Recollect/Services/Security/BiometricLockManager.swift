import Foundation
import LocalAuthentication
import Observation

@MainActor
@Observable
public final class BiometricLockManager {
    public var isLockEnabled: Bool {
        didSet { UserDefaults.standard.set(isLockEnabled, forKey: "recollect.biometricLockEnabled") }
    }
    public private(set) var isUnlocked: Bool = true
    public private(set) var lastError: String?

    public init() {
        let enabled = UserDefaults.standard.bool(forKey: "recollect.biometricLockEnabled")
        self.isLockEnabled = enabled
        self.isUnlocked = !enabled
    }

    public func lockIfEnabled() {
        guard isLockEnabled else { return }
        isUnlocked = false
    }

    public func authenticate() async {
        guard isLockEnabled else {
            isUnlocked = true
            return
        }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            lastError = error?.localizedDescription
            isUnlocked = true
            return
        }
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock your private Recollect archive"
            )
            isUnlocked = ok
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            isUnlocked = false
        }
    }
}
