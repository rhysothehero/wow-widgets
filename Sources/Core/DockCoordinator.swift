import Foundation
import Combine

/// Owns the live dock config (persisted to Application Support) and the arrange-mode ordering.
final class DockCoordinator: ObservableObject {
  @Published private(set) var config: DockConfig = ConfigStore.loadDock()
  /// Called when visibility or position changed, so the window can re-place itself.
  var onConfigChanged: (() -> Void)?

  /// True when this process is a test host, so widgets skip their timers.
  static let isRunningUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

  func save(_ newConfig: DockConfig) {
    guard newConfig != config else { return }
    let placementChanged = newConfig.visible != config.visible || newConfig.position != config.position
    config = newConfig
    do { try ConfigStore.saveDock(newConfig) } catch { AppLog.log("config save failed: \(error)") }
    if placementChanged { onConfigChanged?() }
  }

  func setEnabled(_ id: String, _ on: Bool) {
    var c = config
    guard let i = c.widgets.firstIndex(where: { $0.id == id }) else { return }
    c.widgets[i].enabled = on
    save(c)
  }

  func setPosition(_ p: String) { var c = config; c.position = p; save(c) }
  func setVisible(_ v: Bool) { var c = config; c.visible = v; save(c) }

  /// Rearranging: the enabled widgets' new order lands in the SAME slots the enabled entries already held.
  static func applyEnabledOrder(_ widgets: [DockWidgetEntry], enabledOrder: [String]) -> [DockWidgetEntry] {
    let enabled = widgets.filter(\.enabled).map(\.id)
    let wanted = enabledOrder.filter { enabled.contains($0) }
    guard Set(wanted) == Set(enabled) else { return widgets }
    var queue = wanted
    return widgets.map { w in
      guard w.enabled, !queue.isEmpty else { return w }
      return DockWidgetEntry(id: queue.removeFirst(), enabled: true)
    }
  }

  func commitEnabledOrder(_ order: [String]) {
    var c = config
    c.widgets = Self.applyEnabledOrder(c.widgets, enabledOrder: order)
    save(c)
  }

  /// Reordering in Settings, which lists every widget, on or off.
  func moveWidgets(from: IndexSet, to: Int) {
    var c = config
    let moving = from.map { c.widgets[$0] }
    let insert = to - from.filter { $0 < to }.count
    for i in from.reversed() { c.widgets.remove(at: i) }
    c.widgets.insert(contentsOf: moving, at: insert)
    save(c)
  }

  var enabledDockTileIDs: [String] { config.widgets.filter(\.enabled).map(\.id) }
}
