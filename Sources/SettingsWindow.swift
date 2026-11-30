import AppKit
import SwiftUI

extension View {
  /// Runs `action` after any preference changes in this app, so cards and Settings stay in step.
  func onDefaultsChange(_ action: @escaping () -> Void) -> some View {
    onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in action() }
  }
}

enum SettingsTab: Hashable {
  case widgets, clocks, shortcuts, timers, drives, printer
}

final class SettingsRouter: ObservableObject {
  @Published var tab = SettingsTab.widgets
}

/// The one Settings window. A normal window, so it can take typing and file pickers.
enum SettingsWindow {
  static var coordinator: DockCoordinator?
  private static var window: NSWindow?
  private static let router = SettingsRouter()

  static func show(_ tab: SettingsTab) {
    guard let coordinator else { return }
    installEditMenu()
    router.tab = tab
    if window == nil {
      let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(router: router, coordinator: coordinator)))
      w.title = "Wow Widgets Settings"
      w.styleMask = [.titled, .closable]
      w.isReleasedWhenClosed = false
      w.center()
      window = w
    }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }

  /// A menu-bar-only app has no main menu, so Cmd+V and friends need one before they work in a text field.
  private static func installEditMenu() {
    guard NSApp.mainMenu == nil else { return }
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let item = NSMenuItem()
    item.submenu = edit
    let main = NSMenu()
    main.addItem(item)
    NSApp.mainMenu = main
  }
}

struct SettingsView: View {
  @ObservedObject var router: SettingsRouter
  @ObservedObject var coordinator: DockCoordinator

  var body: some View {
    TabView(selection: $router.tab) {
      WidgetsSettings(coordinator: coordinator).tabItem { Text("Widgets") }.tag(SettingsTab.widgets)
      ClocksSettings(coordinator: coordinator).tabItem { Text("Clocks") }.tag(SettingsTab.clocks)
      ShortcutsSettings(coordinator: coordinator).tabItem { Text("Shortcuts") }.tag(SettingsTab.shortcuts)
      TimersSettings(coordinator: coordinator).tabItem { Text("Timers") }.tag(SettingsTab.timers)
      DrivesSettings(coordinator: coordinator).tabItem { Text("Drives") }.tag(SettingsTab.drives)
      BambuSetupForm().frame(maxHeight: .infinity, alignment: .top).tabItem { Text("Printer") }.tag(SettingsTab.printer)
    }
    .padding(16)
    .frame(width: 480, height: 520)
  }
}

/// "Show in dock" switch, so a widget can be turned on from the tab that sets it up.
private struct ShowInDock: View {
  @ObservedObject var coordinator: DockCoordinator
  let id: String
  var label = "Show in dock"

  var body: some View {
    Toggle(label, isOn: Binding(
      get: { coordinator.config.widgets.contains { $0.id == id && $0.enabled } },
      set: { coordinator.setEnabled(id, $0) }))
  }
}

private struct RemoveButton: View {
  let name: String
  let action: () -> Void
  var body: some View {
    Button(action: action) { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
      .buttonStyle(.plain)
      .help("Remove")
      .accessibilityLabel("Remove \(name)")
  }
}

private struct WidgetsSettings: View {
  @ObservedObject var coordinator: DockCoordinator

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Toggle("Show widgets", isOn: Binding(get: { coordinator.config.visible }, set: { coordinator.setVisible($0) }))
      Picker("Position", selection: Binding(get: { coordinator.config.position }, set: { coordinator.setPosition($0) })) {
        Text("Bottom centre").tag("bottom_center")
        Text("Top left").tag("top_left")
        Text("Top right").tag("top_right")
      }
      .frame(width: 260)
      Text("Tick to show. Drag to change the order.").font(.caption).foregroundStyle(.secondary)
      List {
        ForEach(coordinator.config.widgets, id: \.id) { entry in
          HStack {
            ShowInDock(coordinator: coordinator, id: entry.id, label: DockWidgetCatalog.label(entry.id))
            Spacer()
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
          }
        }
        .onMove { from, to in coordinator.moveWidgets(from: from, to: to) }
      }
    }
    .padding(8)
  }
}

private struct ClocksSettings: View {
  @ObservedObject var coordinator: DockCoordinator
  @AppStorage(ClocksMath.key) private var raw = ""
  @State private var query = ""

  private var ids: [String] { ClocksMath.parseIDs(raw) }
  private func store(_ next: [String]) { raw = next.joined(separator: ",") }

  var body: some View {
    let full = ids.count >= ClocksMath.maxClocks
    VStack(alignment: .leading, spacing: 10) {
      ShowInDock(coordinator: coordinator, id: "clocks")
      Text("Up to \(ClocksMath.maxClocks) clocks. Drag to change the order.").font(.caption).foregroundStyle(.secondary)
      List {
        ForEach(ids, id: \.self) { id in
          if let z = ClocksMath.zone(id: id) {
            HStack {
              Text(z.city)
              Text(z.tzID).font(.caption).foregroundStyle(.secondary)
              Spacer()
              if ids.count > 1 { RemoveButton(name: z.city) { store(ids.filter { $0 != id }) } }
            }
          }
        }
        .onMove { from, to in var next = ids; next.move(fromOffsets: from, toOffset: to); store(next) }
      }
      .frame(height: 150)
      TextField(full ? "Remove a clock to add another" : "Search for a city to add", text: $query)
        .textFieldStyle(.roundedBorder).disabled(full)
      List(full ? [] : ClocksMath.search(query, excluding: ids), id: \.id) { z in
        HStack {
          Text(z.city)
          Text(z.tzID).font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button("Add") { store(ids + [z.id]); query = "" }
        }
      }
    }
    .padding(8)
  }
}

