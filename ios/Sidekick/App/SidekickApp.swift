import MWDATCore
import SwiftUI

@main
struct SidekickApp: App {
  @StateObject private var model = AppModel()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView()
        .environmentObject(model)
        // The Meta AI app hands control back through a sidekick:// URL after registration
        // or a permission prompt. DAT must be given that URL unchanged.
        // https://wearables.developer.meta.com/docs/develop/dat/permissions-requests
        .onOpenURL { url in
          guard
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true
          else { return }
          Task {
            do {
              _ = try await Wearables.shared.handleUrl(url)
            } catch {
              Log.error("dat", "handle_url_failed", error.localizedDescription)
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

  var body: some View {
    if model.config == nil {
      SetupView()
    } else {
      TabView {
        HomeView(phone: model.phoneSource)
          .tabItem { Label("Sidekick", systemImage: "eyeglasses") }
        StatusView(glasses: model.glasses)
          .tabItem { Label("Status", systemImage: "waveform.path.ecg") }
        SettingsView(mock: model.mockSource)
          .tabItem { Label("Settings", systemImage: "gearshape") }
      }
    }
  }
}
