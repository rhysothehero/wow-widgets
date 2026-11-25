import AppKit
import SwiftUI

/// Pure colour formatting for the Colour dock widget (unit-tested).
enum ColorPickerDockFormat {
  static let historyLimit = 6

  static func hex(r: Int, g: Int, b: Int) -> String {
    func c(_ v: Int) -> Int { max(0, min(255, v)) }
    let digits = Array("0123456789ABCDEF")
    func pair(_ v: Int) -> String { String([digits[c(v) / 16], digits[c(v) % 16]]) }
    return "#" + pair(r) + pair(g) + pair(b)
  }

  /// "#RRGGBB" (upper-case) or nil when the string isn't a 3/6 digit hex.
  static func normalizedHex(_ s: String) -> String? {
    var t = s.trimmingCharacters(in: .whitespaces).uppercased()
    if t.hasPrefix("#") { t.removeFirst() }
    if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
    guard t.count == 6, t.allSatisfy({ $0.isHexDigit }) else { return nil }
    return "#" + t
  }

  static func components(hex: String) -> (r: Int, g: Int, b: Int)? {
    guard let h = normalizedHex(hex), let v = Int(h.dropFirst(), radix: 16) else { return nil }
    return ((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF)
  }

  static func rgbString(hex: String) -> String? {
    guard let c = components(hex: hex) else { return nil }
    return "rgb(\(c.r), \(c.g), \(c.b))"
  }

  static func hex(from color: NSColor) -> String? {
    guard let c = color.usingColorSpace(.sRGB) else { return nil }
    func b(_ x: CGFloat) -> Int { Int((x * 255).rounded()) }
    return hex(r: b(c.redComponent), g: b(c.greenComponent), b: b(c.blueComponent))
  }

  /// Newest first, de-duplicated, capped.
  static func pushed(_ history: [String], _ hex: String, limit: Int = historyLimit) -> [String] {
    Array(([hex] + history.filter { $0 != hex }).prefix(limit))
  }

  static func color(hex: String) -> Color {
    guard let c = components(hex: hex) else { return .clear }
    return Color(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255, opacity: 1)
  }
}

@MainActor
final class ColorPickerDockModel: ObservableObject {
  private static let historyKey = "wowwidgets.colorpicker.history"
  @Published private(set) var history: [String]
  @Published private(set) var copiedHex: String?
  private var sampler: NSColorSampler?
  private var flash: DispatchWorkItem?

  init() {
    let saved = UserDefaults.standard.stringArray(forKey: Self.historyKey) ?? []
    history = Array(saved.compactMap(ColorPickerDockFormat.normalizedHex).prefix(ColorPickerDockFormat.historyLimit))
  }

  var current: String? { history.first }

  func pick() {
    let s = NSColorSampler()
    sampler = s
    s.show { [weak self] color in
      DispatchQueue.main.async {
        guard let self else { return }
        self.sampler = nil
        guard let color, let hex = ColorPickerDockFormat.hex(from: color) else { return }
        self.history = ColorPickerDockFormat.pushed(self.history, hex)
        UserDefaults.standard.set(self.history, forKey: Self.historyKey)
        self.copy(hex)
      }
    }
  }

  func copy(_ hex: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(hex, forType: .string)
    flash?.cancel()
    withAnimation(.easeOut(duration: 0.2)) { copiedHex = hex }
    let w = DispatchWorkItem { [weak self] in withAnimation(.easeOut(duration: 0.2)) { self?.copiedHex = nil } }
    flash = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: w)
  }

  func stop() { flash?.cancel(); flash = nil; copiedHex = nil }
}

private struct ColorPickerDockSwatch: View {
  let hex: String
  let size: CGFloat
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Circle().fill(ColorPickerDockFormat.color(hex: hex))
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color.white.opacity(hover ? 0.5 : 0.16), lineWidth: 1))
        .scaleEffect(hover ? 1.12 : 1)
    }
    .buttonStyle(.plain)
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .help("Copy \(hex)")
    .accessibilityLabel("Copy \(hex)")
  }
}

struct ColorPickerDockWidget: View {
  @StateObject private var model = ColorPickerDockModel()
  @State private var hoverMain = false

  var body: some View {
    DockCard(width: .medium, title: "Colour", symbol: "eyedropper") {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 8) {
          mainSwatch
          readout
          Spacer(minLength: 0)
          DockIconButton(symbol: "eyedropper", size: 26, prominent: true, help: "Pick a colour from the screen") { model.pick() }
            .accessibilityLabel("Pick colour from screen")
        }
        HStack(spacing: 6) {
          ForEach(0..<ColorPickerDockFormat.historyLimit, id: \.self) { i in
            if i < model.history.count {
              ColorPickerDockSwatch(hex: model.history[i], size: 14) { model.copy(model.history[i]) }
            } else {
              Circle().strokeBorder(DockPalette.hairline, lineWidth: 1).frame(width: 14, height: 14)
            }
          }
          Spacer(minLength: 0)
        }
      }
    }
    .onDisappear { model.stop() }
  }

  @ViewBuilder private var mainSwatch: some View {
    if let hex = model.current {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(ColorPickerDockFormat.color(hex: hex))
        .frame(width: 28, height: 28)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    } else {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .strokeBorder(DockPalette.textTertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        .frame(width: 28, height: 28)
    }
  }

  @ViewBuilder private var readout: some View {
    if let hex = model.current {
      Button { model.copy(hex) } label: {
        VStack(alignment: .leading, spacing: 1) {
          Text(model.copiedHex == hex ? "Copied" : hex)
            .font(DockFont.mono(13)).foregroundStyle(model.copiedHex == hex ? DockPalette.accent : DockPalette.textPrimary)
          Text(ColorPickerDockFormat.rgbString(hex: hex) ?? "")
            .font(.system(size: 9, weight: .regular, design: .monospaced)).foregroundStyle(DockPalette.textSecondary)
            .lineLimit(1).minimumScaleFactor(0.8)
        }
        .opacity(hoverMain ? 0.8 : 1)
      }
      .buttonStyle(.plain)
      .onHover { hoverMain = $0 }
      .accessibilityLabel("Copy \(hex)")
    } else {
      Text("Pick a colour")
        .font(DockFont.detail).foregroundStyle(DockPalette.textTertiary)
    }
  }
}
