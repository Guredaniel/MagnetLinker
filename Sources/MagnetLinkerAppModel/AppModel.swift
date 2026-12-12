import AppKit
import Combine
import MagnetLinkerCore
import UserNotifications

public struct LastAddedTorrent: Equatable, Sendable {
  public let hash: String
  public let name: String?
  public var kind: ContentKind

  public init(hash: String, name: String?, kind: ContentKind) {
    self.hash = hash
    self.name = name
    self.kind = kind
  }
}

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
  @Published public private(set) var canRetryLastSubmission = false
  @Published public private(set) var isSubmitting = false
  @Published public private(set) var lastAddedTorrent: LastAddedTorrent?
  @Published public private(set) var isSwitchingKind = false
  @Published public private(set) var qbittorrentCategories: [QBittorrentCategory] = []
  @Published public private(set) var isLoadingCategories = false
  @Published public private(set) var categoryLoadMessage = ""
  private let settingsStore: SettingsStore
  private let credentialStore: any CredentialStore
  private let client: QBittorrentClient
  private let loginLaunchManager: any LoginLaunchManaging
  private let errorPresenter: (String) -> Void
  private let informationPresenter: (String) -> Void
  private let notificationSender: (String, @escaping @Sendable (Error?) -> Void) -> Void
  private var clipboardTimer: Timer?
  private var clipboardMagnetDetector = ClipboardMagnetDetector()
  private var rememberedKind: ContentKind?
  private var rememberedUntil: Date?
  private var hasStarted = false
  private var pendingSubmission: PendingSubmission?
  private var activeSubmissionID: UUID?

  private convenience init() {
    self.init(
      settingsStore: SettingsStore(),
      credentialStore: KeychainCredentialStore(),
      client: QBittorrentClient(),
      loginLaunchManager: SystemLoginLaunchManager(),
      errorPresenter: Self.presentError,
      notificationSender: Self.sendSystemNotification
    )
  }

  init(
    settingsStore: SettingsStore,
    credentialStore: any CredentialStore,
    client: QBittorrentClient,
    loginLaunchManager: any LoginLaunchManaging,
    errorPresenter: ((String) -> Void)? = nil,
    informationPresenter: ((String) -> Void)? = nil,
    notificationSender: ((String, @escaping @Sendable (Error?) -> Void) -> Void)? = nil
  ) {
    self.settingsStore = settingsStore
    self.credentialStore = credentialStore
    self.client = client
    self.loginLaunchManager = loginLaunchManager
    self.errorPresenter = errorPresenter ?? Self.presentError
    self.informationPresenter = informationPresenter ?? Self.presentInformation
    self.notificationSender = notificationSender ?? Self.sendSystemNotification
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

  public func loadQBittorrentCategories() {
    guard !isLoadingCategories else { return }
    isLoadingCategories = true
    categoryLoadMessage = "Loading qBittorrent categories…"
    Task {
      defer { isLoadingCategories = false }
      do {
        let credentials = try credentialStore.load()
        qbittorrentCategories = try await client.listCategories(
          url: settings.qbittorrentURL,
          credentials: credentials
        )
        categoryLoadMessage = "Loaded \(qbittorrentCategories.count) categories"
      } catch {
        categoryLoadMessage = error.localizedDescription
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
    let guessedKind =
      settings.autoGuessContentType
      ? ContentKindClassifier.classify(torrentFileName: url.lastPathComponent)
      : nil
    guard
      let selection = chooseContentKind(
        description: url.lastPathComponent,
        guessedKind: guessedKind
      )
    else {
      return
    }
    startSubmission(
      .torrentFile(
        url, selection.kind, displayName: url.lastPathComponent, autoGuessed: selection.autoGuessed),
      isRetry: false
    )
  }

  public func handleIncomingURLs(_ urls: [URL]) {
    for url in urls {
      if url.scheme?.lowercased() == "magnet" {
        processMagnet(url.absoluteString)
      } else if url.isFileURL {
        processTorrentFile(url)
      }
    }
  }

  public func retryLastSubmission() {
    guard !isSubmitting, let pendingSubmission else { return }
    startSubmission(pendingSubmission, isRetry: true)
  }

  public func switchLastAddedTorrentKind() {
    guard !isSubmitting, !isSwitchingKind, let current = lastAddedTorrent else { return }
    let targetKind: ContentKind = current.kind == .movie ? .series : .movie
    let targetLabel = targetKind == .movie ? "Movies" : "Series"
    isSwitchingKind = true

    Task {
      defer { isSwitchingKind = false }
      do {
        let credentials = try credentialStore.load()
        try await client.updateTorrentKind(
          hash: current.hash,
          url: settings.qbittorrentURL,
          credentials: credentials,
          settings: settings,
          kind: targetKind
        )
        if lastAddedTorrent?.hash == current.hash {
          lastAddedTorrent?.kind = targetKind
        }
        if let name = current.name, !name.isEmpty {
          status = "Switched to \(targetLabel): \(name)"
        } else {
          status = "Switched to \(targetLabel)"
        }
        sendNotification(status, failurePrefix: "Torrent was switched, but")
      } catch {
        status = error.localizedDescription
        showError(status)
      }
    }
  }

  func processMagnet(_ magnet: String) {
    guard magnet.lowercased().hasPrefix("magnet:") else {
      status = "Enter a valid magnet link"
      showError(status)
      return
    }
    let displayName = ContentKindClassifier.magnetDisplayName(from: magnet)
    let guessedKind =
      settings.autoGuessContentType
      ? displayName.flatMap { ContentKindClassifier.classify(name: $0) }
      : nil
    guard
      let selection = chooseContentKind(
        description: displayName ?? "Magnet link",
        guessedKind: guessedKind
      )
    else { return }
    submitMagnet(
      magnet,
      kind: selection.kind,
      displayName: displayName,
      autoGuessed: selection.autoGuessed
    )
  }

  func submitMagnet(
    _ magnet: String,
    kind: ContentKind,
    displayName: String? = nil,
    autoGuessed: Bool = false
  ) {
    startSubmission(
      .magnet(magnet, kind, displayName: displayName, autoGuessed: autoGuessed),
      isRetry: false
    )
  }

  private func startSubmission(_ submission: PendingSubmission, isRetry: Bool) {
    let submissionID = UUID()
    activeSubmissionID = submissionID
    isSubmitting = true
    if !isRetry {
      pendingSubmission = nil
      canRetryLastSubmission = false
    }

    Task {
      defer {
        if activeSubmissionID == submissionID {
          isSubmitting = false
        }
      }
      do {
        let credentials = try credentialStore.load()
        let result: TorrentSubmissionResult
        let submittedHash: String?
        switch submission {
        case .magnet(let magnet, let kind, _, _):
          submittedHash = QBittorrentClient.infoHash(forMagnet: magnet)
          result = try await client.addMagnet(
            magnet,
            url: settings.qbittorrentURL,
            credentials: credentials,
            settings: settings,
            kind: kind
          )
        case .torrentFile(let url, let kind, _, _):
          let accessed = url.startAccessingSecurityScopedResource()
          defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
          }
          submittedHash = (try? Data(contentsOf: url)).flatMap {
            QBittorrentClient.infoHash(forTorrentFile: $0)
          }
          result = try await client.addTorrentFile(
            at: url,
            url: settings.qbittorrentURL,
            credentials: credentials,
            settings: settings,
            kind: kind
          )
        }
        guard activeSubmissionID == submissionID else { return }
        pendingSubmission = nil
        canRetryLastSubmission = false
        switch result {
        case .added:
          if let submittedHash {
            lastAddedTorrent = LastAddedTorrent(
              hash: submittedHash,
              name: submission.displayName,
              kind: submission.kind
            )
          }
          completeSubmission(
            autoGuessedKind: submission.autoGuessed ? submission.kind : nil,
            displayName: submission.displayName
          )
        case .alreadyExists(let name):
          let message =
            name.map { "Already in qBittorrent: \($0)" }
            ?? "This torrent is already in qBittorrent"
          status = message
          sendNotification(message, failurePrefix: "\(message), but")
        }
      } catch {
        guard activeSubmissionID == submissionID else { return }
        if isNetworkFailure(error) {
          pendingSubmission = submission
          canRetryLastSubmission = true
          status =
            "\(error.localizedDescription) Reconnect to qBittorrent, then choose Retry Last Submission."
        } else {
          pendingSubmission = nil
          canRetryLastSubmission = false
          status = error.localizedDescription
        }
        showError(status)
      }
    }
  }

  private func isNetworkFailure(_ error: Error) -> Bool {
    guard let qbittorrentError = error as? QBittorrentError,
      case .networkFailure = qbittorrentError
    else { return false }
    return true
  }

  private func chooseContentKind(
    description: String,
    guessedKind: ContentKind? = nil
  ) -> (kind: ContentKind, autoGuessed: Bool)? {
    if let rememberedKind {
      if settings.indefiniteSelection || (rememberedUntil.map { $0 > Date() } ?? false) {
        return (rememberedKind, false)
      }
      self.rememberedKind = nil
      rememberedUntil = nil
    }

    if let guessedKind {
      return (guessedKind, true)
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
    return (kind, false)
  }

  private func completeSubmission(autoGuessedKind: ContentKind?, displayName: String?) {
    if let autoGuessedKind {
      let target = autoGuessedKind == .movie ? "Movies" : "Series"
      if let displayName, !displayName.isEmpty {
        status = "Added to \(target): \(displayName)"
      } else {
        status = "Added to \(target)"
      }
    } else {
      status = "Torrent sent to qBittorrent"
    }
    sendNotification(status, failurePrefix: "Torrent was added, but")
  }

  private func sendNotification(_ message: String, failurePrefix: String) {
    notificationSender(message) { [weak self] error in
      guard let error else { return }
      Task { @MainActor in
        self?.status =
          "\(failurePrefix) \(self?.notificationErrorMessage(error) ?? error.localizedDescription)"
      }
    }
  }

  private static func sendSystemNotification(
    _ message: String,
    completion: @escaping @Sendable (Error?) -> Void
  ) {
    let content = UNMutableNotificationContent()
    content.title = "MagnetLinker"
    content.body = message
    let request = UNNotificationRequest(
      identifier: UUID().uuidString,
      content: content,
      trigger: nil
    )
    UNUserNotificationCenter.current().add(request, withCompletionHandler: completion)
  }

  private enum PendingSubmission {
    case magnet(String, ContentKind, displayName: String?, autoGuessed: Bool)
    case torrentFile(URL, ContentKind, displayName: String?, autoGuessed: Bool)

    var kind: ContentKind {
      switch self {
      case .magnet(_, let kind, _, _), .torrentFile(_, let kind, _, _):
        return kind
      }
    }

    var displayName: String? {
      switch self {
      case .magnet(_, _, let displayName, _), .torrentFile(_, _, let displayName, _):
        return displayName
      }
    }

    var autoGuessed: Bool {
      switch self {
      case .magnet(_, _, _, let autoGuessed), .torrentFile(_, _, _, let autoGuessed):
        return autoGuessed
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
    errorPresenter(message)
  }

  private func showInformation(_ message: String) {
    informationPresenter(message)
  }

  private static func presentError(_ message: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "MagnetLinker"
    alert.informativeText = message
    alert.alertStyle = .warning
    alert.addButton(withTitle: "OK")
    alert.runModal()
  }

  private static func presentInformation(_ message: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Torrent Already in qBittorrent"
    alert.informativeText = message
    alert.alertStyle = .informational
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
    let changeCount = pasteboard.changeCount
    guard
      let magnet = clipboardMagnetDetector.detect(
        changeCount: changeCount,
        contents: { pasteboard.string(forType: .string) }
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
