# DAT notes

What Meta's Wearables Device Access Toolkit (DAT) actually allows, as read from the official docs on 2026-12-14 with `search_dat_docs` (docs v1.1) and from the SDK repo at tag 1.1.1, then updated for **1.2.0 on 2026-12-17** (docs v1.2, the changelog, the `.swiftinterface` files at tag 1.2.0 and the samples at main's "Release 1.2.0" commit; see section 15). Nothing here is from memory. Re-check a section before writing code against it; the experimental APIs can change between minor releases.

Doc root: https://wearables.developer.meta.com/docs/develop/dat/
API index for tools: https://wearables.developer.meta.com/llms.txt
iOS API reference: https://wearables.developer.meta.com/docs/reference/ios_swift/dat/latest

## 1. Versions and requirements

- SDK: [meta/meta-wearables-dat-ios](https://github.com/meta/meta-wearables-dat-ios), latest tag **1.2.0** (2026-12-17; Sidekick pins it in `ios/project.yml`). Added through Swift Package Manager. Modules used so far: `MWDATCore`, `MWDATCamera`, `MWDATMockDevice`, `MWDATMockDeviceTestClient`; also `MWDATSpeech`, `MWDATInputs`, `MWDATMotion`. Adding the package does not link every product, so each module must be added to the target.
- Repo layout gotcha: the version tags (`1.1.1` and so on) contain only the prebuilt `.xcframework` files and `Package.swift`. The sample apps, plugin and skills live on the `main` branch. CI pins the sample to main's "Release 1.2.0" commit (`0b53e63`), whose project pins the SDK to exactly 1.2.0. The tags do carry each module's `.swiftinterface` (`<Module>.xcframework/ios-arm64/.../arm64-apple-ios.swiftinterface`), which is the quickest way to confirm a signature without a Mac.
- iOS 17.2+, Xcode 26.4+, Swift 6.3+ ([getting started](https://wearables.developer.meta.com/docs/develop/dat/getting-started-toolkit), sample README).
- Supported glasses include Ray-Ban Meta Gen 1 and Gen 2.
- The Meta AI app and glasses firmware must be at least the versions on the [Version Dependencies](https://wearables.developer.meta.com/docs/develop/dat/version-dependencies) page for the SDK release (read on the site 2026-12-17):

| SDK | Meta AI app (iOS and Android) | Ray-Ban Meta firmware (also Optics, Oakley, Meta Ray-Ban Display) |
|---|---|---|
| 1.0.0 | V290 | V128 |
| 1.0.1 | V292 | V128 |
| 1.1.0 | V292 | V130 |
| **1.2.0** | **V302** | **V130** |

  The page does not split Ray-Ban Meta Gen 1 and Gen 2. In code: `DATVersions` (ios/Sidekick/Capture/DATStatus.swift). DAT does **not** report the Meta AI app version or the firmware number to an app. What it does report: the device's `compatibility()` / `DeviceState.compatibility` (`compatible`, `deviceUpdateRequired` = firmware too old, fix with `Wearables.shared.openFirmwareUpdate()`; `sdkUpdateRequired` = rebuild the app), `deviceType()`, `name`, and the session error `datAppOnTheGlassesUpdateRequired` (fix with `openDATGlassesAppUpdate()`, then a new session). Both `open...` calls fail with `NavigationError` if Meta AI is missing or the app is not registered. Check the two numbers by hand in the Meta AI app on Dec 25.
- App Store publishing is not supported: the SDK uses the `ExternalAccessory` framework, which leads to rejection. Irrelevant for a personal sideloaded app.

## 2. Registration and permissions

Docs: [iOS integration](https://wearables.developer.meta.com/docs/develop/dat/build-integration-ios), [permissions and registration](https://wearables.developer.meta.com/docs/develop/dat/permissions-requests).

- Call `Wearables.configure()` at launch, then use `Wearables.shared`.
- `Wearables.shared.startRegistration()` opens the Meta AI app; Meta AI calls back into the app with a URL. Forward that URL unchanged to `Wearables.shared.handleUrl(_:)` (SwiftUI: `.onOpenURL`). It returns `false` for URLs that aren't DAT's.
- Observe `registrationStateStream()` and `devicesStream()`.
- `createSession(deviceSelector:)` throws `DeviceSessionError.notRegistered` until registration state is `.registered`. Unregistering stops every active session.
- Device permissions are separate from registration and are granted in the Meta AI app ("Allow once" or "Allow always"): `checkPermissionStatus(.camera)`, `requestPermission(.camera)`. `Permission.microphone` exists and is required by Speech.
- Without registration, permission requests fail. With registration but no camera permission, the app connects but can't use the camera.
- `RegistrationError`: `alreadyRegistered`, `configurationInvalid`, `metaAINotInstalled`, `networkUnavailable`, `unauthorized`, `unknown`.

Required `Info.plist` content:

| Key | Purpose |
|---|---|
| `MWDAT > AppLinkURLScheme` | Callback URL Meta AI uses. Developer Mode: a custom scheme such as `sidekick://`, also registered under `CFBundleURLTypes`. Production: an HTTPS Universal Link with Associated Domains, which a free Apple ID can't sign, and which we don't need |
| `MWDAT > MetaAppID`, `ClientToken` | From the Wearables Developer Center project. Not needed in Developer Mode (the sample leaves them empty) |
| `MWDAT > TeamID` | Apple Team ID. Used for attestation, which Developer Mode skips |
| `UIBackgroundModes` | Must include `bluetooth-central`. The sample also lists `processing`, `audio`, `bluetooth-peripheral` |
| `NSBluetoothAlwaysUsageDescription` | Must be non-empty or the SDK can't use Bluetooth LE |
| `NSLocalNetworkUsageDescription`, `NSBonjourServices` with `_bonjour._tcp` | Needed for Wi-Fi camera streaming |
| `MWDAT > Analytics > OptOut` = true | Turns off DAT telemetry and crash reporting ([telemetry](https://wearables.developer.meta.com/docs/develop/dat/telemetry)). Plan: set it |

Pre-processing `Info.plist` strips everything after `//` in the callback URL unless `-traditional-cpp` is set. Avoid pre-processing.

## 3. Session lifecycle

Docs: [session lifecycle](https://wearables.developer.meta.com/docs/develop/dat/lifecycle-events), [device state](https://wearables.developer.meta.com/docs/develop/dat/device-state).

- Everything runs inside a `DeviceSession`. One session per device at a time.
- `DeviceSessionState`: `idle`, `starting`, `started`, `paused`, `stopping`, `stopped`. **`stopped` is terminal**: create a new session, don't restart the old one.
- `start()`, `pause()`, `resume()` and `stop()` return immediately; the state changes only when the glasses confirm. Wait for the observed state before the next call. `pause()` is a no-op outside `started`; `resume()` is a no-op outside `paused`.
- Never restart a paused session; call `resume()`.
- Things the wearer does that the app must expect:

| Action | Effect |
|---|---|
| One-finger single tap on the touchpad | Pauses or resumes the session. The app never receives the tap |
| One-finger tap and hold | Stops the session |
| Closing the hinges | Disconnects Bluetooth, stops streams, forces `stopped`. Reopening restores Bluetooth but does not restart the session |
| Taking the glasses off | Can pause or stop the session when wear detection is on |

- While paused the connection stays alive, but streams deliver no data.
- Device state: `device.addDeviceStateListener` fires at once and on every change with `batteryLevel`, `chargingState`, `donState`, `hingeState`, `thermalLevel`, `linkState`, `compatibility`. Use `addLinkStateListener` for raw connect/disconnect. Keep the returned tokens alive (for example in a `ListenerTokenBag`), or the callbacks stop.
- Stream refusals for heat or power arrive as `StreamError.thermalHot`, `.batteryLow`, `.peakPowerLimit` (1.1.0 renamed these from the older `thermalCritical` family).
- Other session errors worth handling: `notRegistered`, `insufficientSDKVersion` (terminal: rebuild with a newer SDK), `datAppOnTheGlassesUpdateRequired`, and `dwaOutOfStuRange` (a non-blocking compatibility warning; Sidekick logs it and carries on). The older `thermalCritical`, `thermalEmergency`, `batteryCritical` and `peakPowerShutdown` are still on `DeviceSessionError` in 1.2.0.
- **1.2.0:** `DeviceSessionError.deviceNotWorn`: a session that can't start because the glasses are not being worn reports this instead of `unexpectedError`. Ask the wearer to put them on, then create and start a new session. Sidekick says "Put your glasses on, then try again."
- Thermal levels ([device-state](https://wearables.developer.meta.com/docs/develop/dat/device-state), "Respond to thermal level"): `severe` throttles; at `critical` and above the device "may become unavailable" and sessions may be denied or ended. Sidekick warns at `severe` ("getting hot") and `critical`+ ("too hot"), battery at 15% and 5%, each at most once every 10 minutes (`WarningGate`).
- The sample ends its session whenever the app goes to the background.

## 4. Camera streaming

Docs: [streaming](https://wearables.developer.meta.com/docs/develop/dat/streaming), [stream processing](https://wearables.developer.meta.com/docs/develop/dat/camera-stream-processing).

- `session.addCamera(config:)` returns a `Camera`; its `stream` child delivers frames. `StreamState`: `stopping`, `stopped`, `waitingForDevice`, `starting`, `streaming`, `paused`.
- `StreamConfiguration(videoCodec:resolution:frameRate:)`. Resolutions: `low` 360x640, `medium` 504x896, `high` 720x1280, all 9:16 portrait and all covering the same field of view.
- **Frame rate must be one of 2, 7, 15, 24 or 30 fps.**
- The SDK lowers quality on its own when bandwidth drops: first resolution by one step, then frame rate, never below 15 fps. Frames can look worse than the reported resolution because per-frame compression also adapts. Asking for a lower resolution or frame rate can give a sharper image.
- Frames: `stream.videoFramePublisher.listen { frame in frame.makeUIImage() }`.
- 1.1.1 fixed a bug that capped streams at 500 kbps.
- **1.2.0: a stream the glasses end now stops, it no longer pauses.** A camera or audio failure, another app or the system taking the camera, a shutdown, unsupported firmware, a blocked camera LED, inactivity, a phone-side error or an unknown reason gives `StreamError.videoStreamingError` (or `audioStreamingError`) and `stopped`. Before, the stream paused and never resumed. Docs, "Handle stream stops and errors" ([streaming](https://wearables.developer.meta.com/docs/develop/dat/streaming)): if the `Camera` is still started, call `start()` on its stream again; if it is stopping or stopped, add a new camera; if the session is no longer started, start a new session first. Sidekick restarts once (it stops the camera when its stream stops, so a restart is a new camera), and if the stream stops again it says so in plain words. `paused` now only comes from the wearer (a touchpad tap) and is never undone by the app.
- **1.2.0:** `StreamError.localNetworkPermissionDenied`: the Wi-Fi link failed because the app lacks Local Network permission (before: `deviceNotConnected`). Sidekick says "Allow Local Network for Sidekick in Settings > Privacy & Security > Local Network."

**Transport, and the free-signing risk.** The streaming page talks about Bluetooth Classic bandwidth. The iOS integration page says that with the standard `Info.plist`, camera streaming runs over a Wi-Fi network hosted by the glasses, that the app needs the Hotspot Configuration capability (`com.apple.developer.networking.HotspotConfiguration`) to join it, and that without Wi-Fi the integration "will continue over Bluetooth LE, but without streaming". Meta's sample requests that entitlement plus `com.apple.developer.networking.wifi-info`. See section 13.

## 5. Photos: in-stream vs. standalone

Docs: [streaming](https://wearables.developer.meta.com/docs/develop/dat/streaming), [camera capture](https://wearables.developer.meta.com/docs/develop/dat/camera-capture).

| | In-stream `stream.capturePhoto(format:)` | Standalone `camera.photo` |
|---|---|---|
| Status | Stable API | Experimental: usable by every developer, not publishable |
| Needs | An active stream | The stream stopped. Stream and Photo share the camera hardware and the SDK does not arbitrate |
| Quality | A still tied to the stream's narrower 9:16 crop | `PhotoResolution` small 480p, medium 720p (default), large 1080p, full 4032x3024; `PhotoQuality` low / medium / high |
| Result | `stream.photoDataPublisher` | Photo publisher, with transfer progress events |
| Timeout | `StreamError.photoCaptureFailed` after 10 s | A disconnect shows up as `captureFailure` only after a 30 s silence |

Standalone capture rules:
- iOS needs an explicit `photo.start()` after listeners are registered.
- Keep at most one capture in flight. Results carry no request ID.
- On iOS, photos the wearer takes with the glasses' own shutter button arrive on the same publisher.
- Startup fails intermittently (`sessionSetupFailed`). Meta's guidance: wait for `started` under a timeout; on failure stop the camera, call `addCamera()` again (a stopped camera is invalid) and retry once; only then tell the user.
- iOS never emits `deviceDisconnected`; treat a `captureFailure` with no transfer progress as a possible disconnect and check the session state.
- **1.2.0:** `Camera.photo` now asks for the same Wi-Fi connection as streaming when it starts, so iOS can show the same Local Network and Wi-Fi prompts. Before, photos could stay on Bluetooth LE, where a full-resolution photo took minutes. So under free signing (no Hotspot entitlement) a standalone photo may be slow or fail.
- Sidekick (flag `hqPhoto`, off by default): tries `Camera.photo` at `.large` / `.high` when no stream is open; if it fails or nothing arrives in 10 s it stops Photo and its Camera and takes the stream photo instead (over Bluetooth Classic in the ordinary build). `GlassesCamera.lastPhotoPath` says which path was used ("high-quality" or "stream"), and the log has `dat photo_path`. With the flag on, the push-to-talk warm-up stream is skipped, since Photo and Stream share the camera.

## 6. Microphones and speakers

Doc: [microphones and speakers](https://wearables.developer.meta.com/docs/develop/dat/microphones-and-speakers).

- Audio is plain iOS Bluetooth audio through `AVAudioSession`, not a DAT API.
- **A2DP**: output only, high quality. Category `.playback`. `AVSpeechSynthesizer` works. Check `currentRoute.outputs` for `.bluetoothA2DP` before assuming the glasses are playing it.
- **HFP**: two-way, mono voice at 16 kHz or 8 kHz as negotiated. Category `.playAndRecord` with `.allowBluetoothHFP`, then set the `.bluetoothHFP` port as preferred input. The glasses beamform to the wearer's voice in HFP, so other people and ambient sound are strongly reduced.
- **Ordering rule:** start HFP and let the route settle (Meta's example waits 2 s, then verifies `currentRoute.inputs` has `.bluetoothHFP`) **before** starting a camera stream. Starting the stream first can make the audio route fail silently.
- A route change can change the sample rate and stop the engine: observe `AVAudioEngineConfigurationChange`, reinstall the tap, restart.
- To go back to A2DP, deactivate the session and reconfigure with `.playback`.
- Needs `NSMicrophoneUsageDescription` and the iOS record permission.

### Always-on listening: what the docs do and don't say (checked 2026-12-15)

The listening design in SPEC section 6 keeps the HFP microphone open for a whole session. What was verified:

- HFP is the only microphone path that beamforms to the wearer. In-stream audio is not beamformed, so it stays off.
- While HFP is active the glasses' output is mono voice quality, so music played through the glasses during a session will sound like a phone call. HFP and A2DP are mutually exclusive.
- HFP must still settle before any camera stream starts, so the order is: microphone on at session start, stream only when a photo is needed.
- Meta's docs give **no time limit** for an HFP session and say **nothing about the app being in the background**. Meta's sample ends its DAT session on backgrounding. Whether a DAT session and photo capture survive a locked phone is untested.
- Apple: `SpeechAnalyzer`, `SpeechTranscriber` and `SpeechDetector` need iOS 26.0 and work on live buffers with no stated length limit ([SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer)). The older `SFSpeechRecognizer` stops tasks after about one minute ([doc](https://developer.apple.com/documentation/speech/sfspeechrecognizer)), which is why push-to-talk can keep using it but always-on listening can't. `SpeechDetector` is Apple's own voice-activity module and could stand in for Silero VAD.
- Apple's background-modes page describes the `audio` mode as "plays audible content in the background" ([doc](https://developer.apple.com/documentation/xcode/configuring-background-execution-modes)). Recording that continues in the background with an active `.playAndRecord` session is common practice, but the pages read here do not spell it out, and starting a recording from the background is not covered. iOS shows its orange microphone indicator the whole time. **Test on the phone before relying on it.**
- Interruptions (a phone call, Siri) deactivate the audio session; the app must observe the interruption notifications and restart the engine ([doc](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions)).

Open, hardware only: battery drain of hours of HFP, whether the route survives the glasses being taken off and put back on, and background behaviour.

### How RayBanClaude handles the glasses microphone and a locked phone (read 2026-12-15)

[RayBanClaude](https://github.com/diegohosilver/RayBanClaude) (MIT) is another DAT app for the same glasses. I read its audio code for ideas; none of it is copied. Its own notes say it has not been tested on real hardware, so treat every point as something to try in Phase 3, not as fact.

Worth trying, because it differs from what Sidekick does today:

- **One audio session setup for everything.** It sets `.playAndRecord` with mode `.voiceChat` and the options `.defaultToSpeaker`, `.allowBluetoothHFP` and `.allowBluetoothA2DP` once, and never changes it. Sidekick today sets the category again each time it listens (`.measurement`) and each time it speaks (`.default`). Meta's guidance is not to reconfigure audio while a glasses session is open (the symptom is "Device unavailable"), so Phase 3 should move to one setup made before the session starts. `.voiceChat` also turns on echo cancellation, which matters once the microphone stays open while Sidekick speaks.
- **Pick the glasses by port.** After activating, it looks through `availableInputs` for the Bluetooth HFP port and calls `setPreferredInput`, and does it again on every `routeChangeNotification`. This matches Meta's ordering rule above and covers the glasses being taken off and put back on.
- **Keep the engine running, cycle only the recogniser.** With the phone locked it leaves `AVAudioEngine` running the whole time and restarts only the `SFSpeechRecognitionTask`, on a timer (every 240 s with on-device recognition). Stopping the engine in the background is what gets an app suspended. Sidekick's plan for iOS 26 is `SpeechAnalyzer`, which has no stated length limit, but the same rule applies: never stop the engine between phrases.
- **Wake word by matching the transcript**, with a list of likely mishearings of the name, and `requiresOnDeviceRecognition` set. Sidekick's plan is the same idea; a mishearing list for "Sidekick" ("side kick", "psychic", "sidekicks") is cheap to add.
- **Interrupt**: stop speech, wait 0.3 s for the route to settle, then listen. Sidekick's interrupt switch does this now.
- **Background modes**: it declares `audio`, `bluetooth-central`, `bluetooth-peripheral` and `external-accessory`. Sidekick already declares the first three. Whether `external-accessory` changes anything for a locked phone is a Phase 3 experiment.

Where Sidekick is deliberately different:

- Sidekick never writes audio to disk and never sends audio anywhere; only on-device transcripts leave the microphone code (SPEC section 6). Nothing above needs that to change.
- Sidekick does not use in-stream Audio Streaming (section 7).

Also noted there: a report of the DAT SDK leaking roughly 4 MB a minute during a session on Gen 2 glasses (Meta's issue tracker, number 324). Unverified here; watch memory during the Dec 25 pocket test.

### Phone locked in a pocket: what Meta has said (checked 2026-12-15)

Sources: the DAT 1.1 docs, and three threads in `meta/meta-wearables-dat-ios`. The replies quoted are from accounts that write as Meta staff (`metadavithom`, `alexsinkmeta`); GitHub does not mark them as members of the organisation, so that is taken from the content of their answers.

| Question | Answer | Source |
|---|---|---|
| Does a stream continue with the phone locked? | Yes: "The SDK does support streaming whilst the phone is locked". Frames keep arriving; the app must have "the right background modes" or iOS closes it. | [Discussion 13](https://github.com/meta/meta-wearables-dat-ios/discussions/13) (Dec 2025, SDK 0.2) |
| Which background modes? | The 1.1 guide lists only `bluetooth-central`. The staff answer in issue 276 gives `processing`, `bluetooth-central`, `audio`, `bluetooth-peripheral`, `external-accessory`. | [iOS guide](https://wearables.developer.meta.com/docs/develop/dat/build-integration-ios), [issue 276](https://github.com/meta/meta-wearables-dat-ios/issues/276) |
| Can the camera stream without the Hotspot entitlement? | Yes, over Bluetooth Classic: add `external-accessory` to `UIBackgroundModes` and `com.meta.ar.wearable` to `UISupportedExternalAccessoryProtocols`. "That path doesn't need any paid capabilities." When both links are declared the SDK picks Classic. Lower frame rate and resolution. Development only: the accessory protocol needs MFi for the App Store. | Issue 276 (Oct 2026), [issue 376](https://github.com/meta/meta-wearables-dat-ios/issues/376) (Nov and Dec 2026) |
| Has anyone seen Classic work? | One developer, on SDK 1.0.1 with a paid team: ten minutes of streaming with the phone staying on its own Wi-Fi. Nobody in these threads reports it on 1.1.1 or under free signing. | Issue 376 |
| Is Classic in the 1.1 docs? | No. The guide describes Bluetooth LE plus Wi-Fi only. The search of the docs returns nothing for the accessory protocol. | Doc search |
| Does the SDK restore its Bluetooth session after iOS ends the app? | Nothing in the docs or these threads. On iOS a capability is not restarted for you after a disconnect ("On iOS, reattach once you have a started session"). | [Motion guide](https://wearables.developer.meta.com/docs/develop/dat/motion) |
| "Hey Meta, start Sidekick" | Launches or foregrounds the app, or cold-launches it. Whether iOS lets that happen on a locked phone is not stated. | [Voice invocations](https://wearables.developer.meta.com/docs/develop/dat/voice-invocations) |
| Microphone | HFP, `.playAndRecord` with `.allowBluetoothHFP`; the route must be settled before a camera stream starts. | [Microphones and speakers](https://wearables.developer.meta.com/docs/develop/dat/microphones-and-speakers) |

`processing` is left out of Sidekick's Info.plist: it is for scheduled background tasks, which Sidekick does not use.
## 7. Audio Streaming (in-stream audio)

Same doc, section "Capture audio while streaming from the camera". Experimental.

- Enabled by giving `StreamConfiguration` an `audioCodec`, for example `.pcm(sampleRate: .rate16000, numberOfChannels: 1)`; frames arrive on `stream.audioFramePublisher`. Off by default.
- It is **not** beamformed: ambient sound and other speakers come through at natural level.
- **Sidekick does not use it** (SPEC section 6). The flag stays off and no code path sets an audio codec.

## 8. Speech

Doc: [speech](https://wearables.developer.meta.com/docs/develop/dat/speech). Experimental, module `MWDATSpeech`.

- On-device recognition on the glasses, attached to a session in `started`. Needs `Permission.microphone` granted through the Meta AI flow before `start()`.
- `start()` / `stop()`; `statePublisher` (`starting`, `started`, `stopping`, `stopped`), `transcriptionPublisher` (partial and final results with text, confidence and a final flag), `errorPublisher`, `locale`.
- It can stop by itself after inactivity, a timeout or a performance limit, so watch the state and treat errors separately from normal stops. Run it only while a command window is open, to save battery. That fits the SPEC's listening rule.
- **Open: the exact inactivity timeout and supported languages are not in the search results. Measure in Phase 4.**

## 9. Inputs

Doc: [inputs](https://wearables.developer.meta.com/docs/develop/dat/inputs). Experimental, module `MWDATInputs`.

- Events: `.nav`, `.select`, `.back`, `.button(.action)`, `.capture(pressType)`, `.drag`. Each has a `source` and an on-glasses `timestampMs` (uptime clock; good for ordering, not wall time).
- Capture button: `.capture` with `.shortPress`, `.hold` or `.doublePress`, one event per press, sent on release. The doc lists the glasses' default action for each (photo, start video, stop video). **Open: whether the glasses still take their own photo when Inputs consumes a short press. Test in Phase 4**; section 5 notes that wearer-initiated photos do reach the standalone photo publisher on iOS.
- `InputsConfiguration.sources` narrows which surfaces are captured. Sidekick asks only for the surfaces that have something assigned (capture button, touchpad or both), so nothing else is swallowed.
- Reserved by the glasses and never delivered: one-finger single tap (pause/resume) and tap-and-hold (stop). Sidekick binds nothing to either. A pause made this way is the wearer's: the lifecycle page says a paused session is brought back with `resume()`, and Sidekick calls it only from the Resume button, never by itself ([lifecycle](https://wearables.developer.meta.com/docs/develop/dat/lifecycle-events)).
- Current limits: `Back` isn't delivered by real glasses; volume isn't exposed; the action button isn't validated on all hardware.

### What silent controls can use on Ray-Ban Meta Gen 2 (checked 2026-12-15, DAT 1.1)

| Input | Reaches an app? | How |
|---|---|---|
| Capture button: short press, double press, hold | Yes | Inputs, `.capture(pressType)`. One event per press, sent on release, so a hold is reported when the button is let go. |
| Touchpad double tap | Yes | Inputs, `.select` from `.captouch`. |
| Touchpad single tap | No | Reserved: it pauses the device session, and a second tap resumes it. The app only sees the session go to `paused`, shows that, and leaves it paused. |
| Touchpad tap-and-hold | No | Reserved: it stops the session. |
| Touchpad swipes | Unknown | The docs map swipes to `.nav` (up, down, left, right), but on these glasses swipes change the system volume, and the docs say volume is not exposed. Sidekick offers them as inputs marked "may not reach Sidekick", gives them only minor default actions, and logs every `.nav` it gets (`swipe_seen`). Check on real glasses. |
| Volume | No | "The system owns volume." Sidekick scales its own speech instead. |
| Action button | No | Ray-Ban Meta has none. |
| A hand over the lens | Not used | It would also cover the capture LED. Meta's rules forbid interfering with the LED, so Sidekick has no such gesture (removed 2026-12-15). |
| Nod, head shake | Yes | Motion (section below): gyroscope samples, recognised on the phone. |
| Glasses put on or taken off | Yes | Core, not experimental: `Device.addDeviceStateListener` gives `DeviceState.donState` (`donned`, `doffed`, `unknown`). [device-state](https://wearables.developer.meta.com/docs/develop/dat/device-state) |
| Hand signs | Not a DAT input | Apple Vision hand pose on the phone, from stream frames. Needs the camera stream, so the capture LED is on while signs are read. |

Known issues that shape the code ([knownissues](https://wearables.developer.meta.com/docs/develop/dat/knownissues)):
- A double press arrives as `shortPress` and then `doublePress`. Each short press is held for 450 ms and dropped if a double press follows.
- Experimental capabilities do not come back after a session pause and resume, and Inputs stops after the glasses are taken off and put back on with Wear Detection. Sidekick adds the capabilities again whenever the session starts and checks them every 30 seconds. Since 1.2 the known-issues page says to watch `donState` and re-add Inputs when the glasses are put back on: `GlassesControls.glassesPutBackOn()` removes and adds Inputs alone (Motion untouched) on that change.

### Motion

Doc: [motion](https://wearables.developer.meta.com/docs/develop/dat/motion). Experimental, module `MWDATMotion`, enabled in the Developer Center like Inputs, no runtime permission.

- `session.addMotion(configuration: MotionConfiguration(samplingRate:))` returns a stopped capability; `start()` and `stop()` can be called repeatedly. Rates: 5, 10, 15, 24, 30, 60 Hz. Sidekick uses 30 Hz and only runs it while a nod or shake could mean something.
- `MotionSample`: `timestampNs`, and optional `accelerometer`, `gyroscope` (rad/s), `magnetometer`, `orientation`. No magnetometer on Ray-Ban Meta.
- Known issue: motion data is rotated by 90 degrees on glasses without a display. Sidekick makes the nod and shake axes a setting, with a "learn from my nod" button.
- Open, needs real glasses: which axis is which, good thresholds, and the battery cost of a session that stays open to listen for inputs.

## 10. Voice Invocations

Doc: [voice invocations](https://wearables.developer.meta.com/docs/develop/dat/voice-invocations). Experimental, in `MWDATCore`.

- "Hey Meta, start Sidekick" makes Meta AI launch or foreground the phone app, cold-launching it if needed, then deliver a `LaunchApp` invocation.
- It is a `Wearables`-level stream, not a session capability, and needs no running session and no camera or mic permission.
- iOS: create `VoiceInvocationsStream(wearables:)`, register listeners, then `start(deviceIdentifier:)`. Keep the stream and both tokens as stored properties or invocations stop arriving. Call `start` for each device in `wearables.devices` and on each `devicesStream()` update.
- **Answer every invocation exactly once** with `launchApp.responseHandle.sendSuccess(actionOutput:)`. Not answering leaves Meta AI waiting and may show the wearer a fallback.
- The spoken name is the app name set in the Developer Center project, not anything in `Info.plist`.
- Setup needed in the Developer Center: the iOS bundle ID, the app name, **Voice Invocation** ticked under experimental capabilities, and a **new version assigned to a testing release channel**. See section 12 for what that requires, and section 16 for what a version needs first.
- "If voice invocations still don't work, confirm that your testing release channel uses the version with **Voice Invocation** enabled." `LaunchApp` is "dev and beta only" ([reference](https://wearables.developer.meta.com/docs/reference/ios_swift/dat/1.2/mwdatcore_launchapp)).
- Mock: `glasses.services.voiceInvocation.simulateLaunchAppAction()` sends a `LaunchApp` to the app's stream; check `hasConnectedApps` first. Both are on `MockGlassesServices` in 1.2.0 and on the UI test client.
- **Sidekick (Round A.2):** the glasses check's last step starts the stream (if pocket mode hasn't), asks for "Hey Meta, start Sidekick", and passes when a `LaunchApp` arrives and `sendSuccess` reports it delivered, within 30 seconds. With mock glasses, the step's card has a "Hey Meta" button that calls the mock.

## 11. MockDeviceKit and the MockDevice MCP

Docs: [Mock Device Kit](https://wearables.developer.meta.com/docs/develop/dat/mock-device-kit), [iOS testing](https://wearables.developer.meta.com/docs/develop/dat/testing-mdk-ios), [MockDevice MCP](https://wearables.developer.meta.com/docs/develop/dat/ai-assisted-mockdevice-mcp).

- `MockDeviceKit.shared.enable()` swaps in a simulated SDK stack, including registration and permissions, so app code is unchanged. `pairGlasses(model: .rayBanMeta)`, then `powerOn()`, `don()`, `unfold()`, `fold()`, `doff()`; `setBatteryLevel`, `setThermalLevel`.
- Camera: `setCameraFeed(fileURL:)` (a video), `setCameraFeed(cameraFacing:)` (the phone's own camera as a live feed, which needs `NSCameraUsageDescription`), `setCapturedImage(fileURL:)`.
- Mock kits also exist for standalone capture, inputs, speech and voice invocations.
- **1.2.0:** `MockCameraKit.setFrameDropProbability(_:)` (0...1; both `throws`, and `MockDeviceKitError` gained `invalidArgument` in the same release) and `setFrameJitter(maxDelayMs:)` simulate a lossy link; the first frame of a stream is never dropped and frames keep their order. **They are not in `MWDATMockDeviceTestClient` 1.2.0**, so a UI test can't set them directly: Sidekick's UI tests pass `SIDEKICK_MOCK_LINK=drop=0.3,jitter=200` and the app applies it to the paired mock (`MockGlassesSource`). Also new: with a feed file that has no readable H.265 frames, `Stream.start()` now fails on `errorPublisher` instead of "streaming" with no frames.
- **UI tests in CI:** the app starts `MockDeviceKit.shared.startTestServer()` in debug builds when launched with `--ui-testing`. The XCUITest target links `MWDATMockDeviceTestClient` and drives it over localhost HTTP via `mockClient.kit`. Test resources must be in the app bundle, not the test bundle. Meta's sample tests in `CameraAccessUITests` are the reference.
- **MockDevice MCP:** drives that same test server, which listens on the device's loopback interface only; the docs launch the app for it with `xcrun simctl` on a simulator. So it needs a simulator or emulator on the same machine. It cannot reach an app on a physical iPhone, and this Windows PC has no iOS simulator. (The MCP server also failed to connect in the Phase 0 session; the cause wasn't investigated because it is unusable here either way.) **Decision: not used.** Mock flows run as UI tests in CI (SPEC section 6).

## 12. Developer Mode, verification and experimental features

Docs: [getting started](https://wearables.developer.meta.com/docs/develop/dat/getting-started-toolkit), [manage projects](https://wearables.developer.meta.com/docs/develop/dat/manage-projects), [release channels](https://wearables.developer.meta.com/docs/develop/dat/set-up-release-channels), [verification](https://wearables.developer.meta.com/docs/develop/verification/).

Developer Mode:
- Turned on in the Meta AI app: Settings > App Info > tap the App version number five times > enable the toggle.
- Lets an unpublished app register with no Developer Center credentials and no attestation.
- **Only one third-party app can be registered at a time.** Registering another unregisters the first.
- **Since Dec 9, 2026** it requires a Wearables Developer Center account verified by identity verification (IDV) or business verification (BV), plus a designated test account.

Experimental features (Speech, Inputs, Voice Invocations, standalone Camera Capture, Audio Streaming, Motion):
- Marked "dev and beta only": usable in development and beta release channels, never in production.
- In the Developer Center they are under Configuration > Capabilities > **Show experimental capabilities**. Saving a change does not alter existing versions; a **new version** must be created.
- The Voice Invocations doc explicitly requires that new version to be assigned to a testing release channel. A project gets one private channel, named Beta, with testers invited by Meta account email.
- **Assigning a version to the private channel requires a verified organization** (Team > Verification).
- **Open: whether Speech, Inputs and Camera Capture work in Developer Mode alone or also need the channel version.** The docs only spell this out for Voice Invocations. Test in Phase 3/4, one feature flag at a time.

## 13. Things tied to the signing team

| Item | Needs | Free Apple ID (Sideloadly) |
|---|---|---|
| `MWDAT > TeamID` | Matters only for attestation outside Developer Mode | Empty in the Developer Mode build. A personal team still has a Team ID: Status shows it, read from the app's provisioning profile. Only the release-channel variant carries it (section 16) |
| Callback | Custom URL scheme in Developer Mode | Works; needs no entitlement |
| Universal Link callback | Associated Domains entitlement | **Not available to a personal team.** The release-channel variant uses a GitHub Pages redirect instead (section 16) |
| Wi-Fi streaming | `com.apple.developer.networking.HotspotConfiguration` (in `ios/Sidekick.entitlements`) | **Not available.** Apple's [capability table](https://developer.apple.com/help/account/reference/supported-capabilities-ios/) lists "Hotspot" for the paid programmes only (read 2026-12-15). CI builds `Sidekick-entitled.ipa`, which asks for it, so Sideloadly's log can confirm what free signing does. Whether a photo from real glasses works without it is still unknown |
| `com.apple.developer.networking.wifi-info` | Requested by the sample; Sidekick does not ask for it | Also paid programmes only in Apple's table ("Access WiFi information") |
| Wi-Fi Aware (1.2.0) | `com.apple.developer.wifi-aware` = `[Subscribe]` plus Info.plist `WiFiAwareServices` and `NSAccessorySetupKitSupports` (section 15) | Unknown. Only `Sidekick-entitled.ipa` asks for it (`ios/Sidekick-entitled.entitlements`); Sideloadly's log will say whether it is kept |
| `keychain-access-groups` | Requested by the sample | Re-signed by Sideloadly with the personal team prefix |
| Release-channel attestation | Bundle ID and Team ID must match the Developer Center project | Untested with a personal team. Relevant only if a feature turns out to need a channel build (section 12) |

A build that fails attestation or has wrong identifiers "won't connect" outside Developer Mode. Inside Developer Mode the identifiers are not checked.

## 14. SPEC section 2 claims: verified or corrected

| Claim | Status |
|---|---|
| Glasses reachable only through DAT 1.x | Verified; current is 1.2.0 |
| Streams at 360x640, 504x896, 720x1280 | Verified |
| 2-30 fps | **Corrected:** only 2, 7, 15, 24 or 30 |
| SDK lowers quality when bandwidth drops | Verified; resolution first, then frame rate, floor of 15 fps |
| Standalone Camera Capture is high quality and can't run during a stream | Verified; up to 4032x3024 |
| Mic is HFP, 8 or 16 kHz mono; HFP must settle before a stream | Verified |
| HFP and A2DP are mutually exclusive | Consistent with the docs: one `AVAudioSession` category is active at a time. HFP can also play audio, in mono voice quality |
| Speech, Inputs, Voice Invocations, Camera Capture, Audio Streaming are experimental | Verified |
| "Fine in Developer Mode and testing channels" | **Partly open:** Voice Invocations needs a version on a testing channel, which needs a verified organization. The others are unconfirmed (section 12) |
| Developer Mode: one app; verified account and test account since Dec 9, 2026 | Verified, and already in force |
| Hinges, taking off, tapping can pause or stop a session | Verified, with exact gestures in section 3 |
| DAT iOS SDK needs Xcode 26.4+ | Verified. The `macos-26` GitHub runner ships Xcode 26.4.1, 26.5 and 26.6; `macos-15` stops at 26.3 |
| Camera stream works with free signing | **Not assumed anywhere in the SPEC, but at risk:** see section 13 |

## 15. What 1.2.0 changed (2026-12-17) and what Sidekick does about it

Sources: the [changelog](https://github.com/meta/meta-wearables-dat-ios/blob/main/CHANGELOG.md), a diff of the 1.1.1 and 1.2.0 `.swiftinterface` files, docs v1.2 via `search_dat_docs`, and Meta's CameraAccess sample at main's "Release 1.2.0" commit.

**API diff, 1.1.1 to 1.2.0.** Only additions: `DeviceSessionError.deviceNotWorn`; `StreamError.localNetworkPermissionDenied`; `WiFiAwarePairingHandle` / `WiFiAwarePairingResult` / `WiFiAwarePairingState` and `WearablesInterface.wiFiAwarePairingUpdates`; `MockCameraKit.setFrameDropProbability` / `setFrameJitter`; `MockDeviceKitError.invalidArgument`. Nothing Sidekick used was renamed or removed. `MWDATInputs`, `MWDATMotion` and `MWDATMockDeviceTestClient` are unchanged.

**Behaviour changes** (sections 3 to 5): streams stop instead of pausing, `Camera.photo` asks for Wi-Fi, `AutoDeviceSelector` follows glasses that are removed and added back, and `continueRegistration()` completes when the app is still registered.

**Wi-Fi Aware** (experimental, dev and beta only, iOS 26.5+). If the app declares it, camera streams use Wi-Fi Aware, so the phone stays on its own Wi-Fi instead of joining the glasses' hotspot each time. The first stream with a pair of glasses publishes `.awaitingConfirmation(handle:)` on `Wearables.shared.wiFiAwarePairingUpdates`: show `handle.pairingCode`, then `confirm()` (launches the system pairing flow) or `cancel()` (falls back to SoftAP, also what happens after 60 s with no answer). `.finished(result:)` gives `succeeded`, `failed` or `cancelled`. Declaration, as in Meta's sample:
- Info.plist: `WiFiAwareServices` > `_meta-datax._tcp` > `Subscribable` (empty dict), and `NSAccessorySetupKitSupports` = `[WiFi]`. Apple: an invalid service name in `WiFiAwareServices` crashes the app ([Adopting Wi-Fi Aware](https://developer.apple.com/documentation/wifiaware/adopting-wi-fi-aware)).
- Entitlement: `com.apple.developer.wifi-aware` = `["Subscribe"]`.

Sidekick: only `Sidekick-entitled.ipa` (the Wi-Fi build, without the Bluetooth Classic keys) gets these, added in CI. The ordinary .ipa keeps the Classic keys and declares no Wi-Fi Aware. In the app, `WiFiAwarePairing` follows the `wifiAware` flag: on, it shows `WiFiAwareSheet` with the code and Confirm / Cancel; off in the entitled build, it cancels each request at once so a stream does not wait 60 s.

**Known issues relevant to Ray-Ban Meta on Dec 25** ([knownissues](https://wearables.developer.meta.com/docs/develop/dat/knownissues), read 2026-12-17):
- iPhone 17 on iOS 26: calls routed to the glasses over HFP may connect with no audio either way. Workaround: iOS 27 or later. **This affects the HFP microphone and speaker steps of the glasses check.**
- Installing the DAT Wearables App on the glasses fails below 10% battery.
- Dev and beta: after the v128 firmware update, camera capture fails until the glasses are rebooted.
- Dev and beta: a double press of the capture button arrives as a short press then a double press (handled, section 9).
- Dev and beta: after a session resume, experimental capabilities need restarting (handled, section 9).
- Dev and beta: Speech stops reporting text after about one minute with no error.
- Dev and beta: motion data is rotated 90 degrees on glasses without a display (handled by the axis setting).
- Dev and beta: taking the glasses off and on with Wear Detection on stops Inputs; re-add it (handled, section 9).
- The page mentions neither Wi-Fi Aware, `Camera.photo` nor streaming.

## 16. Creating a version, and the release-channel variant (checked 2026-12-17, DAT 1.2)

Docs: [manage projects](https://wearables.developer.meta.com/docs/develop/dat/manage-projects) (Configuration, iOS Universal Link), [release channels](https://wearables.developer.meta.com/docs/develop/dat/set-up-release-channels) (Create versions), [iOS integration](https://wearables.developer.meta.com/docs/develop/dat/build-integration-ios) (Step 1: Add info properties), [submit and publish](https://wearables.developer.meta.com/docs/develop/dat/submit-and-publish) (Verify your app's ownership), [voice invocations](https://wearables.developer.meta.com/docs/develop/dat/voice-invocations) (Prerequisites).

**What the Developer Center needs before it will create a version.** A version is what a release channel serves, and Voice Invocation only reaches the glasses through a version on a testing channel (section 10).

1. **The iOS app details with the bundle ID.** It must be the bundle ID the phone really runs. Sideloadly can change it when it signs, so read it from the signature card on Status ("Bundle ID"), which shows `Bundle.main.bundleIdentifier`. The app also logs it at launch (`app identity`).
2. **An Apple Team ID in each iOS configuration.** "If your project has iOS app details, each iOS configuration must include an Apple Team ID before you can create a version. Until you add one, Wearables Developer Center blocks version creation and shows **Add a Team ID before creating a new version.**" A free Apple ID's personal team has one: the signature card on Status ("Team ID") reads it from the `embedded.mobileprovision` Sideloadly puts in the app (`TeamIdentifier`, or the prefix of `application-identifier`).
3. **An HTTPS universal link.** "Meta Wearables Developer Center doesn't accept a custom URL scheme in this field; use custom schemes only in Developer Mode, which doesn't use these details. If your project still has a custom URL scheme saved, change it to an HTTPS Universal Link the next time you edit your iOS details, and before you create a new version." Sidekick's: `https://monsterj2015.github.io/glasses-sidekick/meta/` (GitHub Pages from `docs/`, once Pages is on).
4. **Then wait for the build.** "Builds usually complete within 10 minutes, but may take up to 30 minutes." A version can be assigned to a channel only when its Build column says **Ready**. Failed or Stale: create a new version. "Saving a capability change does not update an existing version."

Already done in Sidekick's project (Collan, 2026-12-17): Voice Invocation, Inputs and Motion are ticked, and the app name is "Sidekick".

**Ownership.** "the attested app must match the version's bundle ID and **Team ID**." Attestation needs a build with the project's Application ID and client token; "Developer Mode doesn't use attestation, so a build running in Developer Mode doesn't verify ownership." This matters for submitting for review, which Sidekick doesn't do; a testing channel is enough for voice invocations.

**Universal links and free signing.** A real universal link needs three things: `AppLinkURLScheme` set to the HTTPS URL, the **Associated Domains** capability with `applinks:<domain>`, and an `apple-app-site-association` file at `https://<domain>/.well-known/apple-app-site-association`, "over HTTPS with a valid certificate and no redirects".

- **Free signing can't carry Associated Domains.** A personal team can't sign that capability (Xcode refuses it for "Personal development teams"), so iOS never hands the HTTPS link to a sideloaded Sidekick.
- A GitHub Pages *project* site also can't serve the AASA file: it lives under `/glasses-sidekick/`, and the file must be at the domain root.
- **What Sidekick does instead (the release-channel variant):** the link is a plain web page, `docs/meta/index.html`. With no app claiming the link, it opens in Safari, and the page forwards to `sidekick://meta/<same path>?<same query>`. It also shows an "Open Sidekick" button in case Safari asks first. `docs/404.html` does the same for longer paths under `/meta/`. The app rebuilds the HTTPS address from what arrives and gives that to `Wearables.shared.handleUrl`, then the `sidekick://` form if DAT refuses it (answers false or throws). The page has no scripts from elsewhere, no cookies and no tracking.
- The callback's path and query pass through GitHub's servers on the way, so they can appear in GitHub's Pages access logs. A real universal link would keep them on the phone. The `#` part never leaves the phone either way.
- **Untested until the glasses:** whether the Meta AI app opens the link in Safari at all when no app claims it (if it asks iOS for universal links only, nothing opens), and whether DAT accepts the rebuilt URL.

**The client token is meant to ship inside apps.** Evidence from the docs:

- "`ClientToken` and `MetaAppID` are autogenerated in the Wearables Developer Center."
- The integration guide's `Info.plist` sample puts it in the app: `<key>ClientToken</key><string>$(CLIENT_TOKEN)</string>`, "set this key using the ClientToken in Wearables Developer Center". Its instructions say: "Copy and paste the integration details into your iOS or Android application build."

Anything in `Info.plist` can be read by anyone who has the `.ipa`. Authenticity comes from attestation ("These same identifiers are needed for **attestation** of your app, which ensures its authenticity"), which checks the bundle ID and Team ID, not from keeping the token hidden. It is an app identifier like a Facebook client token, not a server secret. The docs don't say "public" in so many words.

Sidekick still keeps it out of the repo: it lives in GitHub Actions secrets. The release `.ipa` that contains it is kept for one day, because any signed-in GitHub user can download a public repo's artifacts.

**The variant, in short.** `gh workflow run ios.yml -f release_channel=true` builds `Sidekick-release.ipa` (artifact `Sidekick-release-ipa`, one day). It differs from the Developer Mode build in four `MWDAT` values:

- `MetaAppID` from the `META_APP_ID` secret
- `ClientToken` from `CLIENT_TOKEN`
- `TeamID` from `APPLE_TEAM_ID`
- `AppLinkURLScheme`, the Pages address

The ordinary build keeps all four Developer Mode values: empty, empty, empty and `sidekick://`. CI checks the built `Info.plist`: the link in both builds, and in the release build also that the App ID, client token and Team ID are filled in (without printing them). The signature card on Status shows which variant is installed. How to switch, and back: `docs/SIDELOAD.md`.
