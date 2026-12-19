import MWDATCore
import SwiftUI

/// Two things only an app delegate is told: that iOS launched the app (possibly in the
/// background, with no screen), and that a background upload has finished.
final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    // Before the model, so that errors from its start are counted, and a crash report from
    // the last run is in the log before the first upload.
    AppHealth.shared.start()
    // Creating the model starts pocket mode again if its switch is on.
    _ = AppModel.shared
    return true
  }

  func application(
    _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
    completionHandler: @escaping () -> Void
  ) {
    guard identifier == PocketUploader.identifier else { return completionHandler() }
    PocketUploader.shared.adopt(completionHandler)
  }
}

@main
struct SidekickApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @StateObject private var model = AppModel.shared
  @StateObject private var effects = EffectsMonitor()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView()
        .environmentObject(model)
        .environmentObject(effects)
        // The design is dark only, with one accent.
        .preferredColorScheme(.dark)
        .tint(Theme.Palette.accent)
        // The Meta AI app hands control back through a sidekick:// URL after registration
        // or a permission prompt. DAT must be given that URL unchanged.
        // https://wearables.developer.meta.com/docs/develop/dat/permissions-requests
        .onOpenURL { url in
          guard
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true
          else { return }
          Task {
            // The release variant: the HTTPS address DAT was built with first, then the URL
            // as it came. DAT answers false for a URL it doesn't recognise, and may throw.
            // See docs/meta/index.html.
            var tries = [url]
            if let https = SigningInfo.httpsCallback(for: url, appLink: SigningInfo.appLink) { tries.insert(https, at: 0) }
            for (index, candidate) in tries.enumerated() {
              let form = index == 0 && tries.count > 1 ? "https" : "sidekick"
              do {
                if try await Wearables.shared.handleUrl(candidate) {
                  if tries.count > 1 { Log.info("dat", "handle_url", "as \(form)") }
                  return
                }
                Log.error("dat", "handle_url_refused", "as \(form)")
              } catch {
                Log.error("dat", "handle_url_failed", error.localizedDescription, ["form": form])
              }
            }
          }
        }
        .onChange(of: scenePhase) { _, phase in
          switch phase {
          case .active: model.cameToFront()
          case .background: model.wentToBackground()
          default: break
          }
        }
    }
  }
}

struct RootView: View {
  @EnvironmentObject private var model: AppModel
  /// The launch moment plays once per cold start, never when the app only comes back.
  @State private var launching = true

  var body: some View {
    ZStack {
      screens
      if launching, model.showsLaunch {
        LaunchView { launching = false }.zIndex(1)
      }
    }
    .modifier(WiFiAwareHost(pairing: model.wifiAware))
    .modifier(UITestAppearance())
  }

  @ViewBuilder private var screens: some View {
    if model.config == nil {
      SetupView()
    } else {
      // Five tabs is the most iOS shows before it adds a "More" tab.
      TabView(selection: $model.tab) {
        HomeView(phone: model.phoneSource, talk: model.talk)
          .tabItem { Label("Sidekick", systemImage: "eyeglasses").environment(\.symbolVariants, .none) }
          .tag(AppModel.Tab.home)
        BrainView()
          .tabItem { Label("Brain", systemImage: "brain").environment(\.symbolVariants, .none) }
          .tag(AppModel.Tab.brain)
        GlanceView()
          .tabItem { Label("Glance", systemImage: "square.on.square").environment(\.symbolVariants, .none) }
          .tag(AppModel.Tab.glance)
        StatusView(glasses: model.glasses)
          .tabItem { Label("Status", systemImage: "waveform.path.ecg").environment(\.symbolVariants, .none) }
          .tag(AppModel.Tab.status)
        SettingsView(mock: model.mockSource)
          .tabItem { Label("Settings", systemImage: "gearshape").environment(\.symbolVariants, .none) }
          .tag(AppModel.Tab.settings)
      }
      // The chosen tab is aqua. Outline symbols for all five, chosen or not, so the two new
      // icons are drawn in the same line weight as the others.
      .tint(Theme.Palette.accent)
    }
  }
}

/// Bold Text when the screenshot tour asks for it; otherwise the phone's own setting is left alone.
/// Here, not in UITestMode.swift, which imports the mock glasses SDK beside UIKit only.
struct UITestAppearance: ViewModifier {
  @ViewBuilder func body(content: Content) -> some View {
    if UITestMode.boldText {
      content.environment(\.legibilityWeight, .bold)
    } else {
      content
    }
  }
}
