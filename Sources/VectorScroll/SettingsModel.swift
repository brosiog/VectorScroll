import AppKit
import ServiceManagement

/// Persisted app state. Every mutation writes through to UserDefaults
/// immediately, so there is no Apply step and no stale on-disk copy.
@MainActor
@Observable
final class SettingsModel {
    var settings: VectorScrollSettings {
        didSet {
            var sanitized = settings
            sanitized.sanitized()
            if sanitized != settings { settings = sanitized; return } // didSet re-enters once
            defaults.set(try? JSONEncoder().encode(sanitized), forKey: Self.storageKey)
            onSettingsChanged?()
        }
    }

    /// Called after any persisted change; the event tap uses it to re-apply
    /// the Enabled switch without polling.
    var onSettingsChanged: (() -> Void)?

    /// Mirrors `SMAppService.mainApp.status` — the system is the source of
    /// truth, so the switch survives relaunch and external changes.
    var launchAtLogin: Bool {
        didSet {
            guard !applyingLoginChange else { return }
            applyingLoginChange = true
            defer { applyingLoginChange = false }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                launchAtLoginError = error.localizedDescription
                NSLog("VectorScroll: launch-at-login change failed: %@", error.localizedDescription)
            }
            // Re-read from the system instead of trusting the attempted value.
            launchAtLogin = SMAppService.mainApp.status == .enabled
            if launchAtLoginError != nil, SMAppService.mainApp.status == .enabled {
                launchAtLoginError = nil
            }
        }
    }

    /// Set when a login-item change failed (e.g. `.requiresApproval`); the
    /// switch reverts to the system status and this explains why.
    var launchAtLoginError: String?

    private var applyingLoginChange = false

    /// True only when the filtering (`.defaultTap`) tap was created — the
    /// condition for actually capturing middle clicks. A listen-only
    /// fallback still reports `false` here.
    var filteringTapAvailable: Bool = false
    var motionTapAvailable: Bool = false

    /// Refreshed by `refreshPermissions()`; do not read `AXIsProcessTrusted`
    /// ad hoc in views, or a grant made in System Settings looks stale.
    var accessibilityTrusted: Bool = false

    private let defaults = UserDefaults.standard
    private static let storageKey = "VectorScroll.settings.v1"

    init() {
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(VectorScrollSettings.self, from: data) {
            var decoded = decoded
            decoded.sanitized()
            _settings = decoded
        } else {
            _settings = .defaults
        }
        _launchAtLogin = SMAppService.mainApp.status == .enabled
        if SMAppService.mainApp.status == .requiresApproval {
            launchAtLoginError = "Login item requires approval in System Settings → General → Login Items."
        }
        refreshPermissions()
    }

    func refreshPermissions() {
        let trusted = AXIsProcessTrusted()
        if accessibilityTrusted != trusted { accessibilityTrusted = trusted }
    }

    func restoreDefaults() {
        settings = .defaults
    }

    /// Launch this app's `--show-stage` verification harness (real glass
    /// indicator over the mockup backdrop) for visual inspection.
    func openStage(appearance: String, state: String) {
        guard let executable = Bundle.main.executableURL else { return }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--show-stage", appearance, state]
        try? process.run()
    }

    /// `com.apple.Privacy.*` identifiers land on the general Accessibility
    /// pane on current macOS; the PrivacySecurity.extension query form
    /// deep-links to the actual permission list (verified on this machine).
    static func openAccessibilitySettings() {
        openSettingsPane("com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")
    }

    static func openInputMonitoringSettings() {
        openSettingsPane("com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent")
    }

    private static func openSettingsPane(_ identifier: String) {
        if let url = URL(string: "x-apple.systempreferences:\(identifier)"), NSWorkspace.shared.open(url) { return }
        if let fallback = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"),
           NSWorkspace.shared.open(fallback) { return }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:")!)
    }
}
