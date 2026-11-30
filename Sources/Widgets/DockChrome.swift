import AppKit
import SwiftUI

/// The dock's visual system: a solid black frame with slightly lighter panels
/// inset into it (the cooldock look). Every widget — old or new — is a
/// `DockCard` inside the one `DockFrame`, so spacing, radii and type stay in
/// step. Radii are concentric: frame 26 − frame padding 8 = card 18.
enum DockMetrics {
  static let framePadding: CGFloat = 8
  static let frameRadius: CGFloat = 26
  static let cardGap: CGFloat = 8
  static let cardRadius: CGFloat = 18
  static let cardHeight: CGFloat = 92
  /// Inner padding of a card's content.
  static let cardInset: CGFloat = 12
}

enum DockPalette {
  /// The frame: pure black, no transparency.
  static let frame = Color.black
  /// The inset panels: a step lighter than the frame.
  static let card = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
  /// Controls sitting ON a card (buttons, chips, tracks).
  static let control = Color.white.opacity(0.10)
  static let controlHover = Color.white.opacity(0.18)
  static let hairline = Color.white.opacity(0.07)
  static let textPrimary = Color.white
  static let textSecondary = Color.white.opacity(0.58)
  static let textTertiary = Color.white.opacity(0.36)
  static let accent = WowColor.cyan
}

enum DockCardWidth {
  case small   // square, glanceable number / icon
  case medium  // number + detail line, or a short list
  case large   // lists, grids
  case custom(CGFloat)
  var points: CGFloat {
    switch self {
    case .small: return 100
    case .medium: return 196
    case .large: return 292
    case .custom(let w): return w
    }
  }
}

/// One inset panel. Fixed height, fixed width class, content top-leading.
struct DockCard<Content: View>: View {
  var width: DockCardWidth = .medium
  /// Optional small caps title + SF Symbol shown top-left, the way every card
  /// labels itself. Pass nil for a free-form card.
  var title: String? = nil
  var symbol: String? = nil
  var tint: Color = DockPalette.textSecondary
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if title != nil || symbol != nil {
        HStack(spacing: 5) {
          if let symbol {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
          }
          if let title {
            Text(title.uppercased()).font(DockFont.caption).tracking(0.6).foregroundStyle(DockPalette.textSecondary).lineLimit(1)
          }
          Spacer(minLength: 0)
        }
      }
      content
    }
    .padding(DockMetrics.cardInset)
    .frame(width: width.points, height: DockMetrics.cardHeight, alignment: .topLeading)
    .background(DockPalette.card)
    .clipShape(RoundedRectangle(cornerRadius: DockMetrics.cardRadius, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: DockMetrics.cardRadius, style: .continuous).strokeBorder(DockPalette.hairline, lineWidth: 1))
  }
}

/// The solid black frame around the row of cards.
struct DockFrame<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    content
      .padding(DockMetrics.framePadding)
      .background(DockPalette.frame)
      .clipShape(RoundedRectangle(cornerRadius: DockMetrics.frameRadius, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: DockMetrics.frameRadius, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
      .padding(4) // room for the window shadow
  }
}

enum DockFont {
  static let caption = Font.system(size: 9, weight: .semibold)
  static let body = Font.system(size: 12, weight: .medium)
  static let detail = Font.system(size: 10, weight: .regular)
  static func value(_ size: CGFloat = 26) -> Font { .system(size: size, weight: .semibold, design: .rounded) }
  static func mono(_ size: CGFloat = 12) -> Font { .system(size: size, weight: .medium, design: .monospaced) }
}

/// Small round/rounded icon button used inside cards.
struct DockIconButton: View {
  let symbol: String
  var size: CGFloat = 26
  var prominent = false
  var help: String = ""
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: size * 0.42, weight: .semibold))
        .foregroundStyle(prominent ? Color.black : DockPalette.textPrimary)
        .frame(width: size, height: size)
        .background(prominent ? DockPalette.accent : (hover ? DockPalette.controlHover : DockPalette.control))
        .clipShape(Circle())
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .help(help)
  }
}

/// Pill-shaped text chip/button.
struct DockChip: View {
  let text: String
  var selected = false
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Text(text).font(.system(size: 10, weight: .semibold))
        .foregroundStyle(selected ? Color.black : DockPalette.textPrimary)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(selected ? DockPalette.accent : (hover ? DockPalette.controlHover : DockPalette.control))
        .clipShape(Capsule())
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
  }
}

/// Thin progress track.
struct DockProgressBar: View {
  let fraction: Double
  var tint: Color = DockPalette.accent
  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .leading) {
        Capsule().fill(DockPalette.control)
        Capsule().fill(tint).frame(width: max(0, min(1, fraction)) * g.size.width)
      }
    }
    .frame(height: 5)
  }
}

/// The dock's window: a borderless NON-ACTIVATING panel that can still become
/// key, so a text field inside a card (notes, a todo, a converter) takes typing
/// without Wow Widgets stealing focus from whatever app the user is in.
final class DockPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}
