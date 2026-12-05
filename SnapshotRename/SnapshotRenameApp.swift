import AppKit
import SwiftUI

@main
struct SnapshotRenameApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        let controller = delegate.controller
        MenuBarExtra(
            "Snapshot Rename", systemImage: controller.phase == .recording ? "record.circle.fill" : "camera.viewfinder"
        ) {
            CaptureMenu(controller: controller)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = CaptureController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch controller.phase {
        case .ready: .terminateNow
        default: .terminateCancel
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stop()
    }
}

private struct CaptureMenu: View {
    let controller: CaptureController

    var body: some View {
        if controller.phase != .ready {
            Text(controller.phase.label)
        }
        if let error = controller.error {
            Text(error)
        }
        if controller.phase == .recording {
            Button("Stop Recording", action: controller.stopRecording)
        } else if controller.phase == .selecting {
            Button("Cancel Selection", action: controller.cancelSelection)
        } else {
            Group {
                Button("Capture Area or Window") { controller.takeScreenshot() }
                Button("Capture Main Display") { controller.takeScreenshot(mainDisplay: true) }
                Divider()
                Button("Record Area") { controller.beginRecording(selectArea: true) }
                Button("Record Display Under Pointer") { controller.beginRecording(selectArea: false) }
            }
            .disabled(!controller.canCapture)
        }
        Divider()
        if let lastSaved = controller.lastSaved {
            Button("Reveal Last Capture") {
                NSWorkspace.shared.activateFileViewerSelecting([lastSaved])
            }
        }
        Button("Open Save Folder") { NSWorkspace.shared.open(controller.folder) }
        Button("Choose Save Folder…", action: controller.chooseFolder)
            .disabled(controller.phase != .ready)
        if controller.pending != nil {
            Button("Retry Save", action: controller.retrySave)
                .disabled(controller.phase != .ready)
        }
        if controller.error != nil {
            Button("Show Pending Captures", action: controller.revealPendingCaptures)
        }
        Divider()
        Toggle("Rename macOS Screenshots", isOn: Binding(
            get: { controller.watchesNativeCaptures }, set: { controller.setWatchesNativeCaptures($0) }
        ))
        if let notice = controller.shortcutNotice {
            Text(notice)
        }
        Button("Reload Shortcuts", action: controller.reloadShortcuts)
        Button("Quit Snapshot Rename") { NSApp.terminate(nil) }
            .disabled(controller.phase != .ready)
    }
}
