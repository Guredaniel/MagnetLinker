import Darwin
import Foundation
import ServiceManagement

@MainActor
protocol LoginLaunchManaging {
  func removeLegacyLaunchAgent() throws
  func register() throws
  func unregister() throws
}

@MainActor
struct SystemLoginLaunchManager: LoginLaunchManaging {
  func register() throws {
    try SMAppService.mainApp.register()
  }

  func unregister() throws {
    try SMAppService.mainApp.unregister()
  }

  func removeLegacyLaunchAgent() throws {
    let launchAgent = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/LaunchAgents/com.magnetlinker.app.plist")
    guard FileManager.default.fileExists(atPath: launchAgent.path) else { return }

    let domain = "gui/\(getuid())"
    let unload = Process()
    unload.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    unload.arguments = ["bootout", domain, launchAgent.path]
    unload.standardOutput = FileHandle.nullDevice
    unload.standardError = FileHandle.nullDevice
    try unload.run()
    unload.waitUntilExit()

    if unload.terminationStatus != 0 {
      let check = Process()
      check.executableURL = URL(fileURLWithPath: "/bin/launchctl")
      check.arguments = ["print", "\(domain)/com.magnetlinker.app"]
      check.standardOutput = FileHandle.nullDevice
      check.standardError = FileHandle.nullDevice
      try check.run()
      check.waitUntilExit()
      if check.terminationStatus == 0 {
        throw NSError(
          domain: "MagnetLinker.LoginItem",
          code: Int(unload.terminationStatus),
          userInfo: [NSLocalizedDescriptionKey: "The previous login item is still loaded."]
        )
      }
    }
    try FileManager.default.removeItem(at: launchAgent)
  }
}
