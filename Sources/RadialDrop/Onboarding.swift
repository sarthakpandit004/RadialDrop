import AppKit
import ApplicationServices
import SwiftUI

enum Onboarding {
    private static let completedKey = "onboarding.completed"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    static func showIfNeeded(dragMonitorReady: Bool) {
        if !isCompleted || !dragMonitorReady {
            show(dragMonitorReady: dragMonitorReady)
        }
    }

    static func show(dragMonitorReady: Bool = DragMonitor.isHealthy) {
        Editors.present(title: "Welcome to RadialDrop") { close in
            NSHostingController(rootView: OnboardingView(dragMonitorReady: dragMonitorReady, close: {
                UserDefaults.standard.set(true, forKey: completedKey)
                close()
            }))
        }
    }
}

private struct OnboardingView: View {
    let dragMonitorReady: Bool
    let close: () -> Void
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        RDScreen(
            eyebrow: "RadialDrop",
            title: "Prepare a file without opening another app",
            subtitle: "Drag files in Finder, tap a modifier, then drop onto a slice. RadialDrop writes a new file beside the original."
        ) {
            VStack(alignment: .leading, spacing: 14) {
                keyRow(settings.key(for: .convert).label, "Convert formats")
                keyRow(settings.key(for: .edit).label, "Edit, compress, or make send-ready")
                keyRow(settings.key(for: .general).label, "Share, zip, copy, and move")
                if settings.hotKey != .off {
                    keyRow(settings.hotKey.label, "Open the wheel for the Finder selection")
                }

                Divider().overlay(Color.rdHairline).padding(.vertical, 4)

                RDStatusRow(
                    ok: dragMonitorReady,
                    title: "Drag detection",
                    detail: dragMonitorReady ? "RadialDrop can see file drags." : "macOS blocked the mouse monitor. Allow Accessibility, then relaunch."
                )
                RDStatusRow(
                    ok: AXIsProcessTrusted(),
                    title: "Accessibility",
                    detail: AXIsProcessTrusted() ? "Granted." : "Needed on some Macs so the wheel can appear during a drag."
                )
                RDStatusRow(
                    ok: ExternalTool.ffmpeg.isAvailable,
                    title: "ffmpeg",
                    detail: ExternalTool.ffmpeg.isAvailable ? "Installed." : "Optional. Video conversion needs brew install ffmpeg."
                )
            }
        } footer: {
            HStack {
                Button("Open Accessibility Settings") {
                    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                    AXIsProcessTrustedWithOptions(options)
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                Spacer()
                Button("Get Started", action: close)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(.rdEmber)
            }
        }
        .frame(width: 480, height: 520)
    }

    private func keyRow(_ key: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            RDKeyCap(text: key)
                .frame(width: 118, alignment: .leading)
            Text(text).font(.system(size: 13))
            Spacer()
        }
    }
}
