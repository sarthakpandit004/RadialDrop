import AppKit
import ServiceManagement
import SwiftUI

/// Hosts the SwiftUI settings screen inside a regular AppKit window.
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            window.title = "RadialDrop Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    @ObservedObject private var settings = Settings.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                ForEach(Settings.wheelKinds, id: \.self) { kind in
                    Picker("\(kind.title) wheel", selection: keyBinding(for: kind)) {
                        ForEach(ModifierKey.allCases) { Text($0.label).tag($0) }
                    }
                }
            } header: {
                Text("Wheel keys")
            } footer: {
                Text("Start dragging files, then tap the key.").foregroundStyle(.secondary)
            }

            Section {
                Picker("Images", selection: $settings.imageTargetKB) {
                    ForEach(Settings.imageTargetChoicesKB, id: \.self) { Text("Under \(Settings.sizeLabel(kilobytes: $0))").tag($0) }
                }
                Picker("Videos", selection: $settings.videoTargetMB) {
                    ForEach(Settings.videoTargetChoicesMB, id: \.self) { Text("Under \($0) MB").tag($0) }
                }
            } header: {
                Text("Fit size")
            } footer: {
                Text("Email ≈ 25 MB · WhatsApp ≈ 16 MB · Discord ≈ 10 MB").foregroundStyle(.secondary)
            }

            Section("Keyboard") {
                Picker("Open wheel for Finder selection", selection: $settings.hotKey) {
                    ForEach(HotKeyChoice.allCases) { Text($0.label).tag($0) }
                }
            }

            Section("General") {
                Toggle("Start at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin, perform: setLaunchAtLogin)
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Helper tools") {
                LabeledContent("ffmpeg", value: ExternalTool.ffmpeg.isAvailable ? "Installed" : "Missing: brew install ffmpeg")
                LabeledContent("cwebp", value: ExternalTool.cwebp.isAvailable ? "Installed" : "Missing: brew install webp")
                LabeledContent("LibreOffice", value: ExternalTool.libreOffice.isAvailable
                               ? "Installed (high-quality Word → PDF)"
                               : "Optional: brew install --cask libreoffice")
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
    }

    private func keyBinding(for kind: WheelKind) -> Binding<ModifierKey> {
        Binding(get: { settings.key(for: kind) }, set: { settings.assign($0, to: kind) })
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
    }
}
