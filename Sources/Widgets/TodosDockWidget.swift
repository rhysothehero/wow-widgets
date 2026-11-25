import SwiftUI
import Combine

/// Pure list logic for the Todos dock card (unit-tested).
enum TodosDockLogic {
  static let maxRows = 3

  /// Open todos, today-pinned first (stable), capped at `maxRows`; `more` is
  /// how many open todos did not fit.
  static func visible(_ todos: [Todo], maxRows: Int = TodosDockLogic.maxRows) -> (rows: [Todo], more: Int) {
    let open = todos.filter { !$0.done }
    let ordered = open.filter { $0.today } + open.filter { !$0.today }
    return (Array(ordered.prefix(maxRows)), max(0, ordered.count - maxRows))
  }

  static func openCount(_ todos: [Todo]) -> Int { todos.filter { !$0.done }.count }

  static func header(open: Int, more: Int) -> String {
    if open == 0 { return "all clear" }
    return more > 0 ? "\(open) open \u{00B7} +\(more) more" : "\(open) open"
  }

  static func cleaned(_ raw: String) -> String? {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
  }
}

/// Reads/writes the SAME todos.json the Todos panel and voice path use
/// (via `TodoStore`, the single mutation choke point, which also pushes to
/// the sync endpoint). The coordinator is private to AppDelegate, so the card
/// re-reads the file on a light poll instead of owning a second store.
final class TodosDockModel: ObservableObject {
  @Published private(set) var todos: [Todo] = []
  private var timer: Timer?
  private let queue = DispatchQueue(label: "wowwidgets.todos", qos: .utility)
  private var lastStamp: Date?

  func start() {
    refresh(force: true)
    guard !DockCoordinator.isRunningUnitTests else { return }
    let t = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh(force: false) }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func stop() { timer?.invalidate(); timer = nil }

  private func refresh(force: Bool) {
    queue.async { [weak self] in
      guard let self else { return }
      let stamp = TodoStore.path().flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
      if !force, stamp == self.lastStamp, stamp != nil { return }
      self.lastStamp = stamp
      let list = TodoStore.load()
      DispatchQueue.main.async { if list != self.todos { self.todos = list } }
    }
  }

  func toggle(_ id: String) {
    withAnimation(.easeOut(duration: 0.2)) {
      todos = TodoStore.mutate { list in
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].done.toggle()
      }
    }
  }

  func add(_ text: String) {
    guard let t = TodosDockLogic.cleaned(text) else { return }
    withAnimation(.easeOut(duration: 0.2)) {
      todos = TodoStore.mutate { $0.append(Todo(id: TodoStore.newID(), text: t)) }
    }
  }
}

struct TodosDockWidget: View {
  @StateObject private var model = TodosDockModel()
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    let v = TodosDockLogic.visible(model.todos)
    let open = TodosDockLogic.openCount(model.todos)
    DockCard(width: .large) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Image(systemName: "checklist").font(.system(size: 10, weight: .semibold)).foregroundStyle(DockPalette.textSecondary)
          Text("TODOS").font(DockFont.caption).tracking(0.6).foregroundStyle(DockPalette.textSecondary)
          Text(TodosDockLogic.header(open: open, more: v.more))
            .font(DockFont.detail).foregroundStyle(DockPalette.textTertiary).lineLimit(1)
          Spacer(minLength: 0)
          addField
        }
        .frame(height: 16)
        VStack(alignment: .leading, spacing: 0) {
          if v.rows.isEmpty {
            Text("Nothing open. Add one above.").font(DockFont.detail).foregroundStyle(DockPalette.textTertiary)
              .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          } else {
            ForEach(v.rows) { todo in
              row(todo)
                .transition(.opacity)
            }
          }
          Spacer(minLength: 0)
        }
        .frame(height: 46, alignment: .top)
      }
    }
    .onAppear { model.start() }
    .onDisappear { model.stop() }
  }

  private var addField: some View {
    HStack(spacing: 4) {
      Image(systemName: "plus").font(.system(size: 8, weight: .bold)).foregroundStyle(DockPalette.textTertiary)
      TextField("Add a todo", text: $draft)
        .textFieldStyle(.plain).font(DockFont.detail).foregroundStyle(DockPalette.textPrimary)
        .focused($focused)
        .onSubmit { model.add(draft); draft = "" }
        .accessibilityLabel("Add a todo")
    }
    .padding(.horizontal, 8).frame(width: 118, height: 16)
    .background(focused ? DockPalette.controlHover : DockPalette.control)
    .clipShape(Capsule())
    .animation(.easeOut(duration: 0.2), value: focused)
  }

  private func row(_ todo: Todo) -> some View {
    TodosDockRow(todo: todo) { model.toggle(todo.id) }
  }
}

private struct TodosDockRow: View {
  let todo: Todo
  let toggle: () -> Void
  @State private var hover = false
  var body: some View {
    HStack(spacing: 8) {
      Button(action: toggle) {
        ZStack {
          Circle().strokeBorder(hover ? DockPalette.accent : DockPalette.textTertiary, lineWidth: 1.2)
          if hover { Image(systemName: "checkmark").font(.system(size: 6, weight: .heavy)).foregroundStyle(DockPalette.accent) }
        }
        .frame(width: 11, height: 11)
        .frame(width: 20, height: 15)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Complete \(todo.text)")
      Text(todo.text).font(DockFont.body).foregroundStyle(DockPalette.textPrimary).lineLimit(1).truncationMode(.tail)
      if todo.today {
        Circle().fill(DockPalette.accent).frame(width: 4, height: 4)
      }
      Spacer(minLength: 0)
    }
    .frame(height: 15)
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
  }
}
