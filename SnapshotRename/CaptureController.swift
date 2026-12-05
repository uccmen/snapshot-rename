import AppKit
import Observation
import OSLog

@MainActor
@Observable
final class CaptureController {
    private static let logger = Logger(subsystem: "com.uccmen.snapshot-rename", category: "Capture")

    enum Phase {
        case ready
        case capturing
        case saving

        var label: String {
            switch self {
            case .ready: "Ready"
            case .capturing: "Capturing screenshot…"
            case .saving: "Saving capture…"
            }
        }
    }

    private(set) var phase = Phase.ready
    private var lastCapture: SavedCapture?
    private(set) var error: String?
    private(set) var shortcutNotice: String?
    private(set) var pending: StagedCapture?
    private(set) var watchesNativeCaptures = UserDefaults.standard.object(forKey: "watchNativeCaptures") as? Bool ?? true
    private(set) var folder: URL {
        didSet { UserDefaults.standard.set(folder.path, forKey: "saveFolder") }
    }

    private let shortcuts = Shortcuts()
    private let nativeWatcher = NativeCaptureWatcher()
    private var captureMenuIsOpen = false
    private var selectedMenuAction: (() -> Void)?

    var canCapture: Bool { phase == .ready && pending == nil && !captureMenuIsOpen }
    var lastSaved: URL? { lastCapture?.file }

    init() {
        if let path = UserDefaults.standard.string(forKey: "saveFolder"), !path.isEmpty {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            folder = URL.desktopDirectory
        }
    }

    func reloadShortcuts() {
        shortcutNotice = shortcuts.register(useNativeShortcuts: watchesNativeCaptures) { [weak self] action in
            switch action {
            case .screenshot: self?.takeScreenshot()
            case .captureMenu: self?.showCaptureMenu()
            }
        }
    }

    func start() {
        reloadShortcuts()
        if watchesNativeCaptures {
            nativeWatcher.start { [weak self] capture in
                Self.logger.notice("Detected a macOS screenshot.")
                self?.nameCapture(capture)
            }
        }
    }

    func setWatchesNativeCaptures(_ enabled: Bool) {
        watchesNativeCaptures = enabled
        UserDefaults.standard.set(enabled, forKey: "watchNativeCaptures")
        nativeWatcher.stop()
        start()
    }

    func stop() {
        nativeWatcher.stop()
        shortcuts.unregister()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Capture Folder"
        panel.prompt = "Choose"
        panel.directoryURL = folder
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        NSApp.activate()
        panel.begin { [weak self] response in
            guard response == .OK, let target = panel.url else { return }
            self?.folder = target
        }
    }

    func showCaptureMenu() {
        guard canCapture else { return }
        let menu = NSMenu(title: "Capture")
        menu.addItem(menuItem("Capture Area or Window", #selector(captureAreaOrWindow)))
        menu.addItem(menuItem("Capture Main Display", #selector(captureMainDisplay)))
        captureMenuIsOpen = true
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        captureMenuIsOpen = false
        let action = selectedMenuAction
        selectedMenuAction = nil
        action?()
    }

    private func menuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func captureAreaOrWindow() {
        selectedMenuAction = { [weak self] in self?.takeScreenshot() }
    }

    @objc private func captureMainDisplay() {
        selectedMenuAction = { [weak self] in self?.takeScreenshot(mainDisplay: true) }
    }

    func takeScreenshot(mainDisplay: Bool = false) {
        guard canCapture else { return }
        error = nil
        phase = .capturing
        Task {
            var capture: StagedCapture?
            do {
                let staged = try StagedCapture()
                capture = staged
                if mainDisplay { try await Task.sleep(for: .milliseconds(150)) }
                if try await ScreenshotCapture.take(mainDisplay: mainDisplay, to: staged.file) {
                    await save(staged)
                } else {
                    staged.discard()
                    phase = .ready
                }
            } catch {
                capture?.discardIfEmpty()
                report(error)
            }
        }
    }

    func retrySave() {
        guard phase == .ready, let pending else { return }
        phase = .saving
        Task { await save(pending) }
    }

    func revealPendingCaptures() {
        if let folder = try? CaptureFiles.stagingFolder() {
            NSWorkspace.shared.open(folder)
        }
    }

    private func save(_ capture: StagedCapture) async {
        phase = .saving
        let destination = folder
        do {
            let saved = try await Task.detached {
                try CaptureFiles.save(capture, to: destination)
            }.value
            pending = nil
            error = nil
            phase = .ready
            nameCapture(saved)
        } catch {
            pending = capture
            report(SaveError(details: error.localizedDescription))
        }
    }

    private func nameCapture(_ saved: SavedCapture) {
        lastCapture = saved
        Task {
            guard let title = await CaptureNaming.title(for: saved) else {
                Self.logger.notice("No descriptive name found for the saved capture.")
                return
            }
            do {
                let renamed = try await Task.detached {
                    try CaptureFiles.rename(saved, title: title)
                }.value
                if lastCapture == saved { lastCapture = renamed }
                Self.logger.notice("Finished naming the saved capture.")
            } catch {
                let failure = error as NSError
                Self.logger.notice("Could not rename the saved capture (\(failure.domain, privacy: .public) \(failure.code)).")
            }
        }
    }

    private func report(_ problem: Error) {
        error = problem.localizedDescription
        phase = .ready
    }
}

private struct SaveError: LocalizedError {
    let details: String
    var errorDescription: String? { "Couldn’t save the capture. \(details) Choose another folder and retry." }
}
