import Foundation

@MainActor
final class NativeCaptureWatcher {
    private var task: Task<Void, Never>?

    func start(onCapture: @escaping @MainActor @Sendable (SavedCapture) -> Void) {
        stop()
        task = Task.detached(priority: .utility) {
            var scan = Scan()
            while !Task.isCancelled {
                for capture in scan.newCaptures(in: Self.systemFolder()) {
                    guard !Task.isCancelled else { return }
                    await onCapture(capture)
                }
                guard (try? await Task.sleep(for: .milliseconds(600))) != nil else { return }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    nonisolated static func systemFolder() -> URL {
        guard let location = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
              !location.isEmpty else { return .desktopDirectory }
        if let url = URL(string: location), url.isFileURL { return url.standardizedFileURL }
        let path = (location as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { return .desktopDirectory }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }

    struct Scan {
        private struct FileVersion: Equatable {
            let size: Int
            let modified: Date
        }

        private struct PendingFile {
            let firstSeen: Date
            var lastVersion: FileVersion?
        }

        private var folder: URL?
        private var watchStarted = Date()
        private var known: Set<URL> = []
        private var pending: [URL: PendingFile] = [:]
        private var processed: Set<FileIdentity> = []

        mutating func newCaptures(in folder: URL, now: Date = Date()) -> [SavedCapture] {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ) else { return [] }
            let files = Set(entries)
            if self.folder != folder {
                self.folder = folder
                watchStarted = now
                known = files
                pending.removeAll()
                return []
            }

            pending = pending.filter { files.contains($0.key) && now.timeIntervalSince($0.value.firstSeen) < 15 }
            for file in files.subtracting(known) { pending[file] = PendingFile(firstSeen: now) }
            known = files

            var ready: [SavedCapture] = []
            for (file, candidate) in pending {
                guard let capture = CaptureFiles.nativeScreenshot(at: file), let identity = capture.identity,
                      let values = try? FileManager.default.attributesOfItem(atPath: file.path),
                      let size = values[.size] as? Int, size > 0,
                      let modified = values[.modificationDate] as? Date else { continue }
                guard modified >= watchStarted, !processed.contains(identity) else {
                    pending.removeValue(forKey: file)
                    continue
                }
                let version = FileVersion(size: size, modified: modified)
                guard candidate.lastVersion == version else {
                    pending[file]?.lastVersion = version
                    continue
                }
                pending.removeValue(forKey: file)
                processed.insert(identity)
                ready.append(capture)
            }
            return ready
        }
    }
}
