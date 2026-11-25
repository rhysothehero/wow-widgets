import AppKit

/// One guard for every Wow Widgets window: a frame must sit fully inside ONE
/// connected display's rect, or it is pulled onto the display it overlaps most (else the cursor's, else the first). Pure.
/// Coordinates are AppKit's (global, bottom-left origin) — the same space as `NSScreen.frame` / `visibleFrame`.
enum WindowScreenGuard {
  static func fit(_ frame: CGRect, in containers: [CGRect], cursor: CGPoint = .zero) -> CGRect {
    let all = containers.isEmpty ? [CGRect(x: 0, y: 0, width: 1280, height: 720)] : containers
    if all.contains(where: { $0.contains(frame) }) { return frame }
    func overlap(_ c: CGRect) -> CGFloat { let i = c.intersection(frame); return i.isNull ? 0 : i.width * i.height }
    let best = all.max(by: { overlap($0) < overlap($1) })
    let target = (best.map(overlap) ?? 0) > 0 ? best! : (all.first(where: { $0.contains(cursor) }) ?? all[0])
    var size = frame.size
    size.width = min(size.width, target.width)
    size.height = min(size.height, target.height)
    var origin = frame.origin
    origin.x = min(max(origin.x, target.minX), target.maxX - size.width)
    origin.y = min(max(origin.y, target.minY), target.maxY - size.height)
    return CGRect(origin: origin, size: size)
  }

  /// `CGWindowListCopyWindowInfo` bounds are top-left-origin relative to the PRIMARY display; AppKit frames are bottom-left.
  /// A window at negative CG y is not off-screen when a display sits above the primary one: convert before judging.
  static func appKitFrame(fromCG cg: CGRect, primaryHeight: CGFloat) -> CGRect {
    CGRect(x: cg.minX, y: primaryHeight - cg.maxY, width: cg.width, height: cg.height)
  }

  /// Live screens' full frames (overlay windows sit over the menu bar, so they are judged against `frame`, not `visibleFrame`).
  static var liveFrames: [CGRect] { NSScreen.screens.map(\.frame) }
}
