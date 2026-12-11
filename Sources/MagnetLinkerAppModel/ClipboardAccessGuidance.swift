import AppKit

enum ClipboardAccessGuidance {
  static let blockedMessage =
    "Clipboard access is blocked. Set MagnetLinker to Allow in System Settings > Privacy & Security > Pasteboard."

  static func message(for behavior: NSPasteboard.AccessBehavior) -> String? {
    behavior == .alwaysDeny ? blockedMessage : nil
  }
}
