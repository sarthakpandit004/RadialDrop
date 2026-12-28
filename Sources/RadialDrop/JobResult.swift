import AppKit
import SwiftUI

struct JobItem: Identifiable {
    enum Status {
        case saved, skipped, failed, cancelled
    }

    let id = UUID()
    let source: URL
    let outputs: [URL]
    let status: Status
    let detail: String
}

struct JobReport {
    let title: String
    let items: [JobItem]

    var outputs: [URL] { items.flatMap(\.outputs) }
    var savedCount: Int { items.filter { $0.status == .saved }.count }
    var failedCount: Int { items.filter { $0.status == .failed }.count }
    var skippedCount: Int { items.filter { $0.status == .skipped }.count }
    var cancelledCount: Int { items.filter { $0.status == .cancelled }.count }

    var summary: String {
        if cancelledCount > 0, savedCount == 0 {
            return "Cancelled"
        }
        var parts: [String] = []
        if savedCount > 0 { parts.append("\(savedCount) saved") }
        if skippedCount > 0 { parts.append("\(skippedCount) skipped") }
        if failedCount > 0 { parts.append("\(failedCount) failed") }
        if cancelledCount > 0 { parts.append("\(cancelledCount) cancelled") }
        return parts.isEmpty ? "Nothing to do" : parts.joined(separator: " · ")
    }

    var needsWindow: Bool {
        items.count > 1 || failedCount > 0 || skippedCount > 0 || cancelledCount > 0
    }
}

enum JobResults {
    static func present(_ report: JobReport, revealInFinder: Bool = true) {
        if report.outputs.count == 1, !report.needsWindow {
            if revealInFinder {
                NSWorkspace.shared.activateFileViewerSelecting(report.outputs)
            }
            HUD.shared.finish("✓ Saved \(report.outputs[0].lastPathComponent)")
            return
        }
        if revealInFinder, !report.outputs.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(report.outputs)
        }
        HUD.shared.finish(report.failedCount == 0 && report.cancelledCount == 0
                          ? "✓ \(report.summary)"
                          : "✕ \(report.summary)")
        if report.needsWindow {
            Editors.present(title: report.title) { close in
                NSHostingController(rootView: JobResultsView(report: report, close: close))
            }
        }
    }
}

private struct JobResultsView: View {
    let report: JobReport
    let close: () -> Void

    var body: some View {
        RDScreen(eyebrow: "Job", title: report.title, subtitle: report.summary) {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(report.items) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: symbol(for: item.status))
                                .foregroundStyle(color(for: item.status))
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.source.lastPathComponent)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(item.detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(color(for: item.status))
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(Color.rdSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.rdHairline, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            .frame(minHeight: 180)
        } footer: {
            HStack {
                Button("Reveal") {
                    let urls = report.outputs.isEmpty ? report.items.map(\.source) : report.outputs
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
                .disabled(report.outputs.isEmpty && report.items.isEmpty)

                Button("Move New Files to Trash") {
                    for url in report.outputs {
                        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    }
                    close()
                    HUD.shared.finish("Moved \(report.outputs.count) new file\(report.outputs.count == 1 ? "" : "s") to Trash")
                }
                .disabled(report.outputs.isEmpty)

                Spacer()
                Button("Done", action: close)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(.rdEmber)
            }
        }
        .frame(width: 480, height: 420)
    }

    private func symbol(for status: JobItem.Status) -> String {
        switch status {
        case .saved: return "checkmark.circle.fill"
        case .skipped: return "minus.circle"
        case .failed, .cancelled: return "xmark.circle.fill"
        }
    }

    private func color(for status: JobItem.Status) -> Color {
        switch status {
        case .saved: return Color(nsColor: RD.olive)
        case .skipped: return .orange
        case .failed, .cancelled: return Color.rdEmber
        }
    }
}
