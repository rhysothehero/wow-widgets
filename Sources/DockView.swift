import AppKit
import SwiftUI

/// The floating dock window's content: one solid black `DockFrame` holding a row of inset `DockCard`s, ordered and
/// filtered by `coordinator.config.widgets` (enabled, in configured order). Each widget owns its own state.
struct DockView: View {
  @ObservedObject var coordinator: DockCoordinator
  /// Arrange mode: press and hold any card, then drag cards into a new order. Done (or the Done card) saves and leaves.
  @State private var arranging = false
  @State private var order: [String] = []
  @State private var dragging: String?

  private var liveIDs: [String] { coordinator.enabledDockTileIDs }

  var body: some View {
    DockFrame {
      HStack(spacing: DockMetrics.cardGap) {
        ForEach(arranging ? order : liveIDs, id: \.self) { id in
          card(id)
        }
        if arranging { doneCard }
        if liveIDs.isEmpty && !arranging { emptyCard }
      }
    }
  }

  @ViewBuilder
  private func card(_ id: String) -> some View {
    if arranging {
      // The card is inert while arranging (its own buttons can't fire); a drag moves it.
      ZStack { tile(for: id).allowsHitTesting(false) }
        .contentShape(RoundedRectangle(cornerRadius: DockMetrics.cardRadius, style: .continuous))
        .opacity(dragging == id ? 0.35 : 1)
        .modifier(DockJiggle(seed: id))
        .onDrag {
          dragging = id
          return NSItemProvider(object: id as NSString)
        }
        .onDrop(of: [.text], delegate: DockArrangeDropDelegate(id: id, order: $order, dragging: $dragging, commit: finishDrag))
        .help("Drag to rearrange")
    } else {
      tile(for: id)
        .contextMenu { Button("Settings…") { SettingsWindow.show(.widgets) } }
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.7).onEnded { _ in beginArranging() })
    }
  }

  private var doneCard: some View {
    DockCard(width: .small, title: "Arrange", symbol: "arrow.left.and.right") {
      Text("Drag cards into order").font(DockFont.detail).foregroundStyle(DockPalette.textSecondary).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      DockChip(text: "Done", selected: true) { endArranging() }
    }
  }

  private var emptyCard: some View {
    DockCard(width: .medium, title: "Wow Widgets", symbol: "square.grid.2x2") {
      Text("No widgets on. Turn some on from the menu-bar item.").font(DockFont.detail).foregroundStyle(DockPalette.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
  }

  private func beginArranging() {
    order = liveIDs
    withAnimation(.easeOut(duration: 0.2)) { arranging = true }
  }

  private func finishDrag() {
    dragging = nil
    coordinator.commitEnabledOrder(order)
  }

  private func endArranging() {
    coordinator.commitEnabledOrder(order)
    dragging = nil
    withAnimation(.easeOut(duration: 0.2)) { arranging = false }
  }

  @ViewBuilder
  private func tile(for id: String) -> some View {
    DockWidgetCatalog.view(for: id)
  }
}

/// Live reorder while a card is dragged over another: the order moves as you drag, and is saved once on drop.
private struct DockArrangeDropDelegate: DropDelegate {
  let id: String
  @Binding var order: [String]
  @Binding var dragging: String?
  let commit: () -> Void

  func dropEntered(info: DropInfo) {
    guard let from = dragging, from != id, let a = order.firstIndex(of: from), let b = order.firstIndex(of: id) else { return }
    withAnimation(.easeOut(duration: 0.18)) { order.move(fromOffsets: IndexSet(integer: a), toOffset: b > a ? b + 1 : b) }
  }
  func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
  func performDrop(info: DropInfo) -> Bool { commit(); return true }
}

/// A faint iOS-style wobble on cards while arranging (±0.7°, a different phase per card).
private struct DockJiggle: ViewModifier {
  let seed: String
  @State private var on = false
  func body(content: Content) -> some View {
    let phase = Double(abs(seed.hashValue) % 5) * 0.03
    content
      .rotationEffect(.degrees(on ? 0.7 : -0.7))
      .animation(.easeInOut(duration: 0.14 + phase).repeatForever(autoreverses: true), value: on)
      .onAppear { on = true }
  }
}