private struct ShortcutsSettings: View {
  @ObservedObject var coordinator: DockCoordinator
  @StateObject private var apps = AppsDockModel()
  @StateObject private var bookmarks = BookmarksDockModel()
  @AppStorage(TogglesKind.shownKey) private var togglesRaw = ""
  @State private var link = ""
  @State private var linkError = false

  var body: some View {
    List {
      Section("Apps and folders") {
        ShowInDock(coordinator: coordinator, id: "apps")
        ForEach(apps.pins, id: \.self) { path in
          let name = FileManager.default.displayName(atPath: path)
          HStack {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 18, height: 18)
            Text(name).help(path)
            Spacer()
            RemoveButton(name: name) { apps.unpin(path) }
          }
        }
        .onMove { apps.movePins(from: $0, to: $1) }
        Button("Add app or folder…") { apps.addPin() }
      }
      Section("Web links") {
        ShowInDock(coordinator: coordinator, id: "bookmarks")
        ForEach(bookmarks.items) { item in
          HStack {
            Text(item.url).lineLimit(1).truncationMode(.middle)
            Spacer()
            RemoveButton(name: item.url) { bookmarks.remove(item.id) }
          }
        }
        .onMove { bookmarks.move(from: $0, to: $1) }
        HStack {
          TextField("example.com", text: $link).textFieldStyle(.roundedBorder).onSubmit(addLink)
          Button("Add link", action: addLink)
        }
        if linkError { Text("That isn't a web address.").font(.caption).foregroundStyle(.red) }
      }
      Section("Quick toggles") {
        ShowInDock(coordinator: coordinator, id: "toggles")
        ForEach(TogglesKind.allCases) { kind in
          let shown = TogglesKind.shown(togglesRaw)
          Toggle(kind.label, isOn: Binding(
            get: { shown.contains(kind) },
            set: { on in
              let next = TogglesKind.allCases.filter { $0 == kind ? on : shown.contains($0) }
              togglesRaw = next.map(\.rawValue).joined(separator: ",")
            }))
            .disabled(shown == [kind])   // keep at least one
            .padding(.leading, 18)
        }
      }
    }
    .onDefaultsChange { apps.reloadPins(); bookmarks.reload() }
    .padding(8)
  }

  private func addLink() {
    linkError = !bookmarks.add(link)
    if !linkError { link = "" }
  }
}

private struct DrivesSettings: View {
  @ObservedObject var coordinator: DockCoordinator
  @StateObject private var model = DrivesDockModel()

  var body: some View {
    let saved = UserDefaults.standard.stringArray(forKey: DrivesLogic.watchedKey)
    let watched = DrivesLogic.watched(saved: saved, connected: model.connected)
    // Chosen drives stay listed while unplugged, so they can be unticked.
    let names = model.connected + watched.filter { !model.connected.contains($0) }
    VStack(alignment: .leading, spacing: 10) {
      ShowInDock(coordinator: coordinator, id: "disk")
      Text("The internal disk always shows. Choose up to \(DrivesLogic.maxExternal) other drives; a chosen drive shows in red when it isn't connected.")
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      List {
        if names.isEmpty { Text("No external drives connected.").foregroundStyle(.secondary) }
        ForEach(names, id: \.self) { name in
          HStack {
            Toggle(name, isOn: Binding(
              get: { watched.contains(name) },
              set: { on in
                let next = on ? watched + [name] : watched.filter { $0 != name }
                UserDefaults.standard.set(next, forKey: DrivesLogic.watchedKey)
                model.refresh()
              }))
              .disabled(!watched.contains(name) && watched.count >= DrivesLogic.maxExternal)
            Spacer()
            if !model.connected.contains(name) { Text("Not connected").font(.caption).foregroundStyle(.secondary) }
          }
        }
      }
    }
    .padding(8)
    .onAppear { model.start() }
    .onDisappear { model.stop() }
  }
}

private struct TimersSettings: View {
  @ObservedObject var coordinator: DockCoordinator
  @AppStorage(PomodoroPhase.focus.minutesKey) private var focus = PomodoroPhase.focus.defaultMinutes
  @AppStorage(PomodoroPhase.shortBreak.minutesKey) private var shortBreak = PomodoroPhase.shortBreak.defaultMinutes
  @AppStorage(PomodoroPhase.longBreak.minutesKey) private var longBreak = PomodoroPhase.longBreak.defaultMinutes
  @AppStorage(WaterDockModel.goalKey) private var water = 8

  var body: some View {
    Form {
      Section("Pomodoro") {
        ShowInDock(coordinator: coordinator, id: "pomodoro")
        Stepper("Focus: \(focus) minutes", value: $focus, in: 1...180)
        Stepper("Short break: \(shortBreak) minutes", value: $shortBreak, in: 1...60)
        Stepper("Long break: \(longBreak) minutes", value: $longBreak, in: 1...90)
      }
      Section("Drink water") {
        ShowInDock(coordinator: coordinator, id: "water")
        Stepper("Daily goal: \(water) glasses", value: $water, in: 1...30)
      }
    }
    .formStyle(.grouped)
  }
}
