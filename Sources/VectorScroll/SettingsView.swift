import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        Form {
            Section("Scrolling") {
                Toggle("Vector Scroll enabled", isOn: Binding(
                    get: { model.settings.enabled },
                    set: { model.settings.enabled = $0 }
                ))

                Picker("Trigger", selection: Binding(
                    get: { model.settings.mode },
                    set: { model.settings.mode = $0 }
                )) {
                    Text("Toggle — click once, stop with any click or key").tag(VectorScrollSettings.Mode.toggle)
                    Text("Hold — scroll only while middle button is held").tag(VectorScrollSettings.Mode.hold)
                }

                SensitivitySlider(
                    title: "Vertical sensitivity",
                    value: Binding(get: { model.settings.verticalSensitivity }, set: { model.settings.verticalSensitivity = $0 }),
                    percent: true
                )
                SensitivitySlider(
                    title: "Horizontal sensitivity",
                    value: Binding(get: { model.settings.horizontalSensitivity }, set: { model.settings.horizontalSensitivity = $0 }),
                    percent: true
                )
                SensitivitySlider(
                    title: "Dead zone",
                    value: Binding(get: { model.settings.deadZonePoints }, set: { model.settings.deadZonePoints = $0 }),
                    range: 0...30, step: 1, suffix: " pt"
                )
                SensitivitySlider(
                    title: "Toggle delay",
                    value: Binding(get: { Double(model.settings.toggleDelayMs) }, set: { model.settings.toggleDelayMs = Int($0) }),
                    range: 0...1000, step: 50, suffix: " ms"
                )
                Text("Toggle mode: hold the middle button this long to latch hands-free scrolling. A quicker release is a plain middle click.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Reverse vertical", isOn: Binding(get: { model.settings.reverseVertical }, set: { model.settings.reverseVertical = $0 }))
                Toggle("Reverse horizontal", isOn: Binding(get: { model.settings.reverseHorizontal }, set: { model.settings.reverseHorizontal = $0 }))
                Toggle("Show anchor indicator", isOn: Binding(get: { model.settings.showIndicator }, set: { model.settings.showIndicator = $0 }))
                Text("The indicator uses real system Liquid Glass (regular variant) and follows your Liquid Glass and Reduce Transparency settings. It stretches toward the pointer as scrolling accelerates.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Preview indicator — dark / fast scroll") { model.openStage(appearance: "dark", state: "fast") }
                Button("Preview indicator — light / idle") { model.openStage(appearance: "light", state: "idle") }
            }

            Section("General") {
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
                if let error = model.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                Toggle("Open Settings on launch", isOn: Binding(get: { model.settings.openSettingsOnLaunch }, set: { model.settings.openSettingsOnLaunch = $0 }))
                Button("Restore Defaults") { model.restoreDefaults() }
            }

            Section("Permissions") {
                PermissionRow(
                    title: "Accessibility",
                    detail: "Required to post scroll events into other apps.",
                    granted: model.accessibilityTrusted,
                    open: SettingsModel.openAccessibilitySettings
                )
                PermissionRow(
                    title: "Input Monitoring",
                    detail: inputMonitoringDetail,
                    granted: model.filteringTapAvailable,
                    open: SettingsModel.openInputMonitoringSettings
                )
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480)
        .navigationTitle("Vector Scroll")
        .task {
            model.refreshPermissions()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                model.refreshPermissions()
            }
        }
    }

    private var inputMonitoringDetail: String {
        if !model.settings.enabled {
            return "Required to see the middle button and stop gestures. Vector Scroll is currently disabled."
        }
        if model.filteringTapAvailable {
            return "Required to see the middle button and stop gestures. The filtering event tap is running."
        }
        if model.motionTapAvailable {
            return "Required to see the middle button and stop gestures. Only a listen-only fallback tap is available — grant access; the app retries automatically."
        }
        return "Required to see the middle button and stop gestures. The event tap is unavailable — grant access; the app retries automatically."
    }
}

private struct SensitivitySlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0.25...4.0
    var step: Double = 0.05
    var percent: Bool = false
    var suffix: String = ""

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range, step: step)
                    .accessibilityLabel(title)
                    .accessibilityValue(percent ? "\(Int((value * 100).rounded())) percent" : "\(Int(value))\(suffix)")
                Text(percent ? "\(Int((value * 100).rounded()))%" : "\(Int(value))\(suffix)")
                    .frame(width: 52, alignment: .trailing)
                    .monospacedDigit()
            }
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let open: () -> Void

    var body: some View {
        LabeledContent {
            HStack {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(granted ? .green : .orange)
                Button(granted ? "Granted" : "Open Settings…") { open() }
                    .disabled(granted)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
