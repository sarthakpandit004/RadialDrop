import AppKit
import ApplicationServices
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
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 680, height: 520))
            RD.applyWindowChrome(window)
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private enum SettingsPane: String, CaseIterable, Identifiable {
    case wheel, size, keyboard, tools, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wheel: return "Wheel"
        case .size: return "Fit Size"
        case .keyboard: return "Keyboard"
        case .tools: return "Tools"
        case .general: return "General"
        }
    }

    var symbol: String {
        switch self {
        case .wheel: return "circle.circle"
        case .size: return "scalemass"
        case .keyboard: return "keyboard"
        case .tools: return "wrench.and.screwdriver"
        case .general: return "gearshape"
        }
    }
}

private struct SettingsView: View {
    @ObservedObject private var settings = Settings.shared
    @State private var pane: SettingsPane = .wheel
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(Color.rdHairline)
                .frame(width: 1)
            detail
        }
        .background(Color.rdCanvas)
        .tint(.rdEmber)
        .frame(minWidth: 680, minHeight: 520)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("RADIALDROP")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Color.rdEmber)
                .padding(.horizontal, 14)
                .padding(.top, 16)
                .padding(.bottom, 10)

            ForEach(SettingsPane.allCases) { item in
                Button {
                    pane = item
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 16)
                        Text(item.title)
                            .font(.system(size: 13, weight: pane == item ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(pane == item ? Color.rdEmber : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(pane == item ? Color.rdEmber.opacity(0.16) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
            }
            Spacer()
        }
        .frame(width: 176)
        .background(Color.rdSurfaceQuiet)
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(pane.title)
                        .font(.system(size: 22, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                paneBody
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.rdCanvas)
    }

    private var subtitle: String {
        switch pane {
        case .wheel: return "Choose the modifier that opens each wheel while you drag."
        case .size: return "Targets used by the Under… actions. Send-ready recipes keep their own limits."
        case .keyboard: return "Open the wheel for the current Finder selection."
        case .tools: return "RadialDrop stays local. These helpers unlock extra formats."
        case .general: return "Launch, permissions, and Shortcuts."
        }
    }

    @ViewBuilder
    private var paneBody: some View {
        switch pane {
        case .wheel:
            settingsGroup {
                ForEach(Array(Settings.wheelKinds.enumerated()), id: \.element) { index, kind in
                    settingsRow("\(kind.title) wheel") {
                        Picker("\(kind.title) wheel", selection: keyBinding(for: kind)) {
                            ForEach(ModifierKey.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 168)
                    }
                    if index < Settings.wheelKinds.count - 1 { rowDivider }
                }
            }
        case .size:
            settingsGroup {
                settingsRow("Images") {
                    Picker("Images", selection: $settings.imageTargetKB) {
                        ForEach(Settings.imageTargetChoicesKB, id: \.self) { Text("Under \(Settings.sizeLabel(kilobytes: $0))").tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 168)
                }
                rowDivider
                settingsRow("Videos") {
                    Picker("Videos", selection: $settings.videoTargetMB) {
                        ForEach(Settings.videoTargetChoicesMB, id: \.self) { Text("Under \($0) MB").tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 168)
                }
            }
        case .keyboard:
            settingsGroup {
                settingsRow("Finder selection") {
                    Picker("Open wheel for Finder selection", selection: $settings.hotKey) {
                        ForEach(HotKeyChoice.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 168)
                }
            }
            Text("Select files in Finder, then press this shortcut to open the Convert wheel.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        case .tools:
            settingsGroup {
                toolRow("ffmpeg", ExternalTool.ffmpeg.isAvailable, missing: "brew install ffmpeg")
                rowDivider
                toolRow("cwebp", ExternalTool.cwebp.isAvailable, missing: "brew install webp")
                rowDivider
                toolRow("LibreOffice", ExternalTool.libreOffice.isAvailable, missing: "brew install --cask libreoffice")
            }
        case .general:
            settingsGroup {
                Toggle("Start at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin, perform: setLaunchAtLogin)
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }
            settingsGroup {
                RDStatusRow(
                    ok: DragMonitor.isHealthy,
                    title: "Drag detection",
                    detail: DragMonitor.isHealthy ? "RadialDrop can see file drags." : "Blocked. Allow Accessibility, then relaunch."
                )
                rowDivider
                RDStatusRow(
                    ok: AXIsProcessTrusted(),
                    title: "Accessibility",
                    detail: AXIsProcessTrusted()
                        ? "Granted."
                        : "Needed on some Macs so the wheel can appear during a drag."
                )
                if !AXIsProcessTrusted() {
                    Button("Open Accessibility Settings") {
                        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                        AXIsProcessTrustedWithOptions(options)
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
            }
            settingsGroup {
                Text("Shortcuts")
                    .font(.system(size: 13, weight: .semibold))
                shortcut("Email-ready", "radialdrop://recipe/email")
                shortcut("Message-ready", "radialdrop://recipe/message")
                shortcut("Web-ready", "radialdrop://recipe/web")
                shortcut("ZIP", "radialdrop://zip")
                shortcut("Settings", "radialdrop://settings")
                Text("Select files in Finder, then open one of these URLs from Shortcuts.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.rdSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.rdHairline, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func settingsRow<Accessory: View>(_ title: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
            Spacer()
            accessory()
        }
        .frame(minHeight: 24)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Color.rdHairline)
            .frame(height: 1)
    }

    private func toolRow(_ name: String, _ installed: Bool, missing: String) -> some View {
        RDStatusRow(ok: installed, title: name, detail: installed ? "Installed" : "Missing: \(missing)")
    }

    private func shortcut(_ title: String, _ url: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Text(url)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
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
