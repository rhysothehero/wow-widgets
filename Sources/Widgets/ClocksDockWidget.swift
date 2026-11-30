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
  static let key = "wowwidgets.clocks.zones"
  static let maxClocks = 5

  /// A preset id ("london") or any time zone identifier ("Europe/Madrid").
  static func zone(id: String) -> ClocksZone? {
    if let preset = zones.first(where: { $0.id == id }) { return preset }
    guard TimeZone(identifier: id) != nil else { return nil }
    return ClocksZone(id: id, city: cityName(id), tzID: id)
  }

  static func cityName(_ tzID: String) -> String {
    (tzID.split(separator: "/").last.map(String.init) ?? tzID).replacingOccurrences(of: "_", with: " ")
  }

  /// The id to store for a time zone: the preset's if there is one, so a city can't be added twice.
  static func id(forTimeZone tzID: String) -> String { zones.first { $0.tzID == tzID }?.id ?? tzID }

  /// Time zones whose name matches `query`, leaving out ones already shown.
  static func search(_ query: String, excluding shown: [String], limit: Int = 40) -> [ClocksZone] {
    let q = query.trimmingCharacters(in: .whitespaces).lowercased()
    guard !q.isEmpty else { return [] }
    let all = zones.map(\.tzID) + TimeZone.knownTimeZoneIdentifiers
    var seen = Set(shown)
    var found: [ClocksZone] = []
    for tz in all {
      let id = id(forTimeZone: tz)
      guard let z = zone(id: id), !seen.contains(id),
            "\(z.city) \(z.tzID.replacingOccurrences(of: "_", with: " "))".lowercased().contains(q) else { continue }
      seen.insert(id)
      found.append(z)
      if found.count == limit { break }
    }
    return found
  }

  static func parseIDs(_ raw: String?) -> [String] {
    let ids = (raw ?? "").split(separator: ",").map(String.init).filter { zone(id: $0) != nil }
    return ids.isEmpty ? defaultIDs : Array(ids.prefix(maxClocks))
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
  @AppStorage(ClocksMath.key) private var raw = ""

  var body: some View {
    let ids = ClocksMath.parseIDs(raw)
    DockCard(width: ids.count <= 3 ? .large : .custom(52 + CGFloat(ids.count) * 80), title: "World clocks", symbol: "globe") {
      TimelineView(.periodic(from: Date(), by: 5)) { ctx in
        HStack(spacing: 8) {
          ForEach(ids, id: \.self) { id in
            if let z = ClocksMath.zone(id: id) {
              ClocksCell(zone: z, date: ctx.date) { SettingsWindow.show(.clocks) }
            }
          }
        }
      }
    }
    .contextMenu { Button("Choose clocks…") { SettingsWindow.show(.clocks) } }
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
    .help("Click to choose clocks")
    .accessibilityLabel("\(zone.city), \(ClocksMath.time(date, in: tz)), \(ClocksMath.offsetLabel(tz, vs: .current, at: date)). Click to choose clocks.")
  }
}
