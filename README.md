# Snapshot Rename

A native macOS menu bar app that gives screenshots descriptive filenames using on-device Apple Intelligence and Vision text recognition. Keep using Apple’s screenshot shortcuts, and Snapshot Rename renames the files after macOS saves them.

## Run it

Requires macOS 26 or later. To build from source, open `SnapshotRename.xcodeproj` in Xcode 27 or later, select the **Snapshot Rename** scheme, and choose **Run**. The camera icon appears in the menu bar. You can also build from Terminal.

```sh
xcodebuild -project SnapshotRename.xcodeproj -scheme "Snapshot Rename" \
  -configuration Release -derivedDataPath DerivedData build
open "DerivedData/Build/Products/Release/Snapshot Rename.app"
```

| Shortcut | Action |
| --- | --- |
| ⇧⌘4 | Use Apple’s crosshair to capture an area or press Space to capture a window. |
| ⇧⌘5 | Use Apple’s Screenshot toolbar to take a screenshot or start a screen recording. |
| ⌥⇧⌘4 | Use Snapshot Rename’s area or window capture. |
| ⌥⇧⌘5 | Open Snapshot Rename’s capture menu or stop its active recording. |

With **Rename macOS Screenshots** enabled, Snapshot Rename checks Apple’s Screenshot save location for new screenshots while the app is running. It leaves existing files, clipboard captures, and Apple screen recordings alone. To dedicate the standard shortcuts to Snapshot Rename, turn off **Rename macOS Screenshots**, disable the two conflicting macOS bindings in **System Settings → Keyboard → Keyboard Shortcuts → Screenshots**, and select **Reload Shortcuts** in Snapshot Rename.

macOS may ask for access to the folder where Apple saves screenshots. Snapshot Rename’s own capture and recording controls can also prompt for **Screen & System Audio Recording** access. Enable access in **Privacy & Security** when prompted. Snapshot Rename’s own captures save to Desktop by default. Use **Choose Save Folder…** to change their destination.

## How saving works

Apple screenshots keep their system filename until Snapshot Rename finds a descriptive name. Captures started in Snapshot Rename save first under a timestamped name. The app uses Vision text recognition and, when available, Apple Intelligence. On macOS 27, the on-device model can also analyze the image or sampled frames from a recording started in Snapshot Rename. If the app can't find a suitable name, the file keeps its existing name.

Filenames are lowercase and dash-separated, such as `gitlab-pipeline-failure.png`. Duplicates use a numbered suffix, such as `gitlab-pipeline-failure-2.png`. If saving fails, choose another folder and use **Retry Save**. **Show Pending Captures** opens the recovery folder from the error state. Staged files that survive a force quit are in `~/Library/Application Support/Snapshot Rename/Pending`.

The app runs its analysis locally and requires no subscription, account, or API key.

## Development signing

The project builds with ad hoc signing by default. To use an existing Apple Development certificate for local Debug builds, add an ignored `LocalSigning.xcconfig` file at the project root with your team ID.

```xcconfig
CODE_SIGN_IDENTITY[config=Debug] = Apple Development
DEVELOPMENT_TEAM[config=Debug] = YOUR_TEAM_ID
```

## License

[MIT](LICENSE)
