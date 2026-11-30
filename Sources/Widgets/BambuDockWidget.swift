import AppKit
import SwiftUI

// MARK: - Model

final class BambuDockModel: ObservableObject {
  enum Phase: Equatable {
    case unconfigured, connecting, live
    case offline(BambuFailure)
  }

  @Published private(set) var phase = Phase.unconfigured
  @Published private(set) var status = BambuStatus()
  private var connection: BambuConnection?
  private var retry: DispatchWorkItem?
  private var attempts = 0
  /// Bumped on every connect/disconnect so late events from an old connection are ignored.
  private var generation = 0

  func appear() {
    guard !DockCoordinator.isRunningUnitTests else { return }
    reload()
  }

  func disappear() { disconnect() }

  /// Re-reads the settings and starts again.
  func reload() {
    disconnect()
    attempts = 0
    status = BambuStatus()
    connect()
  }

  private func disconnect() {
    generation += 1
    retry?.cancel(); retry = nil
    connection?.stop(); connection = nil
  }

  private func connect() {
    disconnect()
    guard let settings = BambuConfigStore.load(), settings.isValid else { phase = .unconfigured; return }
    if attempts == 0 { phase = .connecting }
    let current = generation
    let c = BambuConnection(settings: settings) { [weak self] event in
      guard let self, self.generation == current else { return }
      self.handle(event)
    }
    connection = c
    c.start()
  }

  private func handle(_ event: BambuConnection.Event) {
    switch event {
    case .connected(let fingerprint):
      attempts = 0
      phase = .live
      if var s = BambuConfigStore.load(), s.certificateSHA256 == nil {
        s.certificateSHA256 = fingerprint
        do { try BambuConfigStore.save(s) } catch { AppLog.log("bambu: could not save certificate: \(error)") }
      }
    case .report(let payload):
      var next = status
      if next.merge(payload), next != status { status = next }
    case .failed(let failure):
      if phase != .offline(failure) { AppLog.log("bambu: \(failure.message)") }
      phase = .offline(failure)
      guard !failure.needsSetup else { return }
      attempts += 1
      let item = DispatchWorkItem { [weak self] in self?.connect() }
      retry = item
      DispatchQueue.main.asyncAfter(deadline: .now() + min(60, 5 * Double(attempts)), execute: item)
    }
  }
}

// MARK: - View

struct BambuDockWidget: View {
  @StateObject private var model = BambuDockModel()

  var body: some View {
    DockCard(width: .medium, title: "3D printer", symbol: "printer.fill", tint: tint) {
      content
    }
    .contextMenu {
      Button("Printer setup…") { openSetup() }
      Button("Reconnect") { model.reload() }
    }
    .onReceive(NotificationCenter.default.publisher(for: BambuSetupForm.changed)) { _ in model.reload() }
    .onAppear { model.appear() }
    .onDisappear { model.disappear() }
    .accessibilityElement(children: .contain)
  }

  @ViewBuilder
  private var content: some View {
    switch model.phase {
    case .unconfigured:
      message("Connect your Bambu printer.", button: "Set up") { openSetup() }
    case .connecting:
      note("Connecting…")
    case .offline(let failure):
      message(failure.message, button: failure.needsSetup ? "Set up" : "Retry") {
        failure.needsSetup ? openSetup() : model.reload()
      }
    case .live:
      if model.status.hasJob { job } else { idle }
    }
  }

