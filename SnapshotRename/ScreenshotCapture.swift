import Foundation

enum ScreenshotCapture {
    static func take(mainDisplay: Bool, to output: URL) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let errors = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = [mainDisplay ? "-m" : "-i", "-x", "-t", "png", output.path]
            process.standardError = errors
            process.terminationHandler = { completed in
                let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if size > 0, completed.terminationStatus == 0 {
                    continuation.resume(returning: true)
                    return
                }

                let data = errors.fileHandleForReading.readDataToEndOfFile()
                let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if (!mainDisplay && (completed.terminationStatus == 0 || message.localizedCaseInsensitiveContains("cancel")))
                    || (!mainDisplay && size == 0 && message.isEmpty) {
                    continuation.resume(returning: false)
                } else {
                    continuation.resume(throwing: ScreenshotError(message: message))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

private struct ScreenshotError: LocalizedError {
    let message: String

    var errorDescription: String? {
        let details = message.isEmpty ? "" : " \(message)"
        return "Screenshot capture failed.\(details) Check the app’s screen recording permission."
    }
}
