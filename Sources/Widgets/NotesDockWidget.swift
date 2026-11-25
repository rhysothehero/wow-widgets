import SwiftUI
import AppKit

enum NotesDockLogic {
  static func words(_ s: String) -> Int {
    s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
  }
  static func hint(_ s: String) -> String {
    if s.isEmpty { return "empty" }
    let w = words(s)
    return "\(w) word\(w == 1 ? "" : "s") \u{00B7} \(s.count) chars"
  }
  /// Hard cap so a runaway paste can't bloat UserDefaults.
  static let maxChars = 20_000
  static func clamp(_ s: String) -> String { s.count > maxChars ? String(s.prefix(maxChars)) : s }
}

final class NotesDockModel: ObservableObject {
  static let key = "wowwidgets.notes.text"
  @Published var text: String
  private var pending: DispatchWorkItem?

  init(defaults: UserDefaults = .standard) {
    text = defaults.string(forKey: Self.key) ?? ""
  }

  func edited() {
    let clamped = NotesDockLogic.clamp(text)
    if clamped != text { text = clamped }
    pending?.cancel()
    let w = DispatchWorkItem { [weak self] in self?.flush() }
    pending = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
  }

  func flush() {
    pending?.cancel(); pending = nil
    UserDefaults.standard.set(text, forKey: Self.key)
  }

  func clear() { text = ""; flush() }
}

struct NotesDockWidget: View {
  @StateObject private var model = NotesDockModel()
  @State private var copied = false

  var body: some View {
    DockCard(width: .large) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Image(systemName: "note.text").font(.system(size: 10, weight: .semibold)).foregroundStyle(DockPalette.textSecondary)
          Text("QUICK NOTE").font(DockFont.caption).tracking(0.6).foregroundStyle(DockPalette.textSecondary)
          Text(NotesDockLogic.hint(model.text)).font(DockFont.detail).monospacedDigit()
            .foregroundStyle(DockPalette.textTertiary).lineLimit(1)
          Spacer(minLength: 0)
          DockIconButton(symbol: copied ? "checkmark" : "doc.on.doc", size: 18, help: "Copy note") { copy() }
            .accessibilityLabel("Copy note")
          DockIconButton(symbol: "trash", size: 18, help: "Clear note") {
            withAnimation(.easeOut(duration: 0.2)) { model.clear() }
          }
          .accessibilityLabel("Clear note")
          .opacity(model.text.isEmpty ? 0.35 : 1)
          .disabled(model.text.isEmpty)
        }
        .frame(height: 18)
        ZStack(alignment: .topLeading) {
          TextEditor(text: $model.text)
            .font(DockFont.body)
            .foregroundStyle(DockPalette.textPrimary)
            .modifier(NotesDockNoChrome())
            .onChange(of: model.text) { _ in model.edited() }
            .accessibilityLabel("Quick note")
          if model.text.isEmpty {
            Text("Jot something down\u{2026}").font(DockFont.body).foregroundStyle(DockPalette.textTertiary)
              .padding(.leading, 5).padding(.top, 0).allowsHitTesting(false)
          }
        }
        .frame(height: 40)
      }
    }
    .onDisappear { model.flush() }
  }

  private func copy() {
    guard !model.text.isEmpty else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(model.text, forType: .string)
    withAnimation(.easeOut(duration: 0.2)) { copied = true }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(.easeOut(duration: 0.2)) { copied = false } }
  }
}

private struct NotesDockNoChrome: ViewModifier {
  func body(content: Content) -> some View {
    if #available(macOS 13.0, *) {
      content.scrollContentBackground(.hidden).background(Color.clear)
    } else {
      content.background(Color.clear)
    }
  }
}
