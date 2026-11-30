import AppKit
import SwiftUI

// MARK: - Pure schedule logic

enum PomodoroPhase: String {
  case focus, shortBreak, longBreak

  var defaultMinutes: Int {
    switch self {
    case .focus: return 25
    case .shortBreak: return 5
    case .longBreak: return 15
    }
  }
  var minutesKey: String { "wowwidgets.pomodoro.minutes.\(rawValue)" }
  var duration: TimeInterval {
    let saved = UserDefaults.standard.integer(forKey: minutesKey)
    return TimeInterval(saved > 0 ? min(saved, 180) : defaultMinutes) * 60
  }
  var label: String {
    switch self {
    case .focus: return "Focus"
    case .shortBreak: return "Break"
    case .longBreak: return "Long break"
    }
  }
}

enum PomodoroSchedule {
  static let sessionsPerCycle = 4

  /// Given the phase that just ended and how many focus sessions are done in
  /// this cycle, the next phase and the updated completed count.
  static func next(after phase: PomodoroPhase, completed: Int) -> (phase: PomodoroPhase, completed: Int) {
    switch phase {
    case .focus:
      let c = completed + 1
      return (c >= sessionsPerCycle ? .longBreak : .shortBreak, c)
    case .shortBreak:
      return (.focus, completed)
    case .longBreak:
      return (.focus, 0)
    }
  }

  static func format(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds.rounded(.up)))
    return String(format: "%02d:%02d", s / 60, s % 60)
  }

  static func fraction(remaining: TimeInterval, phase: PomodoroPhase) -> Double {
    guard phase.duration > 0 else { return 0 }
    return min(1, max(0, 1 - remaining / phase.duration))
  }
}

// MARK: - Model

final class PomodoroDockModel: ObservableObject {
  @Published private(set) var phase: PomodoroPhase
  @Published private(set) var running: Bool
  @Published private(set) var completed: Int
  @Published private(set) var remaining: TimeInterval

  private var endDate: Date?
  private var knownDuration: TimeInterval = 0
  private var timer: Timer?
  private let defaults: UserDefaults
  private static let p = "wowwidgets.pomodoro."

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    let ph = PomodoroPhase(rawValue: defaults.string(forKey: Self.p + "phase") ?? "") ?? .focus
    phase = ph
    completed = min(PomodoroSchedule.sessionsPerCycle, max(0, defaults.integer(forKey: Self.p + "completed")))
    let storedEnd = defaults.object(forKey: Self.p + "end") as? Date
    let paused = defaults.object(forKey: Self.p + "paused") as? Double
    if let storedEnd {
      endDate = storedEnd
      running = true
      remaining = max(0, storedEnd.timeIntervalSinceNow)
    } else {
      running = false
      remaining = min(ph.duration, max(0, paused ?? ph.duration))
    }
    knownDuration = ph.duration
  }

  /// A length changed in Settings. An untouched timer takes the new length; a running one keeps its end time.
  func reloadDuration() {
    let new = phase.duration
    guard new != knownDuration else { return }
    let untouched = abs(remaining - knownDuration) < 0.5
    knownDuration = new
    guard !running else { return }
    remaining = untouched ? new : min(remaining, new)
    persist()
  }

  func appear() {
    if running { tick(); startTimer() }
  }
  func disappear() { stopTimer() }

  func toggle() { running ? pause() : start() }

  func start() {
    guard !running else { return }
    if remaining <= 0 { remaining = phase.duration }
    endDate = Date().addingTimeInterval(remaining)
    running = true
    persist()
    startTimer()
  }

  func pause() {
    guard running else { return }
    remaining = max(0, endDate?.timeIntervalSinceNow ?? remaining)
    endDate = nil
    running = false
    stopTimer()
    persist()
  }

  func reset() {
    stopTimer()
    endDate = nil
    running = false
    remaining = phase.duration
    persist()
  }

  /// Jump to the next phase, paused.
  func skip() {
    stopTimer()
    advance(chime: false, autoStart: false)
  }

  private func advance(chime: Bool, autoStart: Bool) {
    let n = PomodoroSchedule.next(after: phase, completed: completed)
    phase = n.phase
    knownDuration = n.phase.duration
    completed = n.completed
    remaining = n.phase.duration
    endDate = nil
    running = false
    if chime { NSSound(named: "Glass")?.play() }
    persist()
    if autoStart { start() }
  }

  private func tick() {
    guard let endDate else { return }
    let left = endDate.timeIntervalSinceNow
    if left <= 0 {
      stopTimer()
      advance(chime: true, autoStart: false)
    } else {
      remaining = left
    }
  }

  private func startTimer() {
    stopTimer()
    let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }
  private func stopTimer() { timer?.invalidate(); timer = nil }

  private func persist() {
    defaults.set(phase.rawValue, forKey: Self.p + "phase")
    defaults.set(completed, forKey: Self.p + "completed")
    if let endDate {
      defaults.set(endDate, forKey: Self.p + "end")
      defaults.removeObject(forKey: Self.p + "paused")
    } else {
      defaults.removeObject(forKey: Self.p + "end")
      defaults.set(remaining, forKey: Self.p + "paused")
    }
  }
}

// MARK: - View

struct PomodoroDockWidget: View {
  @StateObject private var model = PomodoroDockModel()

  private var tint: Color { model.phase == .focus ? DockPalette.accent : WowColor.green }

  var body: some View {
    DockCard(width: .medium, title: model.phase.label, symbol: model.phase == .focus ? "timer" : "cup.and.saucer.fill", tint: tint) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .center, spacing: 4) {
          Text(PomodoroSchedule.format(model.remaining))
            .font(DockFont.value(24))
            .monospacedDigit()
            .foregroundStyle(DockPalette.textPrimary)
            .frame(width: 76, alignment: .leading)
          Spacer(minLength: 0)
          DockIconButton(symbol: "arrow.counterclockwise", size: 22, help: "Reset") { model.reset() }
            .accessibilityLabel("Reset timer")
          DockIconButton(symbol: model.running ? "pause.fill" : "play.fill", size: 26, prominent: true, help: model.running ? "Pause" : "Start") { model.toggle() }
            .accessibilityLabel(model.running ? "Pause timer" : "Start timer")
          DockIconButton(symbol: "forward.end.fill", size: 22, help: "Skip to next") { model.skip() }
            .accessibilityLabel("Skip to next phase")
        }
        HStack(spacing: 8) {
          HStack(spacing: 4) {
            ForEach(0..<PomodoroSchedule.sessionsPerCycle, id: \.self) { i in
              Circle()
                .fill(i < model.completed ? tint : DockPalette.control)
                .frame(width: 6, height: 6)
            }
          }
          DockProgressBar(fraction: PomodoroSchedule.fraction(remaining: model.remaining, phase: model.phase), tint: tint)
        }
        .animation(.easeOut(duration: 0.2), value: model.completed)
      }
    }
    .contextMenu { Button("Timer lengths…") { SettingsWindow.show(.timers) } }
    .onDefaultsChange { model.reloadDuration() }
    .onAppear { model.appear() }
    .onDisappear { model.disappear() }
    .accessibilityElement(children: .contain)
  }
}
