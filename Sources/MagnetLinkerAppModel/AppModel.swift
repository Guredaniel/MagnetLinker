import AppKit
import Combine
import MagnetLinkerCore
import UserNotifications

@MainActor
public final class AppModel: ObservableObject {
  public static let shared = AppModel()

  @Published public private(set) var settings: AppSettings
  @Published public private(set) var status = ""
  @Published public private(set) var clipboardEnabled: Bool
  @Published public private(set) var savedUsername: String?
  @Published public private(set) var connectionTestMessage = ""
  @Published public private(set) var isTestingConnection = false
  @Published public private(set) var connectionTestSucceeded: Bool?
  private let settingsStore: SettingsStore
  private let credentialStore: any CredentialStore
  private let client: QBittorrentClient
  private let loginLaunchManager: any LoginLaunchManaging
  private var clipboardTimer: Timer?
  private var clipboardMagnetDetector = ClipboardMagnetDetector()
  private var rememberedKind: ContentKind?
  private var rememberedUntil: Date?
  private var hasStarted = false

  private convenience init() {
    self.init(
      settingsStore: SettingsStore(),
      credentialStore: KeychainCredentialStore(),
      client: QBittorrentClient(),
      loginLaunchManager: SystemLoginLaunchManager()
    )
  }

  init(
    settingsStore: SettingsStore,
    credentialStore: any CredentialStore,
    client: QBittorrentClient,
    loginLaunchManager: any LoginLaunchManaging
  ) {
    self.settingsStore = settingsStore
    self.credentialStore = credentialStore
    self.client = client
    self.loginLaunchManager = loginLaunchManager
    let loaded: AppSettings
    do {
      loaded = try settingsStore.load()
    } catch {
      loaded = AppSettings()
      status = "Could not load settings: \(error.localizedDescription)"
    }
    settings = loaded
    clipboardEnabled = loaded.monitorClipboardEnabled
    do {
      savedUsername = try credentialStore.load()?.username
    } catch {
      status = "Could not load qBittorrent credentials: \(error.localizedDescription)"
    }
  }

  public func start() {
    guard !hasStarted else { return }
    hasStarted = true
    do {
      try loginLaunchManager.removeLegacyLaunchAgent()
      if settings.autoLaunchEnabled {
        try loginLaunchManager.register()
      }
    } catch {
      status = "Could not configure login launch: \(error.localizedDescription)"
    }
    updateClipboardTimer()
    requestNotificationAuthorization()
  }

