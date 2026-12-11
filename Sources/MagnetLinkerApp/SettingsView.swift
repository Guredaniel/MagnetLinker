import MagnetLinkerAppModel
import MagnetLinkerCore
import SwiftUI

private enum PreferencesSection: String, CaseIterable, Identifiable {
  case general
  case directories
  case qbittorrent
  case sites
  case servers

  static let primarySections: [PreferencesSection] = [.general, .directories, .qbittorrent]
  static let shortcutSections: [PreferencesSection] = [.sites, .servers]

  var id: String { rawValue }

  var title: String {
    switch self {
    case .general: "General"
    case .directories: "Directories"
    case .qbittorrent: "qBittorrent"
    case .sites: "Sites"
    case .servers: "Servers"
    }
  }

  var symbol: String {
    switch self {
    case .general: "gearshape"
    case .directories: "folder"
    case .qbittorrent: "server.rack"
    case .sites: "globe"
    case .servers: "network"
    }
  }
}

struct SettingsView: View {
  @EnvironmentObject private var model: AppModel
  @SceneStorage("MagnetLinker.selectedSettingsSection")
  private var selectedSection = PreferencesSection.general.rawValue
  @State private var username = ""
  @State private var password = ""
  @State private var didLoadSavedUsername = false

  var body: some View {
    NavigationSplitView {
      settingsSidebar
    } detail: {
      selectedSettingsContent
    }
    .toolbar(.hidden)
    .frame(minWidth: 720, minHeight: 570)
    .preferredColorScheme(appearanceColorScheme)
  }

  private var settingsSidebar: some View {
    List(selection: selectedSectionBinding) {
      Section {
        ForEach(PreferencesSection.primarySections) { section in
          Label(section.title, systemImage: section.symbol)
            .tag(section)
        }
      }

      Section("Shortcuts") {
        ForEach(PreferencesSection.shortcutSections) { section in
          Label(section.title, systemImage: section.symbol)
            .tag(section)
        }
      }
    }
    .listStyle(.sidebar)
    .navigationSplitViewColumnWidth(min: 170, ideal: 190)
  }

  @ViewBuilder
  private var selectedSettingsContent: some View {
    switch PreferencesSection(rawValue: selectedSection) ?? .general {
    case .general:
      generalSettings
    case .directories:
      directoriesSettings
    case .qbittorrent:
      qbittorrentSettings
    case .sites:
      shortcutsSettings(inServers: false)
    case .servers:
      shortcutsSettings(inServers: true)
    }
  }

  private var selectedSectionBinding: Binding<PreferencesSection?> {
    Binding(
      get: { PreferencesSection(rawValue: selectedSection) ?? .general },
      set: { selectedSection = ($0 ?? .general).rawValue }
    )
  }

