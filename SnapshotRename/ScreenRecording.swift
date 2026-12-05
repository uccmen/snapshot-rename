import AppKit
import ScreenCaptureKit

struct RecordingArea {
    let displayID: CGDirectDisplayID
    let crop: CGRect?

    init?(screen: NSScreen, crop: CGRect? = nil) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        self.displayID = number.uint32Value
        self.crop = crop
    }
}

@MainActor
final class ScreenRecording {
    private let stream: SCStream
    private let delegate: RecordingDelegate

    var results: AsyncStream<Result<Void, Error>> { delegate.results }

    init(area: RecordingArea, file: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == area.displayID }) else {
            throw RecordingError.displayUnavailable
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownApp = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])

        let config = SCStreamConfiguration()
        let crop = area.crop ?? CGRect(origin: .zero, size: filter.contentRect.size)
        if area.crop != nil { config.sourceRect = crop }
        let scale = min(CGFloat(filter.pointPixelScale), 3840 / max(crop.width, crop.height))
        config.width = max(2, Int(crop.width * scale) / 2 * 2)
        config.height = max(2, Int(crop.height * scale) / 2 * 2)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = true

        let delegate = RecordingDelegate()
        let stream = SCStream(filter: filter, configuration: config, delegate: delegate)
        let outputConfig = SCRecordingOutputConfiguration()
        outputConfig.outputURL = file
        outputConfig.outputFileType = .mov
        outputConfig.videoCodecType = .h264
        try stream.addRecordingOutput(SCRecordingOutput(configuration: outputConfig, delegate: delegate))
        self.delegate = delegate
        self.stream = stream
    }

    func start() async throws {
        try await stream.startCapture()
    }

    func stop() async throws {
        try await stream.stopCapture()
    }
}

private final class RecordingDelegate: NSObject, SCRecordingOutputDelegate, SCStreamDelegate, Sendable {
    let results: AsyncStream<Result<Void, Error>>
    private let continuation: AsyncStream<Result<Void, Error>>.Continuation

    override init() {
        (results, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingOldest(1))
        super.init()
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        complete(.success(()))
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        complete(.failure(error))
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        complete(.failure(error))
    }

    private func complete(_ result: Result<Void, Error>) {
        continuation.yield(result)
        continuation.finish()
    }
}

private enum RecordingError: LocalizedError {
    case displayUnavailable

    var errorDescription: String? { "The selected display is no longer available." }
}
