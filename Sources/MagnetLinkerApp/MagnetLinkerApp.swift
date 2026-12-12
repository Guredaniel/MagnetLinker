import AppKit
import MagnetLinkerAppModel
import SwiftUI

@main
struct MagnetLinkerApp: App {
  @NSApplicationDelegateAdaptor(MagnetLinkerAppDelegate.self) private var appDelegate
  @StateObject private var model = AppModel.shared
  @State private var isMenuBarExtraInserted = true

  var body: some Scene {
    MenuBarExtra(isInserted: $isMenuBarExtraInserted) {
      MenuBarContentView()
        .environmentObject(model)
    } label: {
      menuBarLabel
    }
    .menuBarExtraStyle(.menu)

    Settings {
      SettingsView()
        .environmentObject(model)
    }
  }

  @ViewBuilder
  private var menuBarLabel: some View {
    if let icon = menuBarIcon {
      Image(nsImage: icon)
        .renderingMode(.original)
        .resizable()
        .aspectRatio(contentMode: .fit)
        .frame(width: 18, height: 18)
        .accessibilityLabel("MagnetLinker")
    } else {
      Image(systemName: "link")
        .accessibilityLabel("MagnetLinker")
    }
  }

  private var menuBarIcon: NSImage? {
    guard let iconURL = Bundle.main.url(forResource: "icon", withExtension: "png"),
      let icon = NSImage(contentsOf: iconURL)
    else { return nil }
    icon.size = NSSize(width: 20, height: 20)
    return icon
  }
}

@MainActor
final class MagnetLinkerAppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    AppModel.shared.start()
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    AppModel.shared.start()
    AppModel.shared.handleIncomingURLs(urls)
  }
}
