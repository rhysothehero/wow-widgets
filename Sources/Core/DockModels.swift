import Foundation

/// Widget ids, in default display order.
enum DockWidgetID {
  static let known: [String] = ["pomodoro", "water", "todos", "clocks", "notes", "sysstats", "toggles", "audio", "screenshots", "colorpicker", "converter", "apps", "bookmarks", "downloads", "emoji", "internet", "bambu", "disk"]
  /// Enabled the first time the app runs; the rest are off until switched on from the menu-bar item.
  static let defaultOn: Set<String> = ["pomodoro", "todos", "clocks", "sysstats", "toggles", "audio"]
}

enum DockPosition {
  static let known: [String] = ["bottom_center", "top_right", "top_left"]
  static let fallback = "bottom_center"
}

struct DockWidgetEntry: Codable, Equatable {
  var id: String
  var enabled: Bool
}

struct DockConfig: Codable, Equatable {
  var visible: Bool
  var position: String
  var widgets: [DockWidgetEntry]

  static var `default`: DockConfig {
    DockConfig(visible: true, position: DockPosition.fallback,
               widgets: DockWidgetID.known.map { DockWidgetEntry(id: $0, enabled: DockWidgetID.defaultOn.contains($0)) })
  }
}

/// Unknown position -> default; ids added in a later version are appended disabled; ids no longer known are dropped.
func normalizeDock(_ d: inout DockConfig) {
  if !DockPosition.known.contains(d.position) { d.position = DockPosition.fallback }
  var present = Set(d.widgets.map(\.id))
  for id in DockWidgetID.known where !present.contains(id) {
    d.widgets.append(DockWidgetEntry(id: id, enabled: false))
    present.insert(id)
  }
  d.widgets.removeAll { !DockWidgetID.known.contains($0.id) }
}

/// Settings live in ~/Library/Application Support/wow-widgets/config.json (user-only permissions), never in the repo or the bundle.
enum ConfigStore {
  static var directory: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("wow-widgets", isDirectory: true)
  }
  static var fileURL: URL { directory.appendingPathComponent("config.json") }

  static func loadDock() -> DockConfig {
    var cfg = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(DockConfig.self, from: $0) } ?? .default
    normalizeDock(&cfg)
    return cfg
  }

  static func saveDock(_ cfg: DockConfig) throws {
    var c = cfg
    normalizeDock(&c)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try enc.encode(c).write(to: fileURL, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
  }
}

enum AppLog {
  static var url: URL {
    FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/com.rablabs.wow-widgets/wow-widgets.log")
  }
  static func log(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let h = try? FileHandle(forWritingTo: url) {
      h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
    } else {
      try? Data(line.utf8).write(to: url)
    }
  }
}
