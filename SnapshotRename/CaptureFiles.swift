import Darwin
import Foundation

enum CaptureKind: Sendable {
    case screenshot
    case recording

    var title: String { self == .screenshot ? "Screenshot" : "Screen Recording" }
    var fileExtension: String { self == .screenshot ? "png" : "mov" }
}

struct StagedCapture: Sendable {
    let file: URL
    let kind: CaptureKind
    let date: Date

    init(kind: CaptureKind, stagingFolder: URL? = nil) throws {
        self.kind = kind
        self.date = Date()
        let directory = try (stagingFolder ?? CaptureFiles.stagingFolder()).appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        self.file = directory.appending(path: "Capture.\(kind.fileExtension)")
    }

    func discard() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    func discardIfEmpty() {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size == 0 { discard() }
    }
}

struct SavedCapture: Sendable, Equatable {
    let file: URL
    let kind: CaptureKind
    let identity: FileIdentity?
}

struct FileIdentity: Sendable, Hashable {
    let device: dev_t
    let inode: ino_t
    let createdSeconds: Int
    let createdNanoseconds: Int

    init?(_ file: URL) {
        var info = stat()
        let status = file.withUnsafeFileSystemRepresentation { path in lstat(path, &info) }
        guard status == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        device = info.st_dev
        inode = info.st_ino
        createdSeconds = info.st_birthtimespec.tv_sec
        createdNanoseconds = info.st_birthtimespec.tv_nsec
    }
}

enum CaptureFiles {
    private static let appCaptureAttribute = "com.uccmen.snapshot-rename.capture"

    static func stagingFolder() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let folder = support.appending(path: "Snapshot Rename/Pending", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        return folder
    }

    static func cleanTitle(_ value: String) -> String? {
        let firstLine = value.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let normalized = firstLine.precomposedStringWithCanonicalMapping.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`")))
        let stem = [".png", ".mov"].first { normalized.hasSuffix($0) }
            .map { normalized.dropLast($0.count) } ?? normalized[...]
        let words = stem.split { !$0.isLetter && !$0.isNumber }
        let slug = words.joined(separator: "-")
        var title = ""
        var byteCount = 0
        for character in slug {
            let size = String(character).utf8.count
            guard byteCount + size <= 160 else { break }
            title.append(character)
            byteCount += size
        }
        let trimmed = title.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? nil : trimmed
    }

    static func fallbackTitle(for kind: CaptureKind, date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        let prefix = kind == .screenshot ? "screenshot" : "screen-recording"
        return "\(prefix)-\(formatter.string(from: date))"
    }

    static func save(_ capture: StagedCapture, to folder: URL) throws -> SavedCapture {
        capture.file.withUnsafeFileSystemRepresentation { path in
            var marked: UInt8 = 1
            _ = setxattr(path, appCaptureAttribute, &marked, 1, 0, XATTR_NOFOLLOW)
        }
        let name = fallbackTitle(for: capture.kind, date: capture.date)
        let saved: SavedCapture
        do {
            saved = try move(capture.file, kind: capture.kind, named: name, extension: capture.kind.fileExtension, to: folder)
        } catch let error as POSIXError where error.code == .EXDEV {
            let copy = folder.appending(path: ".snapshot-rename-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: copy) }
            try FileManager.default.copyItem(at: capture.file, to: copy)
            saved = try move(copy, kind: capture.kind, named: name, extension: capture.kind.fileExtension, to: folder)
        }
        capture.discard()
        return saved
    }

    static func rename(_ capture: SavedCapture, title: String) throws -> SavedCapture {
        guard let name = cleanTitle(title), let identity = capture.identity else { return capture }
        return try move(capture.file, kind: capture.kind, named: name,
                        extension: capture.file.pathExtension, to: capture.file.deletingLastPathComponent(), matching: identity)
    }

    static func nativeScreenshot(at file: URL) -> SavedCapture? {
        guard ["png", "jpg", "jpeg", "tiff", "tif", "heic", "gif", "bmp", "webp", "pdf"].contains(file.pathExtension.lowercased()),
              let identity = FileIdentity(file),
              hasAttribute("com.apple.metadata:kMDItemIsScreenCapture", at: file),
              !hasAttribute(appCaptureAttribute, at: file) else { return nil }
        return SavedCapture(file: file, kind: .screenshot, identity: identity)
    }

    private static func hasAttribute(_ name: String, at file: URL) -> Bool {
        file.withUnsafeFileSystemRepresentation { getxattr($0, name, nil, 0, 0, XATTR_NOFOLLOW) > 0 }
    }

    private static func move(
        _ source: URL, kind: CaptureKind, named name: String, extension fileExtension: String,
        to folder: URL, matching expected: FileIdentity? = nil
    ) throws -> SavedCapture {
        let identity = FileIdentity(source)
        var index = 1
        while true {
            if let expected, FileIdentity(source) != expected { throw POSIXError(.ENOENT) }
            let stem = index == 1 ? name : "\(name)-\(index)"
            let destination = folder.appending(path: "\(stem).\(fileExtension)")
            if source == destination { return SavedCapture(file: source, kind: kind, identity: identity) }
            let result = source.withUnsafeFileSystemRepresentation { from in
                destination.withUnsafeFileSystemRepresentation { to in
                    renameatx_np(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                }
            }
            switch result {
            case 0:
                return SavedCapture(file: destination, kind: kind, identity: identity)
            case EEXIST:
                index += 1
            default:
                throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO)
            }
        }
    }
}
