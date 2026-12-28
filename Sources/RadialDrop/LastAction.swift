import Foundation

/// Remembers the last completed wheel action so the next matching selection can repeat it.
enum LastAction {
    private static let titleKey = "lastAction.title"
    private static let wheelKey = "lastAction.wheel"

    static func remember(title: String, wheel: WheelKind) {
        UserDefaults.standard.set(title, forKey: titleKey)
        UserDefaults.standard.set(wheel.storageName, forKey: wheelKey)
    }

    static func title(for wheel: WheelKind) -> String? {
        guard UserDefaults.standard.string(forKey: wheelKey) == wheel.storageName else { return nil }
        return UserDefaults.standard.string(forKey: titleKey)
    }
}

extension WheelKind {
    var storageName: String {
        switch self {
        case .convert: return "convert"
        case .edit: return "edit"
        case .general: return "general"
        }
    }
}
