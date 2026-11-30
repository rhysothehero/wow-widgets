import AppKit
import SwiftUI

// MARK: - Pure logic

struct DriveReading: Equatable, Identifiable {
  var name: String
  var isInternal: Bool
  /// nil when a watched drive isn't connected.
  var url: URL?
  var free: Int64 = 0
  var total: Int64 = 0
  var id: String { (isInternal ? "internal:" : "external:") + name }
}

enum DriveLevel: Equatable { case fine, low, critical }

enum DrivesLogic {
  static let watchedKey = "wowwidgets.drives.watched"
  /// The card has room for the internal disk and two others.
  static let maxExternal = 2

  /// Which external drives get a row. Until the user chooses (`saved` is nil) it is whatever is connected.
  static func watched(saved: [String]?, connected: [String]) -> [String] {
    Array((saved ?? connected).prefix(maxExternal))
  }

  /// The internal disk first, then each watched drive, connected or not.
  static func rows(internalDrive: DriveReading, externals: [DriveReading], saved: [String]?) -> [DriveReading] {
    [internalDrive] + watched(saved: saved, connected: externals.map(\.name)).map { name in
      externals.first { $0.name == name } ?? DriveReading(name: name, isInternal: false, url: nil)
    }
  }

  static func level(_ d: DriveReading) -> DriveLevel {
    guard d.url != nil else { return .critical }
    let gb = Double(d.free) / 1e9
    if gb < (d.isInternal ? 12 : 10) { return .critical }
    return gb < (d.isInternal ? 30 : 25) ? .low : .fine
  }

  static func usedFraction(_ d: DriveReading) -> Double {
    d.total > 0 ? min(1, max(0, Double(d.total - d.free) / Double(d.total))) : 0
  }

  /// Decimal units, as Finder shows them.
  static func size(_ bytes: Int64) -> String {
    let gb = Double(max(0, bytes)) / 1e9
    return gb >= 1000 ? String(format: "%.1f TB", gb / 1000) : String(format: "%.0f GB", gb)
  }
}

// MARK: - Reading volumes

enum DrivesReader {
  private static let keys: Set<URLResourceKey> = [
    .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
    .volumeIsInternalKey, .volumeIsReadOnlyKey, .volumeIsLocalKey,
  ]

  private static func reading(_ url: URL, _ v: URLResourceValues, isInternal: Bool) -> DriveReading {
    // "Important usage" counts purgeable space, but reads 0 on a freshly remounted drive.
    let important = v.volumeAvailableCapacityForImportantUsage ?? 0
    return DriveReading(name: v.volumeName ?? url.lastPathComponent, isInternal: isInternal, url: url,
                        free: important > 0 ? important : Int64(v.volumeAvailableCapacity ?? 0),
                        total: Int64(v.volumeTotalCapacity ?? 0))
  }

  static func internalDrive() -> DriveReading {
    let root = URL(fileURLWithPath: "/")
    guard let v = try? root.resourceValues(forKeys: keys) else { return DriveReading(name: "Internal", isInternal: true, url: nil) }
    return reading(root, v, isInternal: true)
  }

  /// Writable local drives that aren't built in. Disk images are read-only or hidden, so they drop out.
  static func externals() -> [DriveReading] {
    let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
    return urls.compactMap { url in
      guard url.path != "/", let v = try? url.resourceValues(forKeys: keys),
            v.volumeIsInternal != true, v.volumeIsReadOnly != true, v.volumeIsLocal == true else { return nil }
      return reading(url, v, isInternal: false)
    }
    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
}

// MARK: - Model

final class DrivesDockModel: ObservableObject {
  @Published private(set) var rows: [DriveReading] = []
  @Published private(set) var connected: [String] = []
  private var timer: Timer?
  private var tokens: [NSObjectProtocol] = []

  func start() {
    stop()
    refresh()
    let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
    let center = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                 NSWorkspace.didRenameVolumeNotification, NSWorkspace.didWakeNotification] {
      tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        // A mount can be announced before the volume is readable, so look again as it settles.
        for delay in [0.0, 1.0, 4.0] {
          DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.refresh() }
        }
      })
    }
  }

  func stop() {
    timer?.invalidate(); timer = nil
    tokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    tokens = []
  }

  /// Reads off the main thread: a drive that is dropping out can be slow to answer.
  func refresh() {
    let saved = UserDefaults.standard.stringArray(forKey: DrivesLogic.watchedKey)
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let externals = DrivesReader.externals()
      let rows = DrivesLogic.rows(internalDrive: DrivesReader.internalDrive(), externals: externals, saved: saved)
      DispatchQueue.main.async {
        guard let self else { return }
        if rows != self.rows { self.rows = rows }
        if externals.map(\.name) != self.connected { self.connected = externals.map(\.name) }
      }
    }
  }
}

// MARK: - View

struct DrivesDockWidget: View {
  @StateObject private var model = DrivesDockModel()

  var body: some View {
    DockCard(width: .medium, title: "Free space", symbol: "internaldrive") {
      VStack(spacing: model.rows.count > 2 ? 3 : 8) {
        ForEach(model.rows) { DrivesRow(drive: $0) }
      }
      .padding(.top, model.rows.count > 2 ? 0 : 2)
    }
    .contextMenu { Button("Choose drives…") { SettingsWindow.show(.drives) } }
    .onDefaultsChange { model.refresh() }
    .onAppear { model.start() }
    .onDisappear { model.stop() }
  }
}

private struct DrivesRow: View {
  let drive: DriveReading

  private var tint: Color {
    switch DrivesLogic.level(drive) {
    case .fine: return DockPalette.accent
    case .low: return WowColor.amber
    case .critical: return WowColor.red
    }
  }

  var body: some View {
    let connected = drive.url != nil
    let name = drive.isInternal ? "Internal" : drive.name
    let value = connected ? DrivesLogic.size(drive.free) : "Not connected"
    Button {
      if let url = drive.url { NSWorkspace.shared.open(url) }
    } label: {
      VStack(spacing: 2) {
        HStack(spacing: 4) {
          Text(name).font(DockFont.detail).foregroundStyle(DockPalette.textSecondary).lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 4)
          Text(value).font(DockFont.mono(10)).monospacedDigit().fixedSize()
            .foregroundStyle(DrivesLogic.level(drive) == .fine ? DockPalette.textPrimary : tint)
        }
        DockProgressBar(fraction: DrivesLogic.usedFraction(drive), tint: tint)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(connected ? "\(name): \(value) free of \(DrivesLogic.size(drive.total)). Click to open." : "\(name) isn't connected")
    .accessibilityLabel(connected ? "\(name), \(value) free of \(DrivesLogic.size(drive.total))" : "\(name), not connected")
  }
}
