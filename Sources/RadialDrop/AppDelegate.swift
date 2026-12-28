import AppKit
import Carbon
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var wheelHotKey: HotKey?
    private var hotKeySubscription: AnyCancellable?
    private let dragMonitor = DragMonitor()
    private let wheel = WheelController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenuBarIcon()

        dragMonitor.onModifierTap = { [weak self] kind, files in
            self?.wheel.show(kind: kind, files: files, at: NSEvent.mouseLocation)
        }
        dragMonitor.onDragEnded = { [weak self] in
            self?.wheel.hideSoon()
        }
        let dragReady = dragMonitor.start()
        Onboarding.showIfNeeded(dragMonitorReady: dragReady)

        // Fires now with the saved value, and again whenever it changes in Settings.
        hotKeySubscription = Settings.shared.$hotKey.sink { [weak self] choice in
            self?.registerHotKey(choice)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty {
            wheel.showWithKeyboard(kind: .convert, files: files)
            return
        }
        for url in urls { handleRadialDropURL(url) }
    }

    private func handleRadialDropURL(_ url: URL) {
        guard url.scheme == "radialdrop" else { return }
        switch url.host {
        case "settings":
            SettingsWindow.shared.show()
            return
        case "welcome":
            Onboarding.show()
            return
        default:
            break
        }
        let files = (try? FinderSelection.urls()) ?? []
        guard !files.isEmpty else {
            HUD.shared.finish("Select files in Finder first")
            return
        }
        switch url.host {
        case "recipe":
            let name = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let destination = SendReady.Destination(rawValue: name) else {
                HUD.shared.finish("✕ Unknown recipe")
                return
            }
            let action = WheelAction(title: destination.title, symbol: "envelope",
                                     work: .eachFile { try await SendReady.prepare($0, for: destination) },
                                     accepts: SendReady.accepts,
                                     afterSuccess: destination == .email ? { SendReady.composeEmail(with: $0) } : nil)
            ActionRunner.run(action, on: files, wheel: .edit)
        case "zip":
            ActionRunner.run(WheelAction(title: "ZIP", symbol: "archivebox", work: .allFiles { try await ArchiveTools.zip($0) }), on: files)
        default:
            wheel.showWithKeyboard(kind: .convert, files: files)
        }
    }

    private func registerHotKey(_ choice: HotKeyChoice) {
        wheelHotKey = nil
        guard let modifiers = choice.carbonModifiers else { return }
        wheelHotKey = HotKey(keyCode: kVK_Space, modifiers: modifiers) { [weak self] in
            self?.openWheelForFinderSelection()
        }
    }

    @objc private func openWheelForFinderSelection() {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else {
            HUD.shared.finish("Select files in Finder first")
            return
        }
        do {
            let files = try FinderSelection.urls()
            guard !files.isEmpty else {
                HUD.shared.finish("Select files in Finder first")
                return
            }
            wheel.showWithKeyboard(kind: .convert, files: files)
        } catch {
            HUD.shared.finish("✕ \(error.localizedDescription)")
        }
    }

    @objc private func openSettings() {
        SettingsWindow.shared.show()
    }

    @objc private func openWelcome() {
        Onboarding.show()
    }

    // MARK: - Menu bar

    private func setUpMenuBarIcon() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = RD.menuBarIcon()
        statusItem.button?.image?.accessibilityDescription = "RadialDrop"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// Rebuilt every time it opens, so the hints reflect the current settings.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let settings = Settings.shared
        menu.removeAllItems()
        menu.addItem(withTitle: "RadialDrop is running", action: nil, keyEquivalent: "")
        for kind in Settings.wheelKinds {
            menu.addItem(withTitle: "Drag + \(settings.key(for: kind).label) → \(kind.title)", action: nil, keyEquivalent: "")
        }
        if settings.hotKey != .off {
            menu.addItem(withTitle: "Finder selection + \(settings.hotKey.label) → wheel", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        let settingsItem = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        let welcomeItem = menu.addItem(withTitle: "Welcome…", action: #selector(openWelcome), keyEquivalent: "")
        welcomeItem.target = self
        menu.addItem(withTitle: "Quit RadialDrop", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
}
