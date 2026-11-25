import SwiftUI

// MARK: - Pure logic

struct ClocksZone: Equatable {
  let id: String
  let city: String
  let tzID: String
  var timeZone: TimeZone { TimeZone(identifier: tzID) ?? .current }
}

enum ClocksMath {
  static let zones: [ClocksZone] = [
    ClocksZone(id: "london", city: "London", tzID: "Europe/London"),
    ClocksZone(id: "newyork", city: "New York", tzID: "America/New_York"),
    ClocksZone(id: "tokyo", city: "Tokyo", tzID: "Asia/Tokyo"),
    ClocksZone(id: "la", city: "Los Angeles", tzID: "America/Los_Angeles"),
    ClocksZone(id: "paris", city: "Paris", tzID: "Europe/Paris"),
    ClocksZone(id: "dubai", city: "Dubai", tzID: "Asia/Dubai"),
    ClocksZone(id: "mumbai", city: "Mumbai", tzID: "Asia/Kolkata"),
    ClocksZone(id: "singapore", city: "Singapore", tzID: "Asia/Singapore"),
    ClocksZone(id: "sydney", city: "Sydney", tzID: "Australia/Sydney"),
    ClocksZone(id: "saopaulo", city: "Sao Paulo", tzID: "America/Sao_Paulo"),
    ClocksZone(id: "cairo", city: "Cairo", tzID: "Africa/Cairo"),
    ClocksZone(id: "auckland", city: "Auckland", tzID: "Pacific/Auckland"),
  ]
  static let defaultIDs = ["london", "newyork", "tokyo"]

  static func zone(id: String) -> ClocksZone? { zones.first { $0.id == id } }

  /// Next zone id in the list after `id`.
  static func cycle(_ id: String) -> String {
    guard let i = zones.firstIndex(where: { $0.id == id }) else { return zones[0].id }
    return zones[(i + 1) % zones.count].id
  }

  static func parseIDs(_ raw: String?) -> [String] {
    let ids = (raw ?? "").split(separator: ",").map(String.init).filter { zone(id: $0) != nil }
    return ids.count == 3 ? ids : defaultIDs
  }

  static func time(_ date: Date, in tz: TimeZone) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    let c = cal.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
  }

  static func isDaytime(_ date: Date, in tz: TimeZone) -> Bool {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    let h = cal.component(.hour, from: date)
    return h >= 6 && h < 18
  }

  /// "+9h", "-5h", "+5:30", "same".
  static func offsetLabel(_ tz: TimeZone, vs local: TimeZone, at date: Date) -> String {
    let diff = tz.secondsFromGMT(for: date) - local.secondsFromGMT(for: date)
    if diff == 0 { return "same" }
    let sign = diff > 0 ? "+" : "-"
    let a = abs(diff)
    let h = a / 3600, m = (a % 3600) / 60
    return m == 0 ? "\(sign)\(h)h" : "\(sign)\(h):" + String(format: "%02d", m)
  }
}

// MARK: - View

struct ClocksDockWidget: View {
  @State private var ids: [String]
  private static let key = "wowwidgets.clocks.zones"

  init() {
    _ids = State(initialValue: ClocksMath.parseIDs(UserDefaults.standard.string(forKey: Self.key)))
  }

  var body: some View {
    DockCard(width: .large, title: "World clocks", symbol: "globe") {
      TimelineView(.periodic(from: Date(), by: 5)) { ctx in
        HStack(spacing: 8) {
          ForEach(Array(ids.enumerated()), id: \.offset) { idx, id in
            if let z = ClocksMath.zone(id: id) {
              ClocksCell(zone: z, date: ctx.date) { cycle(idx) }
            }
          }
        }
      }
    }
  }

  private func cycle(_ idx: Int) {
    var next = ids
    var candidate = ClocksMath.cycle(next[idx])
    // Skip zones already shown in another slot.
    var guardCount = 0
    while next.contains(candidate) && guardCount < ClocksMath.zones.count {
      candidate = ClocksMath.cycle(candidate); guardCount += 1
    }
    next[idx] = candidate
    withAnimation(.easeOut(duration: 0.2)) { ids = next }
    UserDefaults.standard.set(next.joined(separator: ","), forKey: Self.key)
  }
}

private struct ClocksCell: View {
  let zone: ClocksZone
  let date: Date
  let onTap: () -> Void
  @State private var hover = false

  var body: some View {
    let tz = zone.timeZone
    let day = ClocksMath.isDaytime(date, in: tz)
    Button(action: onTap) {
      VStack(alignment: .leading, spacing: 2) {
        Text(zone.city).font(DockFont.detail).foregroundStyle(DockPalette.textSecondary).lineLimit(1).truncationMode(.tail)
        Text(ClocksMath.time(date, in: tz)).font(DockFont.value(19)).monospacedDigit().foregroundStyle(DockPalette.textPrimary)
        HStack(spacing: 4) {
          Image(systemName: day ? "sun.max.fill" : "moon.fill")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(day ? WowColor.amber : DockPalette.textSecondary)
          Text(ClocksMath.offsetLabel(tz, vs: .current, at: date)).font(DockFont.detail).monospacedDigit().foregroundStyle(DockPalette.textTertiary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 2).padding(.horizontal, 6)
      .background(hover ? DockPalette.control : Color.clear)
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .help("Click to change city")
    .accessibilityLabel("\(zone.city), \(ClocksMath.time(date, in: tz)), \(ClocksMath.offsetLabel(tz, vs: .current, at: date)). Click to change city.")
  }
}
