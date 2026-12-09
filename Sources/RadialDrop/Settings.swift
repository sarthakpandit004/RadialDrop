import AppKit
import Carbon

enum ModifierKey: String, CaseIterable, Identifiable {
    case shift, command, control, option

    var id: String { rawValue }

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .shift: return .shift
        case .command: return .command
        case .control: return .control
        case .option: return .option
        }
    }

    var label: String {
        switch self {
        case .shift: return "⇧ Shift"
        case .command: return "⌘ Command"
        case .control: return "⌃ Control"
        case .option: return "⌥ Option"
        }
    }
}

enum HotKeyChoice: String, CaseIterable, Identifiable {
    case controlOptionSpace, optionSpace, controlShiftSpace, optionShiftSpace, off

    var id: String { rawValue }

    var label: String {
        switch self {
        case .controlOptionSpace: return "⌃⌥Space"
        case .optionSpace: return "⌥Space"
        case .controlShiftSpace: return "⌃⇧Space"
        case .optionShiftSpace: return "⌥⇧Space"
        case .off: return "Off"
        }
    }

    /// Carbon modifier mask for RegisterEventHotKey, or nil when disabled.
    var carbonModifiers: Int? {
        switch self {
        case .controlOptionSpace: return controlKey | optionKey
        case .optionSpace: return optionKey
        case .controlShiftSpace: return controlKey | shiftKey
        case .optionShiftSpace: return optionKey | shiftKey
        case .off: return nil
        }
    }
}

/// User preferences, saved in UserDefaults (~/Library/Preferences/com.sarthakpandit.RadialDrop.plist).
/// ObservableObject + @Published lets the SwiftUI settings screen update live.
final class Settings: ObservableObject {
    static let shared = Settings()
    static let wheelKinds: [WheelKind] = [.convert, .edit, .general]
    static let allModifierFlags: NSEvent.ModifierFlags = [.shift, .command, .control, .option]

    private let defaults = UserDefaults.standard

    @Published private(set) var convertKey: ModifierKey
    @Published private(set) var editKey: ModifierKey
    @Published private(set) var generalKey: ModifierKey
    @Published var hotKey: HotKeyChoice {
        didSet { defaults.set(hotKey.rawValue, forKey: "hotKey") }
    }

    /// "Fit size" targets, in kilobytes and megabytes (1 MB = 1,000,000 bytes, like Finder).
    static let imageTargetChoicesKB = [200, 500, 1000, 2000, 5000]
    static let videoTargetChoicesMB = [8, 10, 16, 25, 50, 100]

    @Published var imageTargetKB: Int {
        didSet { defaults.set(imageTargetKB, forKey: "imageTargetKB") }
    }
    @Published var videoTargetMB: Int {
        didSet { defaults.set(videoTargetMB, forKey: "videoTargetMB") }
    }

    var imageTargetBytes: Int64 { Int64(imageTargetKB) * 1000 }
    var videoTargetBytes: Int64 { Int64(videoTargetMB) * 1_000_000 }

    static func sizeLabel(kilobytes: Int) -> String {
        kilobytes >= 1000 ? "\(kilobytes / 1000) MB" : "\(kilobytes) KB"
    }

    private init() {
        let defaults = UserDefaults.standard
        func load<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }
        convertKey = load("key.convert", ModifierKey.shift)
        editKey = load("key.edit", ModifierKey.command)
        generalKey = load("key.general", ModifierKey.control)
        hotKey = load("hotKey", HotKeyChoice.controlOptionSpace)
        imageTargetKB = defaults.object(forKey: "imageTargetKB") as? Int ?? 1000
        videoTargetMB = defaults.object(forKey: "videoTargetMB") as? Int ?? 25
    }

    func key(for kind: WheelKind) -> ModifierKey {
        switch kind {
        case .convert: return convertKey
        case .edit: return editKey
        case .general: return generalKey
        }
    }

    /// Assigns a key to a wheel. If another wheel already used it, the two swap,
    /// so every wheel always has its own key.
    func assign(_ newKey: ModifierKey, to kind: WheelKind) {
        let oldKey = key(for: kind)
        if let clash = Self.wheelKinds.first(where: { $0 != kind && key(for: $0) == newKey }) {
            store(oldKey, for: clash)
        }
        store(newKey, for: kind)
    }

    /// Which wheel (if any) a freshly pressed modifier should open.
    func wheelKind(forNewlyPressed flags: NSEvent.ModifierFlags) -> WheelKind? {
        Self.wheelKinds.first { flags.contains(key(for: $0).flag) }
    }

    private func store(_ key: ModifierKey, for kind: WheelKind) {
        switch kind {
        case .convert: convertKey = key
        case .edit: editKey = key
        case .general: generalKey = key
        }
        defaults.set(key.rawValue, forKey: "key.\(kind)")
    }
}
