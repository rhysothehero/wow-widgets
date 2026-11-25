import AppKit
import SwiftUI

enum EmojiDockCategory: String, CaseIterable, Identifiable {
  case faces = "Faces", gestures = "Hands", objects = "Things", symbols = "Signs"
  var id: String { rawValue }
  var items: [String] {
    switch self {
    case .faces: return "😀 😂 🥹 😊 😍 😎 🤔 😅 😭 🙃 😴 🤯 🥳 😬 🙄 😇 🤗 😤 🫠 😮‍💨 🤩 😉 🥲 😌".split(separator: " ").map(String.init)
    case .gestures: return "👍 👎 👏 🙌 🙏 👌 ✌️ 🤞 🤝 💪 👋 🫡 🤌 👀 🫶 🤙 ☝️ 👉 👈 ✋ 🖖 🤘 🫰 ✍️".split(separator: " ").map(String.init)
    case .objects: return "💡 🔥 🚀 🎉 ✨ 📌 📎 🔒 🔑 💻 📱 📷 🎧 ☕️ 🍕 🎁 📅 🧪 🛠️ 📦 🔔 🧠 🚗 🏁".split(separator: " ").map(String.init)
    case .symbols: return "✅ ❌ ⚠️ ❗️ ❓ 💯 ➕ ➖ ➡️ ⬆️ ⬇️ ⬅️ ❤️ 💙 💚 ⭐️ ⚡️ ♻️ 🔴 🟢 🟡 🔵 ✔️ ™️".split(separator: " ").map(String.init)
    }
  }
}

/// Pure grid + recents logic (unit-tested).
enum EmojiDockLogic {
  static let recentLimit = 6
  static let gridCount = 24

  static func pushed(_ recents: [String], _ e: String, limit: Int = recentLimit) -> [String] {
    Array(([e] + recents.filter { $0 != e }).prefix(limit))
  }

  /// Recents first, then the category, de-duplicated, trimmed to the grid size.
  static func grid(recents: [String], category: [String], count: Int = gridCount) -> [String] {
    var seen = Set<String>(), out: [String] = []
    for e in recents + category where !seen.contains(e) {
      seen.insert(e); out.append(e)
      if out.count == count { break }
    }
    return out
  }
}

@MainActor
final class EmojiDockModel: ObservableObject {
  private static let key = "wowwidgets.emoji.recents"
  @Published var category: EmojiDockCategory = .faces
  @Published private(set) var recents: [String]
  @Published private(set) var copied: String?
  private var flash: DispatchWorkItem?

  init() { recents = Array((UserDefaults.standard.stringArray(forKey: Self.key) ?? []).prefix(EmojiDockLogic.recentLimit)) }

  var grid: [String] { EmojiDockLogic.grid(recents: recents, category: category.items) }

  func copy(_ e: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(e, forType: .string)
    recents = EmojiDockLogic.pushed(recents, e)
    UserDefaults.standard.set(recents, forKey: Self.key)
    flash?.cancel()
    withAnimation(.easeOut(duration: 0.2)) { copied = e }
    let w = DispatchWorkItem { [weak self] in withAnimation(.easeOut(duration: 0.2)) { self?.copied = nil } }
    flash = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
  }

  func stop() { flash?.cancel(); flash = nil; copied = nil }
}

private struct EmojiDockCell: View {
  let emoji: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Text(emoji).font(.system(size: 15))
        .frame(width: 22, height: 21)
        .background(hover ? DockPalette.controlHover : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .accessibilityLabel("Copy \(emoji)")
  }
}

struct EmojiDockWidget: View {
  @StateObject private var model = EmojiDockModel()
  private let cols = Array(repeating: GridItem(.fixed(22), spacing: 0), count: 12)

  var body: some View {
    DockCard(width: .large) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 4) {
          Image(systemName: "face.smiling").font(.system(size: 10, weight: .semibold)).foregroundStyle(DockPalette.textSecondary).padding(.trailing, 2)
          ForEach(EmojiDockCategory.allCases) { c in
            DockChip(text: c.rawValue, selected: model.category == c) { withAnimation(.easeOut(duration: 0.2)) { model.category = c } }.fixedSize()
          }
          Spacer(minLength: 0)
          Text(model.copied == nil ? "" : "Copied")
            .font(DockFont.caption).foregroundStyle(DockPalette.accent)
            .frame(width: 44, alignment: .trailing)
        }
        .frame(height: 20)
        LazyVGrid(columns: cols, spacing: 0) {
          ForEach(Array(model.grid.enumerated()), id: \.offset) { _, e in
            EmojiDockCell(emoji: e) { model.copy(e) }
          }
        }
        .frame(width: 264, alignment: .leading)
      }
    }
    .onDisappear { model.stop() }
  }
}
