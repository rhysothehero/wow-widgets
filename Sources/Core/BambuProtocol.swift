import Foundation

/// The few MQTT 3.1.1 packets needed to read a Bambu printer's status. QoS 0 only.
enum BambuMQTT {
  struct Packet: Equatable {
    let header: UInt8
    let body: Data
    var type: UInt8 { header >> 4 }
  }

  enum ParseError: Error { case malformed }

  /// A full status report is a few tens of KB; anything near this is not MQTT.
  static let maxBody = 1_048_576

  static func encodeLength(_ n: Int) -> Data {
    var n = n
    var out = Data()
    repeat {
      var byte = UInt8(n % 128)
      n /= 128
      if n > 0 { byte |= 0x80 }
      out.append(byte)
    } while n > 0
    return out
  }

  private static func string(_ s: String) -> Data {
    let bytes = Data(s.utf8)
    return Data([UInt8(bytes.count >> 8), UInt8(bytes.count & 0xFF)]) + bytes
  }

  private static func packet(_ header: UInt8, _ body: Data) -> Data {
    Data([header]) + encodeLength(body.count) + body
  }

  static func connect(clientID: String, username: String, password: String, keepAlive: UInt16) -> Data {
    var body = string("MQTT")
    body.append(contentsOf: [4, 0xC2, UInt8(keepAlive >> 8), UInt8(keepAlive & 0xFF)])   // level 4; user + password + clean session
    body += string(clientID) + string(username) + string(password)
    return packet(0x10, body)
  }

  static func subscribe(topic: String, packetID: UInt16) -> Data {
    var body = Data([UInt8(packetID >> 8), UInt8(packetID & 0xFF)])
    body += string(topic)
    body.append(0)
    return packet(0x82, body)
  }

  static func publish(topic: String, payload: Data) -> Data { packet(0x30, string(topic) + payload) }

  static let pingRequest = Data([0xC0, 0x00])

  /// Removes and returns the first complete packet in `buffer`; nil if more bytes are needed.
  static func next(from buffer: inout Data) throws -> Packet? {
    let bytes = [UInt8](buffer.prefix(5))
    guard bytes.count >= 2 else { return nil }
    var length = 0, shift = 0, index = 1
    while true {
      guard index < bytes.count else {
        if index > 4 { throw ParseError.malformed }
        return nil
      }
      let b = bytes[index]
      length |= Int(b & 0x7F) << shift
      index += 1
      if b & 0x80 == 0 { break }
      shift += 7
      if index > 4 { throw ParseError.malformed }
    }
    guard length <= maxBody else { throw ParseError.malformed }
    guard buffer.count >= index + length else { return nil }
    let body = Data(buffer.dropFirst(index).prefix(length))
    buffer = Data(buffer.dropFirst(index + length))
    return Packet(header: bytes[0], body: body)
  }

  /// The message payload of an incoming PUBLISH packet.
  static func publishPayload(_ p: Packet) -> Data? {
    let b = [UInt8](p.body.prefix(2))
    guard p.type == 3, b.count == 2 else { return nil }
    var skip = 2 + (Int(b[0]) << 8 | Int(b[1]))
    if p.header & 0x06 != 0 { skip += 2 }   // QoS > 0 carries a packet id
    guard p.body.count >= skip else { return nil }
    return Data(p.body.dropFirst(skip))
  }
}

/// What the card shows. P1 and A1 printers send only the fields that changed, so reports are merged into this.
struct BambuStatus: Equatable {
  var state: String?
  var percent: Int?
  var remainingMinutes: Int?
  var layer: Int?
  var totalLayers: Int?
  var jobName: String?
  var nozzle: Double?
  var bed: Double?

  /// Merges one report message. Returns false if it carried no print data.
  @discardableResult
  mutating func merge(_ payload: Data) -> Bool {
    guard let root = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
          let p = root["print"] as? [String: Any] else { return false }
    func number(_ key: String) -> Double? {
      let value: Double?
      if let n = p[key] as? NSNumber { value = n.doubleValue } else { value = (p[key] as? String).flatMap(Double.init) }
      guard let v = value, v.isFinite, abs(v) < 1_000_000 else { return nil }
      return v
    }
    if let s = p["gcode_state"] as? String { state = s.uppercased() }
    if let v = number("mc_percent") { percent = min(100, max(0, Int(v))) }
    if let v = number("mc_remaining_time") { remainingMinutes = max(0, Int(v)) }
    if let v = number("layer_num") { layer = Int(v) }
    if let v = number("total_layer_num") { totalLayers = Int(v) }
    if let s = p["subtask_name"] as? String { jobName = s }
    if let v = number("nozzle_temper") { nozzle = v }
    if let v = number("bed_temper") { bed = v }
    return true
  }

  var stateLabel: String {
    switch state {
    case "RUNNING": return "Printing"
    case "PREPARE": return "Preparing"
    case "SLICING": return "Slicing"
    case "PAUSE": return "Paused"
    case "FINISH": return "Finished"
    case "FAILED": return "Stopped"
    case "IDLE": return "Idle"
    case nil: return "Waiting"
    default: return state!.capitalized
    }
  }

  /// A job is on the printer, so progress is worth showing.
  var hasJob: Bool { ["RUNNING", "PREPARE", "SLICING", "PAUSE", "FINISH", "FAILED"].contains(state ?? "") }

  static func duration(_ minutes: Int) -> String {
    minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
  }

  /// "1h 5m left · 16:40" while printing, otherwise the state.
  func timeLine(now: Date, calendar: Calendar = .current) -> String {
    guard state == "RUNNING", let m = remainingMinutes, m > 0 else { return stateLabel }
    let end = calendar.dateComponents([.hour, .minute], from: now.addingTimeInterval(Double(m) * 60))
    return "\(Self.duration(m)) left · " + String(format: "%02d:%02d", end.hour ?? 0, end.minute ?? 0)
  }
}
