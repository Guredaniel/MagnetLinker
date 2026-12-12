import Foundation

public enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
  case system
  case light
  case dark

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .system: "System"
    case .light: "Light"
    case .dark: "Dark"
    }
  }
}

private let removedLegacyAlternativeDirectoryKeys = [
  "alt_series_directory",
  "alt_movies_directory",
  "alternative_directories_enabled",
  "show_alternative_directories",
  "use_alternative_default",
]

public struct SavedShortcut: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public var name: String
  public var url: String

  public init(id: UUID = UUID(), name: String, url: String) {
    self.id = id
    self.name = name
    self.url = url
  }
}

public struct AppSettings: Equatable, Sendable {
  public var appearance = AppAppearance.system
  public var monitorClipboardEnabled = true
  public var cacheDurationMinutes = 30.0
  public var indefiniteSelection = false
  public var autoGuessContentType = true
  public var autoLaunchEnabled = false
  public var clipboardCheckInterval = 0.5
  public var qbittorrentURL = "http://localhost:8080/"
  public var seriesDirectory = "/tv"
  public var moviesDirectory = "/movies"
  public var moviesCategory = "radarr"
  public var seriesCategory = "tv-sonarr"
  public var useMoviesCategorySavePath = false
  public var useSeriesCategorySavePath = false
  public var savedSites = [
    SavedShortcut(name: "nyaa.si", url: "https://nyaa.si"),
    SavedShortcut(name: "ext.to", url: "https://ext.to"),
    SavedShortcut(name: "rutor.info", url: "https://rutor.info"),
    SavedShortcut(name: "ktuvit.me", url: "https://www.ktuvit.me"),
  ]
  public var savedServers = [
    SavedShortcut(name: "OpenMediaVault", url: "http://localhost"),
    SavedShortcut(name: "Prowlarr", url: "http://localhost:9696"),
    SavedShortcut(name: "Sonarr", url: "http://localhost:8989"),
    SavedShortcut(name: "Radarr", url: "http://localhost:7878"),
    SavedShortcut(name: "Bazarr", url: "http://localhost:6767"),
  ]

  public init() {}

  public init(legacySettings values: [String: Any]) {
    self.init()
    if let rawAppearance = values["appearance"] as? String,
      let savedAppearance = AppAppearance(rawValue: rawAppearance)
    {
      appearance = savedAppearance
    }
    monitorClipboardEnabled =
      values["monitor_clipboard_enabled"] as? Bool ?? monitorClipboardEnabled
    cacheDurationMinutes = Self.double(values["cache_duration_minutes"]) ?? cacheDurationMinutes
    indefiniteSelection = values["indefinite_selection"] as? Bool ?? indefiniteSelection
    autoGuessContentType = values["auto_guess_content_type"] as? Bool ?? autoGuessContentType
    autoLaunchEnabled = values["auto_launch_enabled"] as? Bool ?? autoLaunchEnabled
    clipboardCheckInterval =
      Self.double(values["clipboard_check_interval"]) ?? clipboardCheckInterval
    qbittorrentURL = values["qbittorrent_url"] as? String ?? qbittorrentURL
    seriesDirectory = values["series_directory"] as? String ?? seriesDirectory
    moviesDirectory = values["movies_directory"] as? String ?? moviesDirectory
    moviesCategory = values["movies_category"] as? String ?? moviesCategory
    seriesCategory = values["series_category"] as? String ?? seriesCategory
    useMoviesCategorySavePath =
      values["use_movies_category_save_path"] as? Bool ?? useMoviesCategorySavePath
    useSeriesCategorySavePath =
      values["use_series_category_save_path"] as? Bool ?? useSeriesCategorySavePath
    savedSites = Self.shortcuts(values["saved_sites"]) ?? savedSites
    savedServers = Self.shortcuts(values["saved_server_sites"]) ?? savedServers
  }

  public var legacyDictionary: [String: Any] {
    [
      "appearance": appearance.rawValue,
      "monitor_clipboard_enabled": monitorClipboardEnabled,
      "cache_duration_minutes": cacheDurationMinutes,
      "indefinite_selection": indefiniteSelection,
      "auto_guess_content_type": autoGuessContentType,
      "auto_launch_enabled": autoLaunchEnabled,
      "clipboard_check_interval": clipboardCheckInterval,
      "qbittorrent_url": qbittorrentURL,
      "series_directory": seriesDirectory,
      "movies_directory": moviesDirectory,
      "movies_category": moviesCategory,
      "series_category": seriesCategory,
      "use_movies_category_save_path": useMoviesCategorySavePath,
      "use_series_category_save_path": useSeriesCategorySavePath,
      "saved_sites": savedSites.map { ["name": $0.name, "url": $0.url] },
      "saved_server_sites": savedServers.map { ["name": $0.name, "url": $0.url] },
    ]
  }

  private static func double(_ value: Any?) -> Double? {
    if let number = value as? NSNumber {
      return number.doubleValue
    }
    if let string = value as? String {
      return Double(string)
    }
    return nil
  }

  private static func shortcuts(_ value: Any?) -> [SavedShortcut]? {
    guard let rows = value as? [[String: Any]] else { return nil }
    return rows.compactMap { row in
      guard let name = row["name"] as? String,
        let url = row["url"] as? String
      else { return nil }
      return SavedShortcut(name: name, url: url)
    }
  }
}

public final class SettingsStore {
  private let fileURL: URL
  private let lock = NSLock()

  public init(fileURL: URL? = nil) {
    self.fileURL = fileURL ?? Self.defaultFileURL()
  }

  public func load() throws -> AppSettings {
    lock.lock()
    defer { lock.unlock() }
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return AppSettings()
    }
    let data = try Data(contentsOf: fileURL)
    guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return AppSettings(legacySettings: values)
  }

  public func save(_ settings: AppSettings) throws {
    lock.lock()
    defer { lock.unlock() }
    let directory = fileURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true
    )

    var values: [String: Any] = [:]
    if FileManager.default.fileExists(atPath: fileURL.path) {
      let data = try Data(contentsOf: fileURL)
      guard let existing = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw CocoaError(.fileReadCorruptFile)
      }
      values = existing
    }
    for (key, value) in settings.legacyDictionary {
      values[key] = value
    }
    for key in removedLegacyAlternativeDirectoryKeys {
      values.removeValue(forKey: key)
    }
    let data = try JSONSerialization.data(
      withJSONObject: values,
      options: [.prettyPrinted, .sortedKeys]
    )
    try data.write(to: fileURL, options: .atomic)
  }

  private static func defaultFileURL() -> URL {
    let directory = FileManager.default.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask
    )[0].appendingPathComponent("MagnetLinker", isDirectory: true)
    return directory.appendingPathComponent("settings.json")
  }
}
