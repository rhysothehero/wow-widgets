import SwiftUI

// MARK: - Pure logic

enum WaterMath {
  static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }
  static func fraction(count: Int, goal: Int) -> Double {
    guard goal > 0 else { return 0 }
    return min(1, max(0, Double(count) / Double(goal)))
  }
  static func clamp(_ n: Int) -> Int { min(99, max(0, n)) }
}

// MARK: - Model

final class WaterDockModel: ObservableObject {
  @Published private(set) var count: Int
  @Published private(set) var goal: Int
  private var day: String
  private let defaults: UserDefaults
  private let now: () -> Date
  private var timer: Timer?
  private static let p = "wowwidgets.water."

  init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
    self.defaults = defaults
    self.now = now
    let g = defaults.integer(forKey: Self.p + "goal")
    goal = g > 0 ? g : 8
    let today = WaterMath.dayKey(now())
    if defaults.string(forKey: Self.p + "day") == today {
      day = today
      count = WaterMath.clamp(defaults.integer(forKey: Self.p + "count"))
    } else {
      day = today
      count = 0
    }
  }

  func appear() {
    rollover()
    timer?.invalidate()
    let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.rollover() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }
  func disappear() { timer?.invalidate(); timer = nil }

  func add() { rollover(); count = WaterMath.clamp(count + 1); save() }
  func undo() { rollover(); count = WaterMath.clamp(count - 1); save() }

  static let goalKey = p + "goal"

  func reloadGoal() {
    let g = defaults.integer(forKey: Self.goalKey)
    if g > 0, g != goal { goal = min(30, g) }
  }

  func setGoal(_ g: Int) {
    goal = min(30, max(1, g))
    defaults.set(goal, forKey: Self.p + "goal")
  }

  private func rollover() {
    let today = WaterMath.dayKey(now())
    if today != day { day = today; count = 0; save() }
  }
  private func save() {
    defaults.set(day, forKey: Self.p + "day")
    defaults.set(count, forKey: Self.p + "count")
  }
}

// MARK: - View

struct WaterDockWidget: View {
  @StateObject private var model = WaterDockModel()
  private let blue = Color(red: 0.36, green: 0.68, blue: 1.0)

  var body: some View {
    DockCard(width: .medium, title: "Water", symbol: "drop.fill", tint: blue) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .center, spacing: 6) {
          HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text("\(model.count)").font(DockFont.value(28)).monospacedDigit().foregroundStyle(DockPalette.textPrimary)
            Text("/\(model.goal)").font(DockFont.body).monospacedDigit().foregroundStyle(DockPalette.textTertiary)
          }
          .contentShape(Rectangle())
          .contextMenu {
            ForEach([6, 8, 10, 12], id: \.self) { g in Button("Goal: \(g) glasses") { model.setGoal(g) } }
          }
          Spacer(minLength: 0)
          DockIconButton(symbol: "minus", size: 24, help: "Undo a glass") { model.undo() }
            .accessibilityLabel("Remove a glass")
          DockIconButton(symbol: "plus", size: 28, prominent: true, help: "Log a glass") { model.add() }
            .accessibilityLabel("Log a glass of water")
        }
        DockProgressBar(fraction: WaterMath.fraction(count: model.count, goal: model.goal), tint: blue)
      }
      .animation(.easeOut(duration: 0.2), value: model.count)
    }
    .onDefaultsChange { model.reloadGoal() }
    .onAppear { model.appear() }
    .onDisappear { model.disappear() }
    .accessibilityElement(children: .contain)
    .accessibilityValue("\(model.count) of \(model.goal) glasses")
  }
}
