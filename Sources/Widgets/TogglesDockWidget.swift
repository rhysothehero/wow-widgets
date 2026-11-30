import AppKit
import SwiftUI

// MARK: - Pure logic

enum TogglesParse {
  /// `defaults read` boolean output ("1", "true", "YES") -> Bool; nil when unreadable/missing.
  static func defaultsBool(_ out: String?) -> Bool? {
    guard let s = out?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !s.isEmpty else { return nil }
    if ["1", "true", "yes"].contains(s) { return true }
    if ["0", "false", "no"].contains(s) { return false }
    return nil
  }
  /// `defaults read -g AppleInterfaceStyle` prints "Dark" in dark mode and errors (nil) in light.
  static func isDark(_ out: String?) -> Bool {
    out?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "dark"
  }
  /// Desktop icons are shown unless CreateDesktop is explicitly false.
  static func desktopIconsHidden(_ out: String?) -> Bool { defaultsBool(out) == false }
  static func darkModeScript(_ on: Bool) -> String {
    "tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)"
  }
}

enum TogglesKind: String, CaseIterable, Identifiable {
  case dark, awake, icons, hidden
  var id: String { rawValue }
  static let shownKey = "wowwidgets.toggles.shown"
  /// The chosen toggles in their usual order; all of them if nothing valid is saved.
  static func shown(_ raw: String) -> [TogglesKind] {
    let chosen = Set(raw.split(separator: ",").map(String.init))
    let list = allCases.filter { chosen.contains($0.rawValue) }
    return list.isEmpty ? allCases : list
  }
  var label: String { switch self { case .dark: return "Dark"; case .awake: return "Awake"; case .icons: return "Icons"; case .hidden: return "Hidden" } }
  var symbolOn: String {
    switch self { case .dark: return "moon.fill"; case .awake: return "cup.and.saucer.fill"; case .icons: return "eye.slash.fill"; case .hidden: return "eye.fill" }
  }
  var symbolOff: String {
    switch self { case .dark: return "sun.max.fill"; case .awake: return "cup.and.saucer"; case .icons: return "eye.fill"; case .hidden: return "eye.slash.fill" }
  }
  var help: String {
    switch self {
    case .dark: return "Dark Mode. macOS may ask to let Wow Widgets control System Events (System Settings > Privacy & Security > Automation)."
    case .awake: return "Keep Awake: runs caffeinate so the Mac and display don't sleep. Stops when Wow Widgets quits."
    case .icons: return "Hide Desktop Icons (restarts Finder)."
    case .hidden: return "Show Hidden Files in Finder (restarts Finder)."
    }
  }
}

// MARK: - Shell

enum TogglesShell {
  /// Runs a tool off the main thread. Returns trimmed stdout and exit status.
  static func run(_ path: String, _ args: [String]) -> (out: String?, status: Int32) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = Pipe()
    do { try p.run() } catch { return (nil, -1) }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let s = String(data: data, encoding: .utf8)
    return (p.terminationStatus == 0 ? s : nil, p.terminationStatus)
  }
  static func defaultsRead(_ domain: String, _ key: String) -> String? {
    run("/usr/bin/defaults", ["read", domain, key]).out
  }
}

// MARK: - Model

@MainActor
final class TogglesDockModel: ObservableObject {
  @Published var states: [TogglesKind: Bool] = [:]
  @Published var busy: Set<TogglesKind> = []
  @Published var note: String?
  private var caffeinate: Process?
  private var terminateObserver: NSObjectProtocol?

