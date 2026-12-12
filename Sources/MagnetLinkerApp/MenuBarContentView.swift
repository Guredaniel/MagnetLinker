import AppKit
import MagnetLinkerAppModel
import SwiftUI
import UniformTypeIdentifiers

struct MenuBarContentView: View {
  @EnvironmentObject private var model: AppModel
  @Environment(\.openSettings) private var openSettings
  @State private var showTorrentPicker = false

  var body: some View {
    if model.canRetryLastSubmission {
      Button(model.isSubmitting ? "Retrying…" : "Retry Last Submission") {
        model.retryLastSubmission()
      }
      .disabled(model.isSubmitting)
    }
    if let last = model.lastAddedTorrent {
      let targetLabel = last.kind == .movie ? "Series" : "Movies"
      Button(
        model.isSwitchingKind ? "Switching to \(targetLabel)…" : "Switch Last to \(targetLabel)"
      ) {
        model.switchLastAddedTorrentKind()
      }
      .disabled(model.isSwitchingKind || model.isSubmitting)
    }
    Button("Open qBittorrent") {
      model.openQBittorrent()
    }
    Button("Send Torrent File…") {
      showTorrentPicker = true
    }
    .fileImporter(
      isPresented: $showTorrentPicker,
      allowedContentTypes: [UTType(filenameExtension: "torrent") ?? .data],
      allowsMultipleSelection: false
    ) { result in
      switch result {
      case .success(let urls):
        guard let url = urls.first else { return }
        model.processTorrentFile(url)
      case .failure(let error):
        model.report(error.localizedDescription)
      }
    }
    Divider()

    if !model.settings.savedSites.isEmpty {
      Menu("Sites") {
        ForEach(model.settings.savedSites) { site in
          if !site.name.isEmpty, !site.url.isEmpty {
            Button(site.name) { model.openShortcut(site) }
          }
        }
      }
    }
    if !model.settings.savedServers.isEmpty {
      Menu("Servers") {
        ForEach(model.settings.savedServers) { server in
          if !server.name.isEmpty, !server.url.isEmpty {
            Button(server.name) { model.openShortcut(server) }
          }
        }
      }
    }
    Divider()
    Toggle(
      "Monitor Clipboard",
      isOn: Binding(
        get: { model.clipboardEnabled },
        set: { model.update(\.monitorClipboardEnabled, to: $0) }
      ))
    Button("Reset Remembered Selection") {
      model.resetRememberedSelection()
    }
    settingsButton
    Divider()
    Button("Quit MagnetLinker") {
      NSApplication.shared.terminate(nil)
    }
    .keyboardShortcut("q", modifiers: .command)
  }

  private var settingsButton: some View {
    Button("Settings…") {
      NSApp.activate(ignoringOtherApps: true)
      openSettings()
      DispatchQueue.main.async {
        NSApp.activate(ignoringOtherApps: true)
      }
    }
    .keyboardShortcut(",", modifiers: .command)
  }
}
