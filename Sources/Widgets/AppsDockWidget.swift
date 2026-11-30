import AppKit
import SwiftUI

enum AppsLogic {
  static let key = "wowwidgets.apps.pinned"
  static let maxRunning = 6

  static func defaultPins(exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
    ["/System/Library/CoreServices/Finder.app", "/Applications/Safari.app", "/System/Applications/Utilities/Terminal.app", "/Applications/Utilities/Terminal.app"]
      .filter(exists)
      .reduce(into: [String]()) { acc, p in
        let name = (p as NSString).lastPathComponent
        if !acc.contains(where: { ($0 as NSString).lastPathComponent == name }) { acc.append(p) }
      }
  }

  static func adding(_ path: String, to pins: [String]) -> [String] {
    pins.contains(path) ? pins : pins + [path]
  }

  static func removing(_ path: String, from pins: [String]) -> [String] { pins.filter { $0 != path } }

  /// Frontmost first is NOT applied (stable order); just cap.
  static func cap<T>(_ items: [T], _ n: Int = maxRunning) -> [T] { Array(items.prefix(n)) }
}

struct AppsDockRunning: Identifiable {
  let pid: pid_t
  let name: String
  let icon: NSImage?
  var id: pid_t { pid }
}

@MainActor
final class AppsDockModel: ObservableObject {
  @Published var running: [AppsDockRunning] = []
  @Published var frontPID: pid_t = 0
  @Published var pins: [String]
  private var tokens: [NSObjectProtocol] = []

  init() { pins = Self.savedPins() }

  private static func savedPins() -> [String] {
    UserDefaults.standard.stringArray(forKey: AppsLogic.key) ?? AppsLogic.defaultPins()
  }

  /// Picks up changes made in Settings (or by another card).
  func reloadPins() {
    let saved = Self.savedPins()
    if saved != pins { pins = saved }
  }

  func movePins(from: IndexSet, to: Int) {
    var next = pins
    next.move(fromOffsets: from, toOffset: to)
    setPins(next)
  }

  func start() {
    reload()
    guard tokens.isEmpty else { return }
    let nc = NSWorkspace.shared.notificationCenter
    for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
      tokens.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor in self?.reload() }
      })
    }
  }

  func stop() {
    let nc = NSWorkspace.shared.notificationCenter
    tokens.forEach { nc.removeObserver($0) }
    tokens = []
  }

  func reload() {
    let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
    let list = AppsLogic.cap(apps).map { AppsDockRunning(pid: $0.processIdentifier, name: $0.localizedName ?? "App", icon: $0.icon) }
    withAnimation(.easeOut(duration: 0.2)) {
      running = list
      frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
    }
  }

  func activate(_ pid: pid_t) {
    NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps])
  }

  func open(_ path: String) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }

  func addPin() {
    let p = NSOpenPanel()
    p.canChooseFiles = true
    p.canChooseDirectories = true
    p.allowsMultipleSelection = true
    p.directoryURL = URL(fileURLWithPath: "/Applications")
    p.prompt = "Pin"
    NSApp.activate(ignoringOtherApps: true)
    p.begin { [weak self] r in
      guard r == .OK else { return }
      let paths = p.urls.map(\.path)
      Task { @MainActor in
        guard let self else { return }
        self.setPins(paths.reduce(self.pins) { AppsLogic.adding($1, to: $0) })
      }
    }
  }

  func unpin(_ path: String) { setPins(AppsLogic.removing(path, from: pins)) }

  private func setPins(_ new: [String]) {
    withAnimation(.easeOut(duration: 0.2)) { pins = new }
    UserDefaults.standard.set(new, forKey: AppsLogic.key)
  }
}

struct AppsDockWidget: View {
  @StateObject private var model = AppsDockModel()

  var body: some View {
    DockCard(width: .large, title: "Apps", symbol: "square.grid.2x2") {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          ForEach(model.running) { app in
            AppsDockIcon(icon: app.icon, name: app.name, dot: app.pid == model.frontPID) { model.activate(app.pid) }
          }
          Spacer(minLength: 0)
        }
        .frame(height: 24)
        HStack(spacing: 6) {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              ForEach(model.pins, id: \.self) { path in
                AppsDockIcon(icon: NSWorkspace.shared.icon(forFile: path), name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, dot: false, small: true) { model.open(path) }
                  .contextMenu {
                    Button("Unpin") { model.unpin(path) }
                    Button("Edit shortcuts…") { SettingsWindow.show(.shortcuts) }
                  }
              }
            }
          }
          Spacer(minLength: 0)
          DockIconButton(symbol: "plus", size: 20, help: "Pin an app or folder") { model.addPin() }
            .accessibilityLabel("Pin an app or folder")
        }
        .frame(height: 20)
      }
    }
    .contextMenu { Button("Edit shortcuts…") { SettingsWindow.show(.shortcuts) } }
    .onDefaultsChange { model.reloadPins() }
    .onAppear { model.start() }
    .onDisappear { model.stop() }
  }
}

private struct AppsDockIcon: View {
  let icon: NSImage?
  let name: String
  let dot: Bool
  var small = false
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    let s: CGFloat = small ? 18 : 22
    Button(action: action) {
      ZStack(alignment: .bottom) {
        Image(nsImage: icon ?? NSImage()).resizable().frame(width: s, height: s)
          .scaleEffect(hover ? 1.12 : 1)
          .padding(.bottom, small ? 0 : 2)
        if dot { Circle().fill(DockPalette.accent).frame(width: 3, height: 3) }
      }
      .frame(width: s + 6, height: s + 2)
      .background(hover ? DockPalette.control : Color.clear)
      .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
    .animation(.easeOut(duration: 0.15), value: hover)
    .onHover { hover = $0 }
    .help(name)
    .accessibilityLabel(name)
  }
}
