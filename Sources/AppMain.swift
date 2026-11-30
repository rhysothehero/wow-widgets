import AppKit

@main
enum WowWidgetsMain {
  static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // menu-bar only, no Dock icon
    app.run()
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private let coordinator = DockCoordinator()
  private var dock: DockWindowController?
  private var statusItem: NSStatusItem?

  func applicationDidFinishLaunching(_ notification: Notification) {
    AppLog.log("wow-widgets launched")
    SettingsWindow.coordinator = coordinator
    let controller = DockWindowController(coordinator: coordinator)
    dock = controller
    coordinator.onConfigChanged = { [weak controller] in controller?.applyVisibility() }
    controller.applyVisibility()

    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Wow Widgets")
    let menu = NSMenu()
    menu.delegate = self
    item.menu = menu
    statusItem = item

    // Displays added/removed/rearranged: re-place the dock on the pinned (or fallback) screen.
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak controller] _ in
      controller?.applyVisibility()
    }
  }

  // MARK: Menu (rebuilt every time it opens, so it always reflects the current config)

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    let cfg = coordinator.config

    let show = NSMenuItem(title: "Show widgets", action: #selector(toggleVisible), keyEquivalent: "")
    show.state = cfg.visible ? .on : .off
    show.target = self
    menu.addItem(show)

    let widgets = NSMenuItem(title: "Widgets", action: nil, keyEquivalent: "")
    let sub = NSMenu()
    for entry in cfg.widgets {
      let it = NSMenuItem(title: DockWidgetCatalog.label(entry.id), action: #selector(toggleWidget(_:)), keyEquivalent: "")
      it.representedObject = entry.id
      it.state = entry.enabled ? .on : .off
      it.target = self
      sub.addItem(it)
    }
    widgets.submenu = sub
    menu.addItem(widgets)

    let pos = NSMenuItem(title: "Position", action: nil, keyEquivalent: "")
    let posMenu = NSMenu()
    for (id, title) in [("bottom_center", "Bottom centre"), ("top_left", "Top left"), ("top_right", "Top right")] {
      let it = NSMenuItem(title: title, action: #selector(setPosition(_:)), keyEquivalent: "")
      it.representedObject = id
      it.state = cfg.position == id ? .on : .off
      it.target = self
      posMenu.addItem(it)
    }
    pos.submenu = posMenu
    menu.addItem(pos)

    let reset = NSMenuItem(title: "Reset position (pin this screen)", action: #selector(resetPosition), keyEquivalent: "")
    reset.target = self
    menu.addItem(reset)

    menu.addItem(.separator())
    let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
    settings.target = self
    menu.addItem(settings)
    let quit = NSMenuItem(title: "Quit Wow Widgets", action: #selector(quit), keyEquivalent: "q")
    quit.target = self
    menu.addItem(quit)
  }

  @objc private func openSettings() { SettingsWindow.show(.widgets) }

  @objc private func toggleVisible() { coordinator.setVisible(!coordinator.config.visible) }

  @objc private func toggleWidget(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    coordinator.setEnabled(id, sender.state != .on)
  }

  @objc private func setPosition(_ sender: NSMenuItem) {
    if let id = sender.representedObject as? String { coordinator.setPosition(id) }
  }

  /// Pins the screen the cursor is on and moves the dock there. The menu is open, so the cursor is on the menu-bar's own screen.
  @objc private func resetPosition() {
    let s = ScreenPin.pinCursorScreen()
    AppLog.log("reset position: pinned \(s?.localizedName ?? "none")")
    dock?.applyVisibility()
  }

  @objc private func quit() { NSApp.terminate(nil) }
}
