import AppKit
import ImageIO
import SwiftUI

/// Pure logic for the screenshots widget (unit-tested).
enum ScreenshotsLogic {
  static func isScreenshotName(_ name: String) -> Bool {
    guard name.hasPrefix("Screenshot") || name.hasPrefix("Screen Shot") else { return false }
    let ext = (name as NSString).pathExtension.lowercased()
    return ext == "png" || ext == "jpg" || ext == "jpeg"
  }

  /// Expands `~` and falls back to ~/Desktop for nil / empty.
  static func resolveFolder(_ raw: String?, home: String = NSHomeDirectory()) -> String {
    guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return home + "/Desktop" }
    if raw == "~" { return home }
    if raw.hasPrefix("~/") { return home + String(raw.dropFirst(1)) }
    return raw
  }

  static func newest(_ items: [(url: URL, date: Date)], limit: Int) -> [URL] {
    items.filter { isScreenshotName($0.url.lastPathComponent) }
      .sorted { $0.date > $1.date }
      .prefix(limit).map(\.url)
  }
}

struct ScreenshotsDockShot: Identifiable, Equatable {
  let url: URL
  var id: String { url.path }
}

@MainActor
final class ScreenshotsDockModel: ObservableObject {
  @Published var shots: [ScreenshotsDockShot] = []
  @Published var thumbs: [String: NSImage] = [:]
  @Published var unreadable = false
  private var timer: Timer?
  private var signature = ""
  private let queue = DispatchQueue(label: "wowwidgets.screenshots", qos: .utility)

  func start() {
    refresh()
    timer?.invalidate()
    let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func stop() { timer?.invalidate(); timer = nil }

  func refresh() {
    queue.async { [weak self] in
      let folder = ScreenshotsLogic.resolveFolder(UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"))
      let dir = URL(fileURLWithPath: folder, isDirectory: true)
      var items: [(url: URL, date: Date)] = []
      var failed = false
      do {
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey], options: [.skipsHiddenFiles])
        for u in urls where ScreenshotsLogic.isScreenshotName(u.lastPathComponent) {
          let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
          items.append((u, v?.creationDate ?? v?.contentModificationDate ?? .distantPast))
        }
      } catch { failed = true }
      let top = ScreenshotsLogic.newest(items, limit: 3)
      let sig = top.map(\.path).joined(separator: "|") + (failed ? "!" : "")
      var made: [String: NSImage] = [:]
      for u in top { if let img = Self.thumbnail(u) { made[u.path] = img } }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        if sig == self.signature { return }
        self.signature = sig
        withAnimation(.easeOut(duration: 0.2)) {
          self.unreadable = failed
          self.thumbs = made
          self.shots = top.map(ScreenshotsDockShot.init)
        }
      }
    }
  }

  nonisolated static func thumbnail(_ url: URL) -> NSImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 192,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
  }

  func capture() {
    queue.async {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      p.arguments = ["-ic"]
      try? p.run()
      p.waitUntilExit()
    }
  }
}

struct ScreenshotsDockWidget: View {
  @StateObject private var model = ScreenshotsDockModel()

  var body: some View {
    DockCard(width: .large, title: "Screenshots", symbol: "camera.viewfinder") {
      HStack(spacing: 6) {
        if model.unreadable {
          Text("Can't read the screenshots folder").font(DockFont.detail).foregroundStyle(DockPalette.textTertiary)
        } else if model.shots.isEmpty {
          Text("No screenshots yet").font(DockFont.detail).foregroundStyle(DockPalette.textTertiary)
        }
        ForEach(model.shots) { shot in
          ScreenshotsDockThumb(url: shot.url, image: model.thumbs[shot.id])
            .transition(.opacity)
        }
        Spacer(minLength: 0)
        DockIconButton(symbol: "camera.fill", size: 34, prominent: true, help: "Capture a region to the clipboard") { model.capture() }
          .accessibilityLabel("Capture region to clipboard")
      }
      .frame(height: 46)
    }
    .onAppear { model.start() }
    .onDisappear { model.stop() }
  }
}

private struct ScreenshotsDockThumb: View {
  let url: URL
  let image: NSImage?
  @State private var hover = false
  var body: some View {
    ZStack {
      DockPalette.control
      if let image {
        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
      } else {
        Image(systemName: "photo").font(.system(size: 12)).foregroundStyle(DockPalette.textTertiary)
      }
    }
    .frame(width: 66, height: 46)
    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(hover ? DockPalette.accent : DockPalette.hairline, lineWidth: 1))
    .scaleEffect(hover ? 1.03 : 1)
    .animation(.easeOut(duration: 0.15), value: hover)
    .onHover { hover = $0 }
    .onTapGesture { NSWorkspace.shared.open(url) }
    .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
    .help(url.lastPathComponent)
    .accessibilityLabel("Screenshot \(url.lastPathComponent)")
    .accessibilityAddTraits(.isButton)
  }
}
