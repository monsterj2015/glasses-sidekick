# ios/

The Sidekick iPhone app (Swift + SwiftUI) lands here in Phase 2.

Until then, `.github/workflows/ios.yml` builds Meta's CameraAccess sample straight from
[meta/meta-wearables-dat-ios](https://github.com/meta/meta-wearables-dat-ios) to prove the
build-and-sideload pipeline. The sample is checked out in CI and is not copied into this repo.

There is no Mac in this project: every build and test runs on GitHub Actions. See
[docs/SIDELOAD.md](../docs/SIDELOAD.md) for getting a build onto the iPhone.
