import AppKit
import Combine
import SwiftUI

/// The floating dock window: a borderless non-activating panel at window level 25 (above the menu bar), on all Spaces.
/// Shown while `config.visible`. Sized to its SwiftUI content's fitting size (`NSHostingView.fittingSize`) and positioned
/// against the target screen's WORK AREA (`visibleFrame`) per `config.position`.
/// Where the macOS Dock is, so the bottom-centre widget dock never sits on it. With the Dock set to auto-hide, `visibleFrame` reserves
/// nothing for it, so a window at the bottom edge covers both the Dock when it slides up and the strip of screen that reveals it. The
/// widget dock lifts by the Dock's height instead (read from the Dock's own preferences) and follows pref changes live.
enum DockPlacement {
  /// Extra lift for a bottom-pinned window. 0 unless the Dock is auto-hidden AND on the bottom edge (a visible Dock is already excluded
  /// from `visibleFrame`; a side Dock never reaches the bottom).
  static func autohideLift(autohide: Bool, orientation: String, tileSize: CGFloat, magnification: Bool, largeSize: CGFloat) -> CGFloat {
    guard autohide, orientation == "bottom" else { return 0 }
    let icon = magnification ? max(tileSize, largeSize) : tileSize
    return (icon + 28).rounded(.up)   // the Dock's own padding + indicator row around the icons
  }

  static func currentLift() -> CGFloat {
    let d = UserDefaults(suiteName: "com.apple.dock")
    let tile = CGFloat((d?.object(forKey: "tilesize") as? NSNumber)?.doubleValue ?? 64)
    let large = CGFloat((d?.object(forKey: "largesize") as? NSNumber)?.doubleValue ?? 128)
    return autohideLift(autohide: d?.bool(forKey: "autohide") ?? false, orientation: d?.string(forKey: "orientation") ?? "bottom",
                        tileSize: tile, magnification: d?.bool(forKey: "magnification") ?? false, largeSize: large)
  }
}

final class DockWindowController: NSWindowController {
  private var dockPrefsObserver: NSObjectProtocol?
  private var defaultsObserver: NSObjectProtocol?
  private let coordinator: DockCoordinator
  private var cancellable: AnyCancellable?
  private var resizeWorkItem: DispatchWorkItem?

  /// Breathing room off the work-area edge the dock is pinned to.
  private static let margin: CGFloat = 16.0

  init(coordinator: DockCoordinator) {
    self.coordinator = coordinator
    let hosting = NSHostingView(rootView: DockView(coordinator: coordinator))
    let window = DockPanel(
      contentRect: NSRect(x: 0, y: 0, width: 40, height: 40),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.isFloatingPanel = true
    window.becomesKeyOnlyIfNeeded = true // a click on a text field makes the panel key; a click on a button does not
    window.level = NSWindow.Level(rawValue: 25) // above the menu bar
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
    window.isMovableByWindowBackground = false
    window.ignoresMouseEvents = false // unlike the main window, the dock's tiles ARE clickable (media transport, shortcuts, clipboard)
    window.hidesOnDeactivate = false
    window.contentView = hosting
    super.init(window: window)

    // Re-fit + reposition whenever any tile's data changes (a new weather
    // reading, a track change, …) — content size can genuinely change
    // (e.g. a long meeting title), same reasoning as dock.js's own
    // per-update resizeToFit() calls. Debounced slightly so a burst of
    // near-simultaneous refreshes (boot, e.g.) doesn't thrash the window
    // frame on every single one.
    // The Dock's auto-hide / size / position changed in System Settings: re-place now.
    dockPrefsObserver = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.dock.prefchanged"), object: nil, queue: .main) { [weak self] _ in
      self?.scheduleResize()
    }
    // A widget setting (say, a fourth clock) can change a card's width.
    defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
      self?.scheduleResize()
    }
    cancellable = coordinator.objectWillChange
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.scheduleResize() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private func scheduleResize() {
    resizeWorkItem?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.resizeAndReposition() }
    resizeWorkItem = work
    // objectWillChange fires BEFORE the @Published value actually lands, so
    // hop one runloop turn (not zero-delay) before measuring — otherwise
    // fittingSize reads the view's PREVIOUS content.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: work)
  }

  /// Show/hide + reposition per the CURRENT config. Repositioning always runs (even while hidden).
  func applyVisibility() {
    resizeAndReposition()
    if coordinator.config.visible {
      window?.orderFrontRegardless() // matches the main window's own no-focus-steal convention
    } else {
      window?.orderOut(nil)
    }
  }

  private func targetVisibleFrame() -> NSRect? {
    // One screen rule: pinned > notch > built-in > primary (see ScreenPin).
    let screen = ScreenPin.resolveTargetScreen()
    return screen?.visibleFrame
  }

  private func resizeAndReposition() {
    guard let window, let hosting = window.contentView as? NSHostingView<DockView> else { return }
    let fitting = hosting.fittingSize
    let width = max(fitting.width, 20)
    let height = max(fitting.height, 20)
    guard let visible = targetVisibleFrame() else {
      window.setContentSize(NSSize(width: width, height: height))
      return
    }
    let x: CGFloat
    let y: CGFloat
    switch coordinator.config.position {
    case "top_right":
      x = visible.origin.x + visible.width - width - Self.margin
      y = visible.origin.y + visible.height - height - Self.margin
    case "top_left":
      x = visible.origin.x + Self.margin
      y = visible.origin.y + visible.height - height - Self.margin
    default: // "bottom_center" — default + fallback for anything unrecognized
      x = visible.origin.x + (visible.width - width) / 2.0
      y = visible.origin.y + Self.margin + DockPlacement.currentLift()
    }
    window.setFrame(WindowScreenGuard.fit(NSRect(x: x, y: y, width: width, height: height), in: WindowScreenGuard.liveFrames, cursor: NSEvent.mouseLocation), display: true)
  }
}
