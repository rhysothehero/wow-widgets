import SwiftUI
import AppKit

struct BookmarksDockItem: Codable, Equatable, Identifiable {
  var id: String
  var url: String
}

enum BookmarksDockLogic {
  /// Parses clipboard/typed text into a web URL. Accepts http(s) URLs, and
  /// bare hosts with a dot ("carwow.co.uk/cars") which get https://.
  static func parseURL(_ raw: String?) -> URL? {
    guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty,
          !s.contains(" "), !s.contains("\n") else { return nil }
    if !s.contains("://") {
      guard s.contains("."), !s.hasPrefix(".") else { return nil }
      s = "https://" + s
    }
    guard let u = URL(string: s), let scheme = u.scheme?.lowercased(),
          scheme == "http" || scheme == "https",
          let host = u.host, host.contains(".") else { return nil }
    return u
  }

  static func host(_ url: URL) -> String {
    var h = (url.host ?? url.absoluteString).lowercased()
    if h.hasPrefix("www.") { h.removeFirst(4) }
    return h
  }

  static func initial(_ url: URL) -> String {
    guard let c = host(url).first(where: { $0.isLetter || $0.isNumber }) else { return "?" }
    return String(c).uppercased()
  }

  /// Stable hue 0...1 from the host (FNV-1a, not Swift's per-launch hashValue).
  static func hue(_ url: URL) -> Double {
    var h: UInt32 = 2166136261
    for b in host(url).utf8 { h = (h ^ UInt32(b)) &* 16777619 }
    return Double(h % 360) / 360.0
  }

  /// Label under a tile: host without the TLD ("carwow.co.uk" -> "carwow").
  static func label(_ url: URL) -> String {
    host(url).split(separator: ".").first.map(String.init) ?? host(url)
  }

  static func adding(_ url: URL, to list: [BookmarksDockItem], id: String = UUID().uuidString) -> [BookmarksDockItem] {
    if list.contains(where: { $0.url == url.absoluteString }) { return list }
    return list + [BookmarksDockItem(id: id, url: url.absoluteString)]
  }
}

final class BookmarksDockModel: ObservableObject {
  static let key = "wowwidgets.bookmarks.items"
  @Published private(set) var items: [BookmarksDockItem] = []
  @Published var note: String?

  init() { reload() }

  /// Picks up changes made in Settings (or by another card).
  func reload() {
    let saved = UserDefaults.standard.data(forKey: Self.key)
      .flatMap { try? JSONDecoder().decode([BookmarksDockItem].self, from: $0) } ?? []
    if saved != items { items = saved }
  }

  /// Adds a typed link. False if it isn't a web address.
  func add(_ text: String) -> Bool {
    guard let url = BookmarksDockLogic.parseURL(text) else { return false }
    items = BookmarksDockLogic.adding(url, to: items)
    save()
    return true
  }

  func move(from: IndexSet, to: Int) {
    items.move(fromOffsets: from, toOffset: to)
    save()
  }

  private func save() {
    if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: Self.key) }
  }

  func addFromClipboard() {
    let raw = NSPasteboard.general.string(forType: .string)
    guard let url = BookmarksDockLogic.parseURL(raw) else { flash("No link on the clipboard"); return }
    let next = BookmarksDockLogic.adding(url, to: items)
    if next == items { flash("Already saved"); return }
    withAnimation(.easeOut(duration: 0.2)) { items = next }
    save()
  }

  func remove(_ id: String) {
    withAnimation(.easeOut(duration: 0.2)) { items.removeAll { $0.id == id } }
    save()
  }

  func open(_ item: BookmarksDockItem) {
    if let u = URL(string: item.url) { NSWorkspace.shared.open(u) }
  }

  private func flash(_ s: String) {
    withAnimation(.easeOut(duration: 0.2)) { note = s }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
      withAnimation(.easeOut(duration: 0.2)) { self?.note = nil }
    }
  }
}

struct BookmarksDockWidget: View {
  @StateObject private var model = BookmarksDockModel()

  var body: some View {
    DockCard(width: .large) {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 6) {
          Image(systemName: "bookmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(DockPalette.textSecondary)
          Text("BOOKMARKS").font(DockFont.caption).tracking(0.6).foregroundStyle(DockPalette.textSecondary)
          if let n = model.note {
            Text(n).font(DockFont.detail).foregroundStyle(DockPalette.accent).lineLimit(1).transition(.opacity)
          }
          Spacer(minLength: 0)
        }
        .frame(height: 14)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(alignment: .top, spacing: 8) {
            ForEach(model.items) { item in
              BookmarksDockTile(item: item, open: { model.open(item) }, remove: { model.remove(item.id) })
            }
            BookmarksDockAddTile { model.addFromClipboard() }
          }
        }
        .frame(height: 46)
      }
    }
    .contextMenu {
      Button("Add link from clipboard") { model.addFromClipboard() }
      Button("Edit bookmarks…") { SettingsWindow.show(.shortcuts) }
    }
    .onDefaultsChange { model.reload() }
  }
}

private struct BookmarksDockTile: View {
  let item: BookmarksDockItem
  let open: () -> Void
  let remove: () -> Void
  @State private var hover = false
  var body: some View {
    let url = URL(string: item.url)
    let hue = url.map(BookmarksDockLogic.hue) ?? 0
    VStack(spacing: 3) {
      Button(action: open) {
        Text(url.map(BookmarksDockLogic.initial) ?? "?")
          .font(DockFont.value(15)).foregroundStyle(Color(hue: hue, saturation: 0.35, brightness: 1.0))
          .frame(width: 32, height: 32)
          .background(hover ? Color(hue: hue, saturation: 0.5, brightness: 0.42) : Color(hue: hue, saturation: 0.5, brightness: 0.30))
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          .scaleEffect(hover ? 1.04 : 1)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Open \(url.map(BookmarksDockLogic.host) ?? item.url)")
      Text(url.map(BookmarksDockLogic.label) ?? "").font(.system(size: 8, weight: .medium))
        .foregroundStyle(DockPalette.textTertiary).lineLimit(1).frame(width: 36)
    }
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .help(item.url)
    .contextMenu {
      Button("Open") { open() }
      Button("Remove", role: .destructive) { remove() }
    }
  }
}

private struct BookmarksDockAddTile: View {
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    VStack(spacing: 3) {
      Button(action: action) {
        Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
          .foregroundStyle(hover ? DockPalette.textPrimary : DockPalette.textSecondary)
          .frame(width: 32, height: 32)
          .background(hover ? DockPalette.controlHover : DockPalette.control)
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Add link from clipboard")
      Text("paste").font(.system(size: 8, weight: .medium)).foregroundStyle(DockPalette.textTertiary).frame(width: 36)
    }
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .help("Add the link on your clipboard")
  }
}
