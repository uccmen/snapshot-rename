import AppKit
import Observation
import OSLog

@MainActor
@Observable
final class CaptureController {
    private static let logger = Logger(subsystem: "com.uccmen.snapshot-rename", category: "Capture")

    enum Phase {
        case ready
        case selecting
        case capturing
        case recording
        case finishing
        case saving

        var label: String {
            switch self {
            case .ready: "Ready"
            case .selecting: "Select a recording area…"
            case .capturing: "Capturing screenshot…"
            case .recording: "Recording screen"
            case .finishing: "Finishing recording…"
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
    private let picker = RegionPicker()
    private var recorder: ScreenRecording?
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
                Self.logger.notice("Detected a macOS \(capture.kind.title, privacy: .public).")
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
        if phase == .recording {
            stopRecording()
            return
        }
        if phase == .selecting {
            picker.cancel()
            return
        }
        guard canCapture else { return }
        let menu = NSMenu(title: "Capture")
        menu.addItem(menuItem("Capture Area or Window", #selector(captureAreaOrWindow)))
        menu.addItem(menuItem("Capture Main Display", #selector(captureMainDisplay)))
        menu.addItem(.separator())
        menu.addItem(menuItem("Record Area", #selector(recordArea)))
        menu.addItem(menuItem("Record Display Under Pointer", #selector(recordDisplay)))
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

    @objc private func recordArea() {
        selectedMenuAction = { [weak self] in self?.beginRecording(selectArea: true) }
    }

    @objc private func recordDisplay() {
        selectedMenuAction = { [weak self] in self?.beginRecording(selectArea: false) }
    }

    func takeScreenshot(mainDisplay: Bool = false) {
        guard canCapture else { return }
        error = nil
        phase = .capturing
        Task {
            var capture: StagedCapture?
            do {
                let staged = try StagedCapture(kind: .screenshot)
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

    func beginRecording(selectArea: Bool) {
        guard canCapture else { return }
        error = nil
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            error = "Allow Snapshot Rename in Privacy & Security → Screen & System Audio Recording, then reopen the app."
            return
        }
        phase = selectArea ? .selecting : .capturing
        Task {
            let area: RecordingArea?
            if selectArea {
                area = await picker.select()
            } else {
                let point = NSEvent.mouseLocation
                area = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)
                    .flatMap { RecordingArea(screen: $0) }
            }
            guard let area else {
                phase = .ready
                return
            }
            phase = .capturing
            var capture: StagedCapture?
            do {
                let staged = try StagedCapture(kind: .recording)
                capture = staged
                let recording = try await ScreenRecording(area: area, file: staged.file)
                try await recording.start()
                recorder = recording
                phase = .recording

                for await result in recording.results {
                    recorder = nil
                    try result.get()
                    await save(staged)
                }
            } catch {
                recorder = nil
                capture?.discardIfEmpty()
                report(error)
            }
        }
    }

    func stopRecording() {
        guard phase == .recording, let recorder else { return }
        phase = .finishing
        Task {
            do {
                try await recorder.stop()
            } catch {
                if self.recorder === recorder {
                    phase = .recording
                    self.error = error.localizedDescription
                }
            }
        }
    }

    func cancelSelection() {
        picker.cancel()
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
