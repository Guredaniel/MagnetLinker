import Foundation
import MagnetLinkerCore
import XCTest

final class SettingsStoreTests: XCTestCase {
  func testLoadsExistingPythonSettingsAndShortcutRows() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("settings.json")
    let legacy: [String: Any] = [
      "appearance": "dark",
      "monitor_clipboard_enabled": false,
      "cache_duration_minutes": 45,
      "indefinite_selection": true,
      "qbittorrent_url": "https://torrent.example/",
      "series_directory": "/media/tv",
      "alt_movies_directory": "/media/alternate-movies",
      "alternative_directories_enabled": true,
      "saved_sites": [["name": "Example", "url": "https://example.test"]],
      "saved_server_sites": [["name": "NAS", "url": "http://nas.local"]],
    ]
    try JSONSerialization.data(withJSONObject: legacy).write(to: file)

    let settings = try SettingsStore(fileURL: file).load()

    XCTAssertFalse(settings.monitorClipboardEnabled)
    XCTAssertEqual(settings.appearance, .dark)
    XCTAssertEqual(settings.cacheDurationMinutes, 45)
    XCTAssertTrue(settings.indefiniteSelection)
    XCTAssertEqual(settings.qbittorrentURL, "https://torrent.example/")
    XCTAssertEqual(settings.seriesDirectory, "/media/tv")
    XCTAssertEqual(settings.moviesCategory, "radarr")
    XCTAssertEqual(settings.seriesCategory, "tv-sonarr")
    XCTAssertFalse(settings.useMoviesCategorySavePath)
    XCTAssertFalse(settings.useSeriesCategorySavePath)
    XCTAssertEqual(settings.savedSites.map(\.name), ["Example"])
    XCTAssertEqual(settings.savedSites.map(\.url), ["https://example.test"])
    XCTAssertEqual(settings.savedServers.map(\.name), ["NAS"])
    XCTAssertEqual(settings.savedServers.map(\.url), ["http://nas.local"])
  }

  func testSaveUpdatesLegacySettingsWithoutDroppingUnknownKeys() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("settings.json")
    try JSONSerialization.data(
      withJSONObject: [
        "older_setting": "preserve",
        "alt_movies_directory": "/old-alternate",
        "alternative_directories_enabled": true,
        "show_alternative_directories": true,
        "use_alternative_default": true,
      ]
    )
    .write(to: file)

    var settings = try SettingsStore(fileURL: file).load()
    settings.appearance = .dark
    settings.monitorClipboardEnabled = false
    settings.moviesDirectory = "/downloads/films"
    settings.moviesCategory = "feature-films"
    settings.seriesCategory = "television"
    settings.useMoviesCategorySavePath = true
    settings.useSeriesCategorySavePath = true
    try SettingsStore(fileURL: file).save(settings)

    let saved = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    )
    XCTAssertEqual(saved["older_setting"] as? String, "preserve")
    XCTAssertEqual(saved["appearance"] as? String, "dark")
    XCTAssertEqual(saved["monitor_clipboard_enabled"] as? Bool, false)
    XCTAssertEqual(saved["movies_directory"] as? String, "/downloads/films")
    XCTAssertEqual(saved["movies_category"] as? String, "feature-films")
    XCTAssertEqual(saved["series_category"] as? String, "television")
    XCTAssertEqual(saved["use_movies_category_save_path"] as? Bool, true)
    XCTAssertEqual(saved["use_series_category_save_path"] as? Bool, true)
    XCTAssertNil(saved["alt_movies_directory"])
    XCTAssertNil(saved["alt_series_directory"])
    XCTAssertNil(saved["alternative_directories_enabled"])
    XCTAssertNil(saved["show_alternative_directories"])
    XCTAssertNil(saved["use_alternative_default"])
  }

  func testCorruptSettingsAreNotSilentlyReplaced() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("settings.json")
    let original = Data("invalid json".utf8)
    try original.write(to: file)
    let store = SettingsStore(fileURL: file)

    XCTAssertThrowsError(try store.load())
    XCTAssertThrowsError(try store.save(AppSettings()))
    XCTAssertEqual(try Data(contentsOf: file), original)
  }
}
