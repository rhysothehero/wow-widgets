import AppKit
import SwiftUI

enum ConverterDockCategory: String, CaseIterable, Identifiable {
  case length = "Length", weight = "Weight", temperature = "Temp", data = "Data"
  var id: String { rawValue }
  var units: [ConverterDockUnit] {
    switch self {
    case .length: return [.init("mm", 0.001), .init("cm", 0.01), .init("m", 1), .init("km", 1000), .init("in", 0.0254), .init("ft", 0.3048), .init("yd", 0.9144), .init("mi", 1609.344)]
    case .weight: return [.init("g", 0.001), .init("kg", 1), .init("t", 1000), .init("oz", 0.028349523125), .init("lb", 0.45359237), .init("st", 6.35029318)]
    case .temperature: return [.init("°C", 1), .init("°F", 1), .init("K", 1)]
    case .data: return [.init("B", 1), .init("KB", 1e3), .init("MB", 1e6), .init("GB", 1e9), .init("TB", 1e12), .init("KiB", 1024), .init("MiB", 1_048_576), .init("GiB", 1_073_741_824)]
    }
  }
  var defaultPair: (Int, Int) {
    switch self {
    case .length: return (5, 2)      // ft -> m
    case .weight: return (4, 1)      // lb -> kg
    case .temperature: return (0, 1) // C -> F
    case .data: return (3, 2)        // GB -> MB
    }
  }
}

struct ConverterDockUnit: Equatable {
  let symbol: String
  /// Multiplier to the category's base unit (unused for temperature).
  let factor: Double
  init(_ symbol: String, _ factor: Double) { self.symbol = symbol; self.factor = factor }
}

/// Pure offline conversion logic (unit-tested).
enum ConverterDockMath {
  static func convert(_ value: Double, from: ConverterDockUnit, to: ConverterDockUnit, category: ConverterDockCategory) -> Double {
    if category == .temperature {
      let celsius: Double
      switch from.symbol {
      case "°F": celsius = (value - 32) * 5 / 9
      case "K": celsius = value - 273.15
      default: celsius = value
      }
      switch to.symbol {
      case "°F": return celsius * 9 / 5 + 32
      case "K": return celsius + 273.15
      default: return celsius
      }
    }
    return value * from.factor / to.factor
  }

  /// Up to 6 significant digits, trimmed zeros, thousands separators on the integer part.
  static func format(_ v: Double) -> String {
    guard v.isFinite else { return "—" }
    if v == 0 { return "0" }
    let a = abs(v)
    if a >= 1e15 || a < 1e-6 { return String(format: "%.3e", v) }
    let intDigits = a >= 1 ? Int(log10(a)) + 1 : 0
    let decimals = a >= 1 ? max(0, 6 - intDigits) : min(9, 6 + Int(ceil(-log10(a))) - 1)
    var s = String(format: "%.\(decimals)f", v)
    if s.contains(".") {
      while s.hasSuffix("0") { s.removeLast() }
      if s.hasSuffix(".") { s.removeLast() }
    }
    if s == "-0" { s = "0" }
    return group(s)
  }

  static func group(_ s: String) -> String {
    var neg = false
    var body = s
    if body.hasPrefix("-") { neg = true; body.removeFirst() }
    let parts = body.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
    let intPart = String(parts[0])
    var out = ""
    for (i, ch) in intPart.reversed().enumerated() {
      if i > 0 && i % 3 == 0 { out.append(",") }
      out.append(ch)
    }
    var r = String(out.reversed())
    if parts.count > 1 { r += "." + parts[1] }
    return (neg ? "-" : "") + r
  }

  static func parse(_ s: String) -> Double? {
    let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
    return t.isEmpty ? nil : Double(t)
  }
}

@MainActor
final class ConverterDockModel: ObservableObject {
  private let d = UserDefaults.standard
  @Published var category: ConverterDockCategory { didSet { d.set(category.rawValue, forKey: "wowwidgets.converter.category") } }
  @Published var fromIndex: Int { didSet { d.set(fromIndex, forKey: "wowwidgets.converter.from.\(category.rawValue)") } }
  @Published var toIndex: Int { didSet { d.set(toIndex, forKey: "wowwidgets.converter.to.\(category.rawValue)") } }
  @Published var input: String { didSet { d.set(input, forKey: "wowwidgets.converter.input") } }

