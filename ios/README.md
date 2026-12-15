# ios/

The Sidekick iPhone app (Swift + SwiftUI).

There is no Mac in this project and no Xcode project file in the repo. `project.yml` is an
[XcodeGen](https://github.com/yonaskolb/XcodeGen) spec; `.github/workflows/ios.yml` turns it
into `Sidekick.xcodeproj`, builds an unsigned `.ipa` and runs the tests on a simulator.
See [docs/SIDELOAD.md](../docs/SIDELOAD.md) for getting a build onto the iPhone.

| Folder | What is in it |
|---|---|
| `Sidekick/App` | App entry point and `AppModel`, which runs a command from start to finish |
| `Sidekick/Capture` | `CaptureSource` and its sources: mock glasses, phone camera, test image, real glasses (Phase 3) |
| `Sidekick/Services` | Backend client, Keychain, offline queue, remote logs, face blur, speech |
| `Sidekick/Views` | Main screen, status, settings |
| `SidekickTests` | Unit tests |
| `SidekickUITests` | End-to-end tests against a backend started with `serve --fake` |
