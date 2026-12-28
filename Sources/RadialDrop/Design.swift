import AppKit
import SwiftUI

/// RadialDrop visual identity: a precision instrument.
/// Ink and paper surfaces, one ember accent, hairline structure.
enum RD {
    // MARK: - Color

    static let ember = NSColor(calibratedRed: 0.78, green: 0.42, blue: 0.24, alpha: 1)
    static let emberSoft = NSColor(calibratedRed: 0.78, green: 0.42, blue: 0.24, alpha: 0.16)
    static let inkBlue = NSColor(calibratedRed: 0.33, green: 0.48, blue: 0.58, alpha: 1)
    static let olive = NSColor(calibratedRed: 0.38, green: 0.50, blue: 0.40, alpha: 1)

    static var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static var canvas: NSColor { dynamic(light: paper, dark: ink) }
    static var surface: NSColor { dynamic(light: paperRaised, dark: inkRaised) }
    static var surfaceQuiet: NSColor { dynamic(light: paperQuiet, dark: inkQuiet) }
    static var hairline: NSColor { dynamic(light: NSColor(calibratedWhite: 0.18, alpha: 0.12),
                                           dark: NSColor(calibratedWhite: 1, alpha: 0.10)) }
    static var label: NSColor { dynamic(light: ink, dark: paper) }
    static var secondaryLabel: NSColor { dynamic(light: NSColor(calibratedWhite: 0.28, alpha: 0.72),
                                                 dark: NSColor(calibratedWhite: 0.92, alpha: 0.62)) }
    static var selectedLabel: NSColor { .white }

    static let paper = NSColor(calibratedRed: 0.96, green: 0.94, blue: 0.91, alpha: 1)
    static let paperRaised = NSColor(calibratedRed: 0.99, green: 0.98, blue: 0.96, alpha: 1)
    static let paperQuiet = NSColor(calibratedRed: 0.91, green: 0.88, blue: 0.84, alpha: 1)
    static let ink = NSColor(calibratedRed: 0.09, green: 0.08, blue: 0.07, alpha: 1)
    static let inkRaised = NSColor(calibratedRed: 0.14, green: 0.13, blue: 0.12, alpha: 1)
    static let inkQuiet = NSColor(calibratedRed: 0.18, green: 0.16, blue: 0.15, alpha: 1)

    static func accent(for kind: WheelKind) -> NSColor {
        switch kind {
        case .convert: return ember
        case .edit: return inkBlue
        case .general: return olive
        }
    }

    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    // MARK: - Type

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }

    // MARK: - Motion

    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static var appearDuration: TimeInterval { reduceMotion ? 0 : 0.12 }
    static var fadeDuration: TimeInterval { reduceMotion ? 0 : 0.10 }

    // MARK: - Marks

    static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 2.2, dy: 2.2))
            ring.lineWidth = 1.5
            NSColor.black.setStroke()
            ring.stroke()

            let drop = NSBezierPath()
            drop.move(to: NSPoint(x: 9, y: 4.2))
            drop.curve(to: NSPoint(x: 9, y: 8.4),
                       controlPoint1: NSPoint(x: 6.6, y: 5.6),
                       controlPoint2: NSPoint(x: 6.8, y: 8.4))
            drop.curve(to: NSPoint(x: 9, y: 4.2),
                       controlPoint1: NSPoint(x: 11.2, y: 8.4),
                       controlPoint2: NSPoint(x: 11.4, y: 5.6))
            NSColor.black.setFill()
            drop.fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    static func applyWindowChrome(_ window: NSWindow) {
        window.titlebarAppearsTransparent = false
        window.backgroundColor = canvas
        window.isMovableByWindowBackground = false
        window.appearance = nil
    }
}

extension Color {
    static let rdEmber = Color(nsColor: RD.ember)
    static let rdCanvas = Color(nsColor: RD.canvas)
    static let rdSurface = Color(nsColor: RD.surface)
    static let rdSurfaceQuiet = Color(nsColor: RD.surfaceQuiet)
    static let rdHairline = Color(nsColor: RD.hairline)
    static let rdSecondary = Color(nsColor: RD.secondaryLabel)
    static let rdOlive = Color(nsColor: RD.olive)
    static let rdInkBlue = Color(nsColor: RD.inkBlue)
}

extension WheelKind {
    var mark: String {
        switch self {
        case .convert: return "arrow.triangle.2.circlepath"
        case .edit: return "slider.horizontal.3"
        case .general: return "square.and.arrow.up"
        }
    }
}

/// Shared window body used by editors, results, welcome, and phone share.
struct RDScreen<Content: View, Footer: View>: View {
    let eyebrow: String
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(eyebrow.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(Color.rdEmber)
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 16)

            content
                .padding(.horizontal, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider().overlay(Color.rdHairline)
            footer
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
        }
        .background(Color.rdCanvas)
    }
}

struct RDStatusRow: View {
    let ok: Bool
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? Color.rdEmber : Color.orange)
                .font(.system(size: 14, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

struct RDKeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.rdSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.rdHairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