  init() {
    let cat = ConverterDockCategory(rawValue: d.string(forKey: "wowwidgets.converter.category") ?? "") ?? .length
    category = cat
    let def = cat.defaultPair
    let n = cat.units.count
    let f = d.object(forKey: "wowwidgets.converter.from.\(cat.rawValue)") as? Int ?? def.0
    let t = d.object(forKey: "wowwidgets.converter.to.\(cat.rawValue)") as? Int ?? def.1
    fromIndex = f < n ? f : def.0
    toIndex = t < n ? t : def.1
    input = d.string(forKey: "wowwidgets.converter.input") ?? "1"
  }

  func select(_ c: ConverterDockCategory) {
    guard c != category else { return }
    category = c
    let def = c.defaultPair, n = c.units.count
    let f = d.object(forKey: "wowwidgets.converter.from.\(c.rawValue)") as? Int ?? def.0
    let t = d.object(forKey: "wowwidgets.converter.to.\(c.rawValue)") as? Int ?? def.1
    fromIndex = f < n ? f : def.0
    toIndex = t < n ? t : def.1
  }

  func swap() { let f = fromIndex; fromIndex = toIndex; toIndex = f }

  var result: String? {
    let u = category.units
    guard fromIndex < u.count, toIndex < u.count, let v = ConverterDockMath.parse(input) else { return nil }
    return ConverterDockMath.format(ConverterDockMath.convert(v, from: u[fromIndex], to: u[toIndex], category: category))
  }
}

private struct ConverterDockUnitMenu: View {
  let units: [ConverterDockUnit]
  @Binding var index: Int
  let label: String
  @State private var hover = false
  var body: some View {
    Menu {
      ForEach(Array(units.enumerated()), id: \.offset) { i, u in
        Button(u.symbol) { index = i }
      }
    } label: {
      HStack(spacing: 3) {
        Text(index < units.count ? units[index].symbol : "").font(.system(size: 11, weight: .semibold)).foregroundStyle(DockPalette.textPrimary)
        Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(DockPalette.textTertiary)
      }
      .frame(width: 52, height: 24)
      .background(hover ? DockPalette.controlHover : DockPalette.control)
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .onHover { hover = $0 }
    .accessibilityLabel(label)
  }
}

struct ConverterDockWidget: View {
  @StateObject private var model = ConverterDockModel()

  var body: some View {
    DockCard(width: .large) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 4) {
          Image(systemName: "arrow.left.arrow.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(DockPalette.textSecondary)
            .padding(.trailing, 2)
          ForEach(ConverterDockCategory.allCases) { c in
            DockChip(text: c.rawValue, selected: model.category == c) { withAnimation(.easeOut(duration: 0.2)) { model.select(c) } }.fixedSize()
          }
          Spacer(minLength: 0)
        }
        HStack(spacing: 6) {
          TextField("0", text: $model.input)
            .textFieldStyle(.plain)
            .font(DockFont.mono(12))
            .foregroundStyle(DockPalette.textPrimary)
            .padding(.horizontal, 8)
            .frame(width: 64, height: 24)
            .background(DockPalette.control)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel("Value to convert")
          ConverterDockUnitMenu(units: model.category.units, index: $model.fromIndex, label: "From unit")
          DockIconButton(symbol: "arrow.left.arrow.right", size: 22, help: "Swap units") { withAnimation(.easeOut(duration: 0.2)) { model.swap() } }
            .accessibilityLabel("Swap units")
          ConverterDockUnitMenu(units: model.category.units, index: $model.toIndex, label: "To unit")
          Spacer(minLength: 0)
        }
        HStack(spacing: 4) {
          if let r = model.result {
            Text("= \(r)").font(DockFont.mono(12)).foregroundStyle(DockPalette.accent).lineLimit(1).minimumScaleFactor(0.7)
            Text(model.category.units[model.toIndex].symbol).font(DockFont.detail).foregroundStyle(DockPalette.textSecondary)
          } else {
            Text("Enter a number").font(DockFont.detail).foregroundStyle(DockPalette.textTertiary)
          }
          Spacer(minLength: 0)
        }
        .frame(height: 14)
      }
    }
  }
}
