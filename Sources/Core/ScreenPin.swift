import AppKit

/// Which display the widget dock lives on. ONE rule: the screen the user pinned (while it is connected), else the notched
/// screen, else the built-in display, else the primary display. The first resolution is remembered, so the dock stays on one
/// chosen screen. The pin is saved by display UUID (stable across reboots and re-plugs, unlike CGDirectDisplayID); a pinned
/// screen that is unplugged is ignored, not forgotten: it wins again when it returns.
enum ScreenPin {
  private static let pinnedKey = "wowwidgets.pinnedScreenUUID"

  /// First screen with a nonzero top safe-area inset, i.e. a real hardware notch.
  static func notchScreen(in screens: [NSScreen] = NSScreen.screens) -> NSScreen? {
    screens.first { $0.safeAreaInsets.top > 0 }
  }

  static func isBuiltinDisplay(_ screen: NSScreen) -> Bool {
    guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
    return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
  }

  static func displayUUID(_ screen: NSScreen) -> String? {
    guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
      let cf = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(n.uint32Value))?.takeRetainedValue()
    else { return nil }
    return CFUUIDCreateString(nil, cf) as String?
  }

  static func pinnedScreen(from screens: [NSScreen] = NSScreen.screens, defaults: UserDefaults = .standard) -> NSScreen? {
    guard let id = defaults.string(forKey: pinnedKey) else { return nil }
    return screens.first { displayUUID($0) == id }
  }

  static func pin(_ screen: NSScreen, defaults: UserDefaults = .standard) {
    if let id = displayUUID(screen) { defaults.set(id, forKey: pinnedKey) }
  }

  /// Pure "which of these frames contains this point" selection. `NSEvent.mouseLocation` and `NSScreen.frame` share the same
  /// global, bottom-left-origin coordinate space, so a plain `contains` is right.
  static func pickByCursor<T>(from items: [T], frameOf: (T) -> CGRect, cursor: CGPoint) -> T? {
    items.first(where: { frameOf($0).contains(cursor) })
  }

  /// "Reset position": pin whichever screen the cursor is on (falls back to the current target).
  @discardableResult
  static func pinCursorScreen() -> NSScreen? {
    let s = pickByCursor(from: NSScreen.screens, frameOf: { $0.frame }, cursor: NSEvent.mouseLocation) ?? resolveTargetScreen()
    if let s { pin(s) }
    return s
  }

  static func resolveTargetScreen() -> NSScreen? {
    if let p = pinnedScreen() { return p }
    // Nothing pinned yet: notch screen, else built-in, else the PRIMARY display (never the cursor), then remember it.
    let s = notchScreen() ?? NSScreen.screens.first(where: isBuiltinDisplay) ?? NSScreen.screens.first ?? NSScreen.main
    if let s { pin(s) }
    return s
  }
}