  private var generalSettings: some View {
    Form {
      Section("Appearance") {
        Picker("Color scheme", selection: binding(\.appearance)) {
          ForEach(AppAppearance.allCases) { appearance in
            Text(appearance.title).tag(appearance)
          }
        }
      }

      Section("Startup and Clipboard") {
        Toggle("Launch at login", isOn: binding(\.autoLaunchEnabled))
        Toggle("Monitor clipboard for magnet links", isOn: binding(\.monitorClipboardEnabled))
        Text(
          "Clipboard access is managed by macOS. If blocked, set MagnetLinker to Allow in System Settings > Privacy & Security > Pasteboard."
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        LabeledContent("Clipboard check interval") {
          HStack(spacing: 12) {
            Slider(value: binding(\.clipboardCheckInterval), in: 0.1...10, step: 0.1)
            Text(
              "\(model.settings.clipboardCheckInterval.formatted(.number.precision(.fractionLength(1)))) sec"
            )
            .monospacedDigit()
            .frame(width: 56, alignment: .trailing)
          }
        }
      }

      Section("Remembering") {
        LabeledContent("Remember selection for") {
          HStack(spacing: 12) {
            Slider(value: binding(\.cacheDurationMinutes), in: 0...180, step: 5)
              .disabled(model.settings.indefiniteSelection)
            Text("\(Int(model.settings.cacheDurationMinutes)) min")
              .monospacedDigit()
              .frame(width: 56, alignment: .trailing)
          }
        }
        Toggle("Remember selection indefinitely", isOn: binding(\.indefiniteSelection))
      }

    }
    .formStyle(.grouped)
    .navigationTitle("General")
  }

  private var directoriesSettings: some View {
    Form {
      Section("qBittorrent Save Paths") {
        TextField("Series directory", text: binding(\.seriesDirectory))
        TextField("Movies directory", text: binding(\.moviesDirectory))
        Text(
          "Paths are on the qBittorrent machine, which may be remote. MagnetLinker cannot inspect them in advance; if qBittorrent rejects an add, it will ask you to verify the path exists and is writable there."
        )
        .font(.callout)
        .foregroundStyle(.secondary)
      }
      Section("qBittorrent Categories") {
        TextField("Movie category", text: binding(\.moviesCategory))
        TextField("Series category", text: binding(\.seriesCategory))
        Text(
          "Categories are sent to qBittorrent and should match the categories configured in Radarr and Sonarr. Leave a field empty to disable its category."
        )
        .font(.callout)
        .foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Directories")
  }

  private var qbittorrentSettings: some View {
    Form {
      Section("Connection") {
        TextField("Web UI URL", text: binding(\.qbittorrentURL))
        HStack {
          Button(model.isTestingConnection ? "Testing…" : "Test Connection") {
            model.testConnection()
          }
          .disabled(model.isTestingConnection)
          Button("Open Web UI") { model.openQBittorrent() }
        }
        if !model.connectionTestMessage.isEmpty {
          HStack(spacing: 6) {
            if model.isTestingConnection {
              ProgressView()
                .controlSize(.small)
            } else {
              Image(
                systemName: model.connectionTestSucceeded == true
                  ? "checkmark.circle.fill" : "xmark.circle.fill"
              )
              .foregroundStyle(
                model.connectionTestSucceeded == true ? Color.green : Color.red
              )
            }
            Text(model.connectionTestMessage)
              .font(.callout)
          }
        }
      }

      Section("Credentials") {
        TextField("Username", text: $username)
          .textContentType(.username)
        SecureField("Password", text: $password)
          .textContentType(.password)
        HStack {
          Button("Save to Keychain") {
            model.saveCredentials(username: username, password: password)
            password = ""
          }
          .disabled(username.isEmpty || password.isEmpty)
          Button("Clear Credentials", role: .destructive) {
            model.clearCredentials()
            username = ""
            password = ""
          }
        }
      }

    }
    .formStyle(.grouped)
    .navigationTitle("qBittorrent")
    .onAppear {
      if !didLoadSavedUsername {
        username = model.savedUsername ?? ""
        didLoadSavedUsername = true
      }
    }
  }

  private func shortcutsSettings(inServers: Bool) -> some View {
    let shortcuts = inServers ? model.settings.savedServers : model.settings.savedSites
    let title = inServers ? "Servers" : "Sites"
    let sectionTitle = inServers ? "Saved Servers" : "Saved Sites"
    let rowSymbol = inServers ? "server.rack" : "globe"

    return Form {
      Section {
        if shortcuts.isEmpty {
          Text("No \(inServers ? "servers" : "sites") added yet.")
            .foregroundStyle(.secondary)
        } else {
          ForEach(Array(shortcuts.enumerated()), id: \.offset) { index, shortcut in
            HStack(spacing: 12) {
              Image(systemName: rowSymbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
              VStack(alignment: .leading, spacing: 3) {
                TextField(
                  "",
                  text: Binding(
                    get: { shortcut.name },
                    set: { model.updateShortcut(at: index, inServers: inServers, name: $0) }
                  ),
                  prompt: Text("Name")
                )
                .textFieldStyle(.plain)
                .labelsHidden()
                .lineLimit(1)
                .multilineTextAlignment(.leading)
                .accessibilityLabel("Name")
                TextField(
                  "",
                  text: Binding(
                    get: { shortcut.url },
                    set: { model.updateShortcut(at: index, inServers: inServers, url: $0) }
                  ),
                  prompt: Text("URL")
                )
                .textFieldStyle(.plain)
                .labelsHidden()
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .multilineTextAlignment(.leading)
                .accessibilityLabel("URL")
              }
              Spacer(minLength: 8)
              Button(role: .destructive) {
                model.removeShortcut(at: index, inServers: inServers)
              } label: {
                Image(systemName: "minus.circle")
              }
              .buttonStyle(.borderless)
              .help("Remove \(inServers ? "server" : "site")")
              .accessibilityLabel("Remove \(inServers ? "server" : "site")")
            }
            .padding(.vertical, 3)
          }
        }
      } header: {
        HStack {
          Text(sectionTitle)
          Spacer()
          Button {
            model.addShortcut(inServers: inServers)
          } label: {
            Label("Add \(inServers ? "Server" : "Site")", systemImage: "plus")
          }
          .labelStyle(.iconOnly)
          .help("Add a \(inServers ? "server" : "site") shortcut")
          .accessibilityLabel("Add \(inServers ? "server" : "site")")
        }
      }

    }
    .formStyle(.grouped)
    .navigationTitle(title)
  }

  private var appearanceColorScheme: ColorScheme? {
    switch model.settings.appearance {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }

  private func binding<Value>(
    _ keyPath: WritableKeyPath<AppSettings, Value>
  ) -> Binding<Value> {
    Binding(
      get: { model.settings[keyPath: keyPath] },
      set: { model.update(keyPath, to: $0) }
    )
  }
}
