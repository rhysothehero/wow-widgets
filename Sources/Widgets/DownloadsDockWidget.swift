import AppKit
import SwiftUI

enum DownloadsLogic {
  static func isIgnored(_ name: String) -> Bool {
    if name.hasPrefix(".") { return true }
    let ext = (name as NSString).pathExtension.lowercased()
    return ext == "crdownload" || ext == "download" || ext == "part"
  }

  static func newest(_ items: [(url: URL, date: Date)], limit: Int) -> [(url: URL, date: Date)] {
    Array(items.filter { !isIgnored($0.url.lastPathComponent) }.sorted { $0.date > $1.date }.prefix(limit))
  }

  static func age(from date: Date, now: Date = Date()) -> String {
    let s = Int(max(0, now.timeIntervalSince(date)))
    if s < 60 { return "now" }
    if s < 3600 { return "\(s / 60)m" }
    if s < 86400 { return "\(s / 3600)h" }
    if s < 86400 * 7 { return "\(s / 86400)d" }
    return "\(s / (86400 * 7))w"
  }
}

struct DownloadsDockItem: Identifiable {
  let url: URL
  let date: Date
  var id: String { url.path }
}

@MainActor
final class DownloadsDockModel: ObservableObject {
  @Published var items: [DownloadsDockItem] = []
  @Published var icons: [String: NSImage] = [:]
  @Published var failed = false
  private var timer: Timer?
  private var signature = ""
  private let queue = DispatchQueue(label: "wowwidgets.downloads", qos: .utility)
  static let folder = URL(fileURLWithPath: NSHomeDirectory() + "/Downloads", isDirectory: true)

  func start() {
    refresh()
    timer?.invalidate()
    let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func stop() { timer?.invalidate(); timer = nil }

  func refresh() {
    queue.async { [weak self] in
      var found: [(url: URL, date: Date)] = []
      var bad = false
      do {
        let urls = try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey, .addedToDirectoryDateKey], options: [.skipsHiddenFiles])
        for u in urls {
          let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .addedToDirectoryDateKey])
          found.append((u, v?.addedToDirectoryDate ?? v?.contentModificationDate ?? .distantPast))
        }
      } catch { bad = true }
      let top = DownloadsLogic.newest(found, limit: 4)
      let sig = top.map { $0.url.path + "\($0.date.timeIntervalSince1970)" }.joined(separator: "|") + (bad ? "!" : "")
      var icons: [String: NSImage] = [:]
      for t in top { icons[t.url.path] = NSWorkspace.shared.icon(forFile: t.url.path) }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        // Ages still tick even if the list is unchanged.
        self.signature = sig
        withAnimation(.easeOut(duration: 0.2)) {
          self.failed = bad
          self.icons = icons
          self.items = top.map { DownloadsDockItem(url: $0.url, date: $0.date) }
        }
      }
    }
  }
}

struct DownloadsDockWidget: View {
  @StateObject private var model = DownloadsDockModel()

  var body: some View {
    DockCard(width: .large, title: "Downloads", symbol: "arrow.down.circle") {
      HStack(alignment: .top, spacing: 6) {
        VStack(alignment: .leading, spacing: 0) {
          if model.failed {
            Text("Can't read Downloads. Allow access in System Settings > Privacy.").font(DockFont.detail)
              .foregroundStyle(DockPalette.textTertiary).lineLimit(3)
          } else if model.items.isEmpty {
            Text("Nothing downloaded lately").font(DockFont.detail).foregroundStyle(DockPalette.textTertiary)
          } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], alignment: .leading, spacing: 2) {
              ForEach(model.items) { item in
                DownloadsDockRow(item: item, icon: model.icons[item.id])
              }
            }
          }
          Spacer(minLength: 0)
        }
        DockIconButton(symbol: "folder.fill", size: 30, help: "Open Downloads") { NSWorkspace.shared.open(DownloadsDockModel.folder) }
          .accessibilityLabel("Open Downloads")
      }
    }
    .contextMenu {
      Button("Open Downloads") { NSWorkspace.shared.open(DownloadsDockModel.folder) }
    }
    .onAppear { model.start() }
    .onDisappear { model.stop() }
  }
}

private struct DownloadsDockRow: View {
  let item: DownloadsDockItem
  let icon: NSImage?
  @State private var hover = false
  var body: some View {
    HStack(spacing: 5) {
      Image(nsImage: icon ?? NSImage()).resizable().frame(width: 18, height: 18)
      VStack(alignment: .leading, spacing: 0) {
        Text(item.url.lastPathComponent).font(.system(size: 10, weight: .medium)).foregroundStyle(.white)
          .lineLimit(1).truncationMode(.middle)
        Text(DownloadsLogic.age(from: item.date)).font(.system(size: 9)).foregroundStyle(DockPalette.textTertiary).monospacedDigit()
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 4).frame(height: 24)
    .background(hover ? DockPalette.control : Color.clear)
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    .animation(.easeOut(duration: 0.15), value: hover)
    .contentShape(Rectangle())
    .onHover { hover = $0 }
    .onTapGesture { NSWorkspace.shared.open(item.url) }
    .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
    .contextMenu { Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } }
    .help(item.url.lastPathComponent)
    .accessibilityLabel("\(item.url.lastPathComponent), \(DownloadsLogic.age(from: item.date))")
    .accessibilityAddTraits(.isButton)
  }
}