  public func update<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>, to value: Value) {
    let previous = settings
    var changed = settings
    changed[keyPath: keyPath] = value
    settings = changed
    do {
      try settingsStore.save(changed)
      status = "Settings saved"
    } catch {
      status = "Could not save settings: \(error.localizedDescription)"
    }
    if changed.monitorClipboardEnabled != previous.monitorClipboardEnabled
      || changed.clipboardCheckInterval != previous.clipboardCheckInterval
    {
      clipboardEnabled = changed.monitorClipboardEnabled
      updateClipboardTimer()
      if !changed.monitorClipboardEnabled && status == ClipboardAccessGuidance.blockedMessage {
        status = ""
      }
    }
    if changed.autoLaunchEnabled != previous.autoLaunchEnabled {
      setLoginLaunch(changed.autoLaunchEnabled)
    }
  }

  public func report(_ message: String) {
    status = message
  }

  public func resetRememberedSelection() {
    rememberedKind = nil
    rememberedUntil = nil
    status = "Remembered content type cleared"
  }

  public func updateShortcut(
    at index: Int,
    inServers: Bool,
    name: String? = nil,
    url: String? = nil
  ) {
    var changed = settings
    var shortcuts = inServers ? changed.savedServers : changed.savedSites
    guard shortcuts.indices.contains(index) else { return }
    if let name { shortcuts[index].name = name }
    if let url { shortcuts[index].url = url }
    if inServers {
      changed.savedServers = shortcuts
    } else {
      changed.savedSites = shortcuts
    }
    settings = changed
    persist(changed)
  }

  public func addShortcut(inServers: Bool) {
    var changed = settings
    if inServers {
      changed.savedServers.append(SavedShortcut(name: "", url: ""))
    } else {
      changed.savedSites.append(SavedShortcut(name: "", url: ""))
    }
    settings = changed
    persist(changed)
  }

  public func removeShortcut(at index: Int, inServers: Bool) {
    var changed = settings
    if inServers {
      guard changed.savedServers.indices.contains(index) else { return }
      changed.savedServers.remove(at: index)
    } else {
      guard changed.savedSites.indices.contains(index) else { return }
      changed.savedSites.remove(at: index)
    }
    settings = changed
    persist(changed)
  }

  public func saveCredentials(username: String, password: String) {
    do {
      try credentialStore.save(Credentials(username: username, password: password))
      savedUsername = username
      status = "qBittorrent credentials saved to Keychain"
    } catch {
      status = "Could not save credentials: \(error.localizedDescription)"
    }
  }

  public func clearCredentials() {
    do {
      try credentialStore.delete()
      savedUsername = nil
      status = "qBittorrent credentials removed"
    } catch {
      status = "Could not remove credentials: \(error.localizedDescription)"
    }
  }

  public func testConnection() {
    guard !isTestingConnection else { return }
    isTestingConnection = true
    connectionTestMessage = "Testing connection…"
    connectionTestSucceeded = nil
    Task {
      defer { isTestingConnection = false }
      do {
        let credentials = try credentialStore.load()
        _ = try await client.checkConnection(
          url: settings.qbittorrentURL,
          credentials: credentials
        )
        connectionTestMessage = "Connected to qBittorrent"
        connectionTestSucceeded = true
        status = "Connected to qBittorrent"
      } catch {
        connectionTestMessage = error.localizedDescription
        connectionTestSucceeded = false
        status = error.localizedDescription
      }
    }
  }

  public func openQBittorrent() {
    guard let url = URL(string: settings.qbittorrentURL),
      ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
      url.host != nil
    else {
      status = "Enter a valid qBittorrent URL in Settings"
      return
    }
    if !NSWorkspace.shared.open(url) {
      status = "Could not open the qBittorrent Web UI"
    }
  }

  public func openShortcut(_ shortcut: SavedShortcut) {
    guard let url = URL(string: shortcut.url),
      ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
      url.host != nil
    else {
      status = "Invalid shortcut URL: \(shortcut.url)"
      return
    }
    if !NSWorkspace.shared.open(url) {
      status = "Could not open shortcut: \(shortcut.name)"
    }
  }

  public func enterMagnetManually() {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Enter Magnet Link"
    alert.informativeText = "Paste a magnet link to send to qBittorrent."
    alert.addButton(withTitle: "Continue")
    alert.addButton(withTitle: "Cancel")
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
    field.placeholderString = "magnet:?xt=..."
    alert.accessoryView = field
    if alert.runModal() == .alertFirstButtonReturn {
      processMagnet(field.stringValue)
    }
  }

  public func processClipboardMagnet() {
    guard let magnet = NSPasteboard.general.string(forType: .string),
      magnet.lowercased().hasPrefix("magnet:")
    else {
      status = "No magnet link found in the clipboard"
      return
    }
    processMagnet(magnet)
  }

  public func processTorrentFile(_ url: URL) {
    guard url.pathExtension.lowercased() == "torrent" else {
      status = "Choose a .torrent file."
      return
    }
    let accessed = url.startAccessingSecurityScopedResource()
    guard
      let selection = chooseContentKind(
        description: url.lastPathComponent
      )
    else {
      if accessed { url.stopAccessingSecurityScopedResource() }
      return
    }
    Task {
      defer {
        if accessed { url.stopAccessingSecurityScopedResource() }
      }
      do {
        let credentials = try credentialStore.load()
        try await client.addTorrentFile(
          at: url,
          url: settings.qbittorrentURL,
          credentials: credentials,
          settings: settings,
          kind: selection
        )
        completeSubmission()
      } catch {
        status = error.localizedDescription
        showError(error.localizedDescription)
      }
    }
  }

  private func processMagnet(_ magnet: String) {
    guard magnet.lowercased().hasPrefix("magnet:") else {
      status = "Enter a valid magnet link"
      showError(status)
      return
    }
    guard let selection = chooseContentKind(description: "Magnet link") else { return }
    Task {
      do {
        let credentials = try credentialStore.load()
        try await client.addMagnet(
          magnet,
          url: settings.qbittorrentURL,
          credentials: credentials,
          settings: settings,
          kind: selection
        )
        completeSubmission()
      } catch {
        status = error.localizedDescription
        showError(error.localizedDescription)
      }
    }
  }

  private func chooseContentKind(
    description: String
  ) -> ContentKind? {
    if let rememberedKind {
      if settings.indefiniteSelection || (rememberedUntil.map { $0 > Date() } ?? false) {
        return rememberedKind
      }
      self.rememberedKind = nil
      rememberedUntil = nil
    }

    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Choose Download Type"
    let downloadContext =
      description == "Magnet link" ? "" : "\(description)\n\n"
    alert.informativeText =
      "\(downloadContext)Choose a category to use its configured qBittorrent save path."
    alert.addButton(withTitle: "Movie")
    alert.addButton(withTitle: "Series")
    alert.addButton(withTitle: "Cancel")

    let remember = NSButton(checkboxWithTitle: "Remember this selection", target: nil, action: nil)
    alert.accessoryView = remember

    let response = alert.runModal()
    let kind: ContentKind
    switch response {
    case .alertFirstButtonReturn:
      kind = .movie
    case .alertSecondButtonReturn:
      kind = .series
    default:
      return nil
    }
    if remember.state == .on {
      rememberedKind = kind
      if settings.indefiniteSelection {
        rememberedUntil = nil
      } else if settings.cacheDurationMinutes > 0 {
        rememberedUntil = Date().addingTimeInterval(settings.cacheDurationMinutes * 60)
      } else {
        rememberedKind = nil
      }
    } else {
      rememberedKind = nil
    }
    return kind
  }

  private func completeSubmission() {
    status = "Torrent sent to qBittorrent"
    let content = UNMutableNotificationContent()
    content.title = "MagnetLinker"
    content.body = status
    let request = UNNotificationRequest(
      identifier: UUID().uuidString,
      content: content,
      trigger: nil
    )
    UNUserNotificationCenter.current().add(request) { [weak self] error in
      guard let error else { return }
      Task { @MainActor in
        self?.status =
          "Torrent was added, but \(self?.notificationErrorMessage(error) ?? error.localizedDescription)"
      }
    }
  }

  private func requestNotificationAuthorization() {
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      if settings.authorizationStatus == .denied {
        Task { @MainActor in
          if let self {
            self.status = self.notificationPermissionInstructions
          }
        }
        return
      }
      guard settings.authorizationStatus == .notDetermined else { return }
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
        [weak self] granted, error in
        Task { @MainActor in
          guard let self else { return }
          if let error {
            self.status = self.notificationErrorMessage(error)
          } else if !granted {
            self.status = self.notificationPermissionInstructions
          }
        }
      }
    }
  }

  private var notificationPermissionInstructions: String {
    "Notifications are off. Enable them in System Settings > Notifications > MagnetLinker."
  }

  private func notificationErrorMessage(_ error: Error) -> String {
    let notificationError = error as NSError
    if notificationError.domain == UNErrorDomain,
      notificationError.code == UNError.Code.notificationsNotAllowed.rawValue
    {
      return notificationPermissionInstructions
    }
    return "Could not use notifications: \(error.localizedDescription)"
  }

  private func showError(_ message: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "MagnetLinker"
    alert.informativeText = message
    alert.alertStyle = .warning
    alert.addButton(withTitle: "OK")
    alert.runModal()
  }

  private func persist(_ changed: AppSettings) {
    do {
      try settingsStore.save(changed)
      status = "Settings saved"
    } catch {
      status = "Could not save settings: \(error.localizedDescription)"
    }
  }

  private func updateClipboardTimer() {
    clipboardTimer?.invalidate()
    clipboardTimer = nil
    guard settings.monitorClipboardEnabled else { return }
    clipboardTimer = Timer.scheduledTimer(
      withTimeInterval: min(max(settings.clipboardCheckInterval, 0.1), 10),
      repeats: true
    ) { [weak self] _ in
      Task { @MainActor in
        self?.checkClipboard()
      }
    }
  }

  private func checkClipboard() {
    let pasteboard = NSPasteboard.general
    if let message = ClipboardAccessGuidance.message(for: pasteboard.accessBehavior) {
      status = message
      return
    }
    if status == ClipboardAccessGuidance.blockedMessage {
      status = ""
    }
    guard
      let magnet = clipboardMagnetDetector.detect(
        contents: pasteboard.string(forType: .string),
        changeCount: pasteboard.changeCount
      )
    else { return }
    processMagnet(magnet)
  }

  private func setLoginLaunch(_ enabled: Bool) {
    do {
      try loginLaunchManager.removeLegacyLaunchAgent()
      if enabled {
        try loginLaunchManager.register()
      } else {
        try loginLaunchManager.unregister()
      }
    } catch {
      status = "Could not update login launch: \(error.localizedDescription)"
    }
  }

}