  init() {
    terminateObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
      self?.caffeinate?.terminate()
    }
  }
  deinit {
    caffeinate?.terminate()
    if let o = terminateObserver { NotificationCenter.default.removeObserver(o) }
  }

  func refresh() {
    let ownAwake = caffeinate?.isRunning == true
    DispatchQueue.global(qos: .utility).async {
      let dark = TogglesParse.isDark(TogglesShell.defaultsRead("-g", "AppleInterfaceStyle"))
      let icons = TogglesParse.desktopIconsHidden(TogglesShell.defaultsRead("com.apple.finder", "CreateDesktop"))
      let hidden = TogglesParse.defaultsBool(TogglesShell.defaultsRead("com.apple.finder", "AppleShowAllFiles")) == true
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.states[.dark] = dark
        self.states[.icons] = icons
        self.states[.hidden] = hidden
        self.states[.awake] = ownAwake
      }
    }
  }

  func isOn(_ k: TogglesKind) -> Bool { states[k] ?? false }

  func toggle(_ k: TogglesKind) {
    guard !busy.contains(k) else { return }
    let target = !isOn(k)
    note = nil
    switch k {
    case .awake: setAwake(target)
    case .dark: apply(k, target) {
      let r = TogglesShell.run("/usr/bin/osascript", ["-e", TogglesParse.darkModeScript(target)])
      return r.status == 0 ? nil : "Dark Mode needs Automation permission: allow Wow Widgets to control System Events in System Settings > Privacy & Security."
    }
    case .icons: apply(k, target) {
      let r = TogglesShell.run("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", target ? "false" : "true"])
      _ = TogglesShell.run("/usr/bin/killall", ["Finder"])
      return r.status == 0 ? nil : "Couldn't change desktop icons."
    }
    case .hidden: apply(k, target) {
      let r = TogglesShell.run("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", target ? "true" : "false"])
      _ = TogglesShell.run("/usr/bin/killall", ["Finder"])
      return r.status == 0 ? nil : "Couldn't change hidden files."
    }
    }
  }

  private func apply(_ k: TogglesKind, _ target: Bool, _ work: @escaping () -> String?) {
    busy.insert(k)
    DispatchQueue.global(qos: .userInitiated).async {
      let err = work()
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.busy.remove(k)
        if let err { self.note = err } else { self.states[k] = target }
        self.refresh()
      }
    }
  }

  private func setAwake(_ on: Bool) {
    if on {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
      p.arguments = ["-di"]
      p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.states[.awake] = false; self?.caffeinate = nil } }
      do { try p.run(); caffeinate = p; states[.awake] = true } catch { note = "Couldn't start caffeinate." }
    } else {
      caffeinate?.terminate(); caffeinate = nil; states[.awake] = false
    }
  }

  /// Called when the view goes away: Keep Awake stays on (it's a deliberate
  /// choice) and is reaped on app terminate / model deinit.
  func stopAll() { /* intentionally keeps caffeinate alive while Wow Widgets runs */ }
}

// MARK: - View

struct TogglesDockWidget: View {
  @StateObject private var model = TogglesDockModel()
  @AppStorage(TogglesKind.shownKey) private var shownRaw = ""

  var body: some View {
    let kinds = TogglesKind.shown(shownRaw)
    let spread = kinds.count == TogglesKind.allCases.count
    DockCard(width: .medium, title: "Toggles", symbol: "switch.2") {
      HStack(spacing: spread ? 0 : 12) {
        ForEach(kinds) { k in
          TogglesButton(kind: k, on: model.isOn(k), busy: model.busy.contains(k)) { model.toggle(k) }
          if spread && k != kinds.last { Spacer(minLength: 0) }
        }
        if !spread { Spacer(minLength: 0) }
      }
      .padding(.horizontal, 2)
    }
    .help(model.note ?? "")
    .contextMenu { Button("Choose toggles…") { SettingsWindow.show(.shortcuts) } }
    .onAppear { model.refresh() }
    .onDisappear { model.stopAll() }
  }
}

private struct TogglesButton: View {
  let kind: TogglesKind
  let on: Bool
  let busy: Bool
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    Button(action: action) {
      VStack(spacing: 3) {
        Image(systemName: on ? kind.symbolOn : kind.symbolOff)
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(on ? Color.black : DockPalette.textPrimary)
          .frame(width: 30, height: 30)
          .background(on ? DockPalette.accent : (hover ? DockPalette.controlHover : DockPalette.control))
          .clipShape(Circle())
          .opacity(busy ? 0.5 : 1)
        Text(kind.label).font(.system(size: 9, weight: .medium)).foregroundStyle(on ? DockPalette.textPrimary : DockPalette.textSecondary)
      }
      .frame(width: 38)
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .animation(.easeOut(duration: 0.2), value: on)
    .animation(.easeOut(duration: 0.15), value: hover)
    .help(kind.help)
    .accessibilityLabel(kind.label)
    .accessibilityValue(on ? "On" : "Off")
    .accessibilityAddTraits(.isButton)
  }
}