  private var job: some View {
    let s = model.status
    let percent = s.percent ?? 0
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Text("\(percent)%").font(DockFont.value(22)).monospacedDigit().foregroundStyle(DockPalette.textPrimary).fixedSize()
        VStack(alignment: .leading, spacing: 1) {
          Text(s.jobName.flatMap { $0.isEmpty ? nil : $0 } ?? "Print job")
            .font(DockFont.body).foregroundStyle(DockPalette.textPrimary).lineLimit(1).truncationMode(.middle)
          TimelineView(.periodic(from: Date(), by: 30)) { ctx in
            Text(s.timeLine(now: ctx.date)).font(DockFont.detail).monospacedDigit().foregroundStyle(DockPalette.textSecondary).lineLimit(1)
          }
        }
      }
      DockProgressBar(fraction: Double(percent) / 100, tint: tint)
      Text(detail).font(DockFont.detail).monospacedDigit().foregroundStyle(DockPalette.textTertiary).lineLimit(1)
    }
    .help(s.jobName ?? "")
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(s.stateLabel), \(percent) percent. \(s.timeLine(now: Date())). \(detail)")
  }

  private var idle: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(model.status.stateLabel).font(DockFont.value(22)).foregroundStyle(DockPalette.textPrimary)
      Text(temperatures).font(DockFont.detail).monospacedDigit().foregroundStyle(DockPalette.textSecondary)
    }
  }

  private var detail: String {
    var parts: [String] = []
    if let l = model.status.layer, let t = model.status.totalLayers, t > 0 { parts.append("Layer \(l)/\(t)") }
    if !temperatures.isEmpty { parts.append(temperatures) }
    return parts.joined(separator: " · ")
  }

  private var temperatures: String {
    guard let n = model.status.nozzle, let b = model.status.bed else { return "" }
    return "\(Int(n.rounded()))° / \(Int(b.rounded()))°"
  }

  private var tint: Color {
    guard model.phase == .live else { return DockPalette.textSecondary }
    switch model.status.state {
    case "PAUSE": return WowColor.amber
    case "FINISH": return WowColor.green
    case "FAILED": return WowColor.red
    default: return DockPalette.accent
    }
  }

  private func note(_ text: String) -> some View {
    Text(text).font(DockFont.detail).foregroundStyle(DockPalette.textSecondary).fixedSize(horizontal: false, vertical: true)
  }

  private func message(_ text: String, button: String, action: @escaping () -> Void) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      note(text)
      Spacer(minLength: 0)
      DockChip(text: button, selected: true, action: action)
    }
  }

  private func openSetup() { SettingsWindow.show(.printer) }
}

// MARK: - Setup (a tab in Settings)

struct BambuSetupForm: View {
  @State private var host: String
  @State private var serial: String
  @State private var code: String
  @State private var error = ""
  @State private var saved = false

  static let changed = Notification.Name("wowwidgets.bambu.changed")

  init() {
    let s = BambuConfigStore.load()
    _host = State(initialValue: s?.host ?? "")
    _serial = State(initialValue: s?.serial ?? "")
    _code = State(initialValue: s?.accessCode ?? "")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Form {
        TextField("IP address", text: $host)
        TextField("Serial number", text: $serial)
        SecureField("Access code", text: $code)
      }
      Text("The IP address and access code are on the printer's screen, in its network settings.")
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Button("Import serial and code from Bambu Studio") {
        if let found = BambuStudioImport.read() {
          serial = found.serial; code = found.accessCode; error = ""
        } else {
          error = "No saved printer found in Bambu Studio."
        }
      }
      if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
      HStack {
        Button("Forget printer") {
          BambuConfigStore.forget()
          host = ""; serial = ""; code = ""; error = ""; saved = false
          NotificationCenter.default.post(name: Self.changed, object: nil)
        }
        Spacer()
        if saved { Text("Saved. Check the printer card.").font(.caption).foregroundStyle(.secondary) }
        Button("Save") { save() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(maxWidth: 400)
  }

  private func save() {
    // Saving drops the remembered certificate, so this is also how a changed printer is trusted again.
    let s = BambuSettings(host: host.trimmingCharacters(in: .whitespacesAndNewlines),
                          serial: serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                          accessCode: code.trimmingCharacters(in: .whitespacesAndNewlines))
    guard s.isValid else { error = "Fill in all three fields."; return }
    do {
      try BambuConfigStore.save(s)
      error = ""; saved = true
      NotificationCenter.default.post(name: Self.changed, object: nil)
    } catch { self.error = "Could not save: \(error.localizedDescription)" }
  }
}
