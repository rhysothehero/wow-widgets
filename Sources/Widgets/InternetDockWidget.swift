import CoreWLAN
import Darwin
import Network
import SwiftUI

// MARK: - Pure logic

/// Pure maths + formatting for the Internet card (unit-tested, no I/O).
enum InternetMath {
  /// Interfaces whose counters count as "the internet". Physical `en*` (Wi-Fi/Ethernet/dongles) and cellular `pdp_ip*`;
  /// tunnels (`utun`), AirDrop (`awdl`/`llw`), bridges and loopback are skipped so VPN traffic isn't double-counted.
  static func countsInterface(_ name: String) -> Bool {
    if name.hasPrefix("pdp_ip") { return true }
    guard name.hasPrefix("en") else { return false }
    return name.dropFirst(2).allSatisfy { $0.isNumber } && name.count > 2
  }

  /// Bytes since the previous sample for one 32-bit `if_data` counter. Wrap-safe (modular subtraction).
  static func counterDelta(prev: UInt32, cur: UInt32) -> UInt64 { UInt64(cur &- prev) }

  /// Bits per second from a byte delta over `seconds`. Zero / negative interval -> 0.
  static func bitsPerSecond(bytes: UInt64, seconds: Double) -> Double {
    guard seconds > 0 else { return 0 }
    return Double(bytes) * 8 / seconds
  }

  static func mbps(fromBitsPerSecond bps: Double) -> Double { max(0, bps) / 1_000_000 }

  /// Sustained Mbps for a transfer: bytes moved after the first chunk over the time since the first chunk arrived
  /// (so connection setup and time-to-first-byte don't drag the number down). Falls back to all bytes if nothing
  /// follows the first chunk. Non-positive time -> 0.
  static func sustainedMbps(totalBytes: Int64, firstChunkBytes: Int64, seconds: Double) -> Double {
    guard seconds > 0.001, totalBytes > 0 else { return 0 }
    let counted = totalBytes > firstChunkBytes ? totalBytes - firstChunkBytes : totalBytes
    return Double(counted) * 8 / seconds / 1_000_000
  }

  /// Width-stable Mbps text: "0.0", "9.9", "12", "412", "1234".
  static func formatMbps(_ v: Double) -> String {
    let x = max(0, v)
    return x < 10 ? String(format: "%.1f", x) : String(format: "%.0f", x)
  }

  /// Link rate, compact: "866M", "1.2G".
  static func formatLinkRate(_ mbps: Double) -> String {
    mbps >= 1000 ? String(format: "%.1fG", mbps / 1000) : String(format: "%.0fM", max(0, mbps))
  }

  /// Latency text: "23 ms" / "—" when there is no reading.
  static func formatLatency(_ ms: Double?) -> String {
    guard let ms else { return "—" }
    return ms < 1 ? "<1 ms" : "\(Int(ms.rounded())) ms"
  }

  /// "just now", "42s ago", "2m ago", "3h ago", "5d ago".
  static func agoText(seconds: Double) -> String {
    let s = max(0, Int(seconds))
    if s < 10 { return "just now" }
    if s < 60 { return "\(s)s ago" }
    if s < 3600 { return "\(s / 60)m ago" }
    if s < 86_400 { return "\(s / 3600)h ago" }
    return "\(s / 86_400)d ago"
  }

  /// "↓ 412 Mbps  ↑ 38 Mbps".
  static func resultText(down: Double, up: Double) -> String {
    "↓ \(formatMbps(down)) Mbps  ↑ \(formatMbps(up)) Mbps"
  }

  /// RSSI (dBm) -> 0...4 bars. 0 / positive (no reading) -> 0.
  static func signalBars(rssi: Int) -> Int {
    guard rssi < 0 else { return 0 }
    switch rssi {
    case (-55)...: return 4
    case (-65)...: return 3
    case (-75)...: return 2
    case (-85)...: return 1
    default: return 0
    }
  }
}

enum InternetLatencyLevel: Equatable {
  case good, fair, poor, offline
  /// green < 80 ms, amber < 200 ms, red worse; nil (failed probe) = offline.
  static func level(ms: Double?) -> InternetLatencyLevel {
    guard let ms else { return .offline }
    if ms < 80 { return .good }
    if ms < 200 { return .fair }
    return .poor
  }
  var color: Color {
    switch self {
    case .good: return Color(red: 0x38 / 255, green: 0xC4 / 255, blue: 0x98 / 255)
    case .fair: return Color(red: 1.0, green: 0.72, blue: 0.20)
    case .poor, .offline: return Color(red: 1.0, green: 0.35, blue: 0.37)
    }
  }
  var label: String {
    switch self {
    case .good: return "good"
    case .fair: return "fair"
    case .poor: return "poor"
    case .offline: return "offline"
    }
  }
}

enum InternetSparkline {
  static let capacity = 60

  /// Shared vertical scale for both series: the larger peak, floored so an idle line doesn't amplify noise.
  static func ceiling(_ a: [Double], _ b: [Double], floor: Double = 1) -> Double {
    max(floor, max(a.max() ?? 0, b.max() ?? 0))
  }

  /// Maps samples (oldest first) to points in `size`: newest pinned to the right edge, history growing leftwards,
  /// y inverted so bigger = higher. Values clamp to the ceiling.
  static func points(_ values: [Double], capacity: Int = capacity, ceiling: Double, size: CGSize) -> [CGPoint] {
    guard capacity > 1, ceiling > 0 else { return [] }
    let vals = values.suffix(capacity)
    let offset = capacity - vals.count
    return vals.enumerated().map { i, v in
      let x = size.width * CGFloat(offset + i) / CGFloat(capacity - 1)
      let y = size.height * (1 - CGFloat(min(1, max(0, v / ceiling))))
      return CGPoint(x: x, y: y)
    }
  }
}

/// Persisted last speed-test result (UserDefaults, keys prefixed "wowwidgets.internet.").
struct InternetSpeedResult: Equatable {
  var down: Double
  var up: Double
  var at: Date

  static let downKey = "wowwidgets.internet.lastDownMbps"
  static let upKey = "wowwidgets.internet.lastUpMbps"
  static let atKey = "wowwidgets.internet.lastAt"

  static func load(_ d: UserDefaults = .standard) -> InternetSpeedResult? {
    let at = d.double(forKey: atKey)
    guard at > 0, d.object(forKey: downKey) != nil, d.object(forKey: upKey) != nil else { return nil }
    return InternetSpeedResult(down: d.double(forKey: downKey), up: d.double(forKey: upKey), at: Date(timeIntervalSince1970: at))
  }
  func save(_ d: UserDefaults = .standard) {
    d.set(down, forKey: Self.downKey); d.set(up, forKey: Self.upKey); d.set(at.timeIntervalSince1970, forKey: Self.atKey)
  }
}

// MARK: - Counters

private enum InternetCounters {
  /// Per-interface 32-bit rx/tx byte counters for counted, up, non-loopback interfaces.
  static func read() -> [String: (rx: UInt32, tx: UInt32)] {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0, let first = head else { return [:] }
    defer { freeifaddrs(head) }
    var out: [String: (rx: UInt32, tx: UInt32)] = [:]
    var p: UnsafeMutablePointer<ifaddrs>? = first
    while let cur = p {
      let a = cur.pointee
      let name = String(cString: a.ifa_name)
      if let addr = a.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
         (a.ifa_flags & UInt32(IFF_LOOPBACK)) == 0, (a.ifa_flags & UInt32(IFF_UP)) != 0,
         InternetMath.countsInterface(name), let d = a.ifa_data {
        let data = d.assumingMemoryBound(to: if_data.self).pointee
        out[name] = (UInt32(truncatingIfNeeded: data.ifi_ibytes), UInt32(truncatingIfNeeded: data.ifi_obytes))
      }
      p = a.ifa_next
    }
    return out
  }
}

// MARK: - Latency probe

/// One tiny HTTPS request at a time; reports time-to-first-byte in ms (nil = failed).
final class InternetLatencyProbe: NSObject, URLSessionDataDelegate {
  static let url = URL(string: "https://www.cloudflare.com/cdn-cgi/trace")!
  private let dq = DispatchQueue(label: "wowwidgets.internet.probe")
  private let queue = OperationQueue()
  private var session: URLSession!
  private var startedAt: Date?
  private var ttfb: Double?
  private var inFlight = false
  private var done: ((Double?) -> Void)?

  override init() {
    super.init()
    queue.maxConcurrentOperationCount = 1
    queue.underlyingQueue = dq
    let cfg = URLSessionConfiguration.ephemeral
    cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    cfg.urlCache = nil
    cfg.timeoutIntervalForRequest = 5
    cfg.timeoutIntervalForResource = 6
    cfg.waitsForConnectivity = false
    session = URLSession(configuration: cfg, delegate: self, delegateQueue: queue)
  }

  /// No-op if a probe is already in flight.
  func run(_ completion: @escaping (Double?) -> Void) {
    queue.addOperation { [self] in
      guard !inFlight else { return }
      inFlight = true; ttfb = nil; done = completion
      var req = URLRequest(url: Self.url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
      req.httpMethod = "GET"
      startedAt = Date()
      session.dataTask(with: req).resume()
    }
  }

  func cancel() {
    session.invalidateAndCancel()
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                  completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    if let s = startedAt { ttfb = Date().timeIntervalSince(s) * 1000 }
    completionHandler(.allow) // let the ~300 B body finish so the connection stays warm for the next probe
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard inFlight else { return }
    inFlight = false
    let cb = done; done = nil
    cb?(error == nil ? ttfb : nil)
  }
}

// MARK: - Speed test

/// Download (25 MB) then upload (8 MB), each hard-capped at 12 s. All state lives on one serial queue.
/// Never started automatically; `cancel()` stops cleanly and silences every callback.
final class InternetSpeedTester: NSObject, URLSessionDataDelegate {
  enum Phase { case download, upload }
  static let downURL = URL(string: "https://speed.cloudflare.com/__down?bytes=25000000")!
  static let upURL = URL(string: "https://speed.cloudflare.com/__up")!
  static let downBytes: Int64 = 25_000_000
  static let upBytes = 8_000_000
  static let capSeconds: Double = 12

  /// (phase, live Mbps, overall fraction 0...1) — called on the tester's queue.
  var onProgress: ((Phase, Double, Double) -> Void)?
  /// (down, up) Mbps, or nil on failure — called on the tester's queue, at most once.
  var onDone: (((down: Double, up: Double)?) -> Void)?

  private let dq = DispatchQueue(label: "wowwidgets.internet.speed")
  private let queue = OperationQueue()
  private var session: URLSession!
  private var cancelled = false
  private var finished = false
  private var phase = Phase.download
  private var task: URLSessionTask?
  private var capItem: DispatchWorkItem?
  private var capHit = false
  private var taskStart = Date()
  private var firstAt: Date?
  private var firstChunk: Int64 = 0
  private var bytes: Int64 = 0
  private var downMbps = 0.0

  override init() {
    super.init()
    queue.maxConcurrentOperationCount = 1
    queue.underlyingQueue = dq
    let cfg = URLSessionConfiguration.ephemeral
    cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    cfg.urlCache = nil
    cfg.timeoutIntervalForRequest = 15
    cfg.timeoutIntervalForResource = 40
    session = URLSession(configuration: cfg, delegate: self, delegateQueue: queue)
  }

  func start() { queue.addOperation { [self] in beginDownload() } }

  func cancel() {
    queue.addOperation { [self] in
      cancelled = true; capItem?.cancel(); task?.cancel()
      onProgress = nil; onDone = nil
      session.invalidateAndCancel()
    }
  }

  private func arm(_ t: URLSessionTask) {
    task = t; capHit = false; taskStart = Date(); firstAt = nil; firstChunk = 0; bytes = 0
    capItem?.cancel()
    let item = DispatchWorkItem { [weak self, weak t] in
      guard let self, let t, !self.cancelled else { return }
      self.capHit = true; t.cancel()
    }
    capItem = item
    dq.asyncAfter(deadline: .now() + Self.capSeconds, execute: item)
    t.resume()
  }

  private func beginDownload() {
    guard !cancelled else { return }
    phase = .download
    var req = URLRequest(url: Self.downURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
    req.httpMethod = "GET"
    arm(session.dataTask(with: req))
  }

  private func beginUpload() {
    guard !cancelled else { return }
    phase = .upload
    var req = URLRequest(url: Self.upURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
    req.httpMethod = "POST"
    req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    arm(session.uploadTask(with: req, from: Data(count: Self.upBytes)))
  }

  private func finish(_ r: (down: Double, up: Double)?) {
    guard !finished else { return }
    finished = true; capItem?.cancel()
    let cb = onDone; onDone = nil; onProgress = nil
    cb?(r)
    session.finishTasksAndInvalidate()
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard !cancelled, phase == .download else { return }
    let now = Date()
    if firstAt == nil { firstAt = now; firstChunk = Int64(data.count) }
    bytes += Int64(data.count)
    let live = InternetMath.sustainedMbps(totalBytes: bytes, firstChunkBytes: firstChunk, seconds: now.timeIntervalSince(firstAt ?? now))
    onProgress?(.download, live, 0.5 * min(1, Double(bytes) / Double(Self.downBytes)))
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                  totalBytesExpectedToSend: Int64) {
    guard !cancelled, phase == .upload else { return }
    bytes = totalBytesSent
    let secs = Date().timeIntervalSince(taskStart)
    onProgress?(.upload, InternetMath.sustainedMbps(totalBytes: totalBytesSent, firstChunkBytes: 0, seconds: secs),
                0.5 + 0.5 * min(1, Double(totalBytesSent) / Double(Self.upBytes)))
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard !cancelled, !finished else { return }
    let capOK = capHit && bytes > 0
    if error != nil && !capOK { finish(nil); return }
    switch phase {
    case .download:
      let secs = Date().timeIntervalSince(firstAt ?? taskStart)
      let m = InternetMath.sustainedMbps(totalBytes: bytes, firstChunkBytes: firstChunk, seconds: secs)
      guard m > 0 else { finish(nil); return }
      downMbps = m
      beginUpload()
    case .upload:
      let secs = Date().timeIntervalSince(taskStart)
      let sent = capHit ? bytes : Int64(Self.upBytes)
      let m = InternetMath.sustainedMbps(totalBytes: sent, firstChunkBytes: 0, seconds: secs)
      guard m > 0 else { finish(nil); return }
      finish((downMbps, m))
    }
  }
}

// MARK: - Model

enum InternetLinkKind: Equatable { case wifi, ethernet, other, offline }

@MainActor
final class InternetDockModel: ObservableObject {
  enum TestState: Equatable {
    case idle
    case running(download: Bool, mbps: Double, fraction: Double)
    case failed
  }

  @Published private(set) var downMbps: Double = 0
  @Published private(set) var upMbps: Double = 0
  @Published private(set) var downHistory: [Double] = []
  @Published private(set) var upHistory: [Double] = []
  @Published private(set) var latencyMs: Double?
  @Published private(set) var latencyKnown = false
  @Published private(set) var kind: InternetLinkKind = .other
  @Published private(set) var rssi: Int = 0
  @Published private(set) var linkRate: Double = 0
  @Published private(set) var test: TestState = .idle
  @Published private(set) var last: InternetSpeedResult?
  @Published private(set) var now = Date()

  private let defaults: UserDefaults
  private var timer: Timer?
  private var tickCount = 0
  private var prev: [String: (rx: UInt32, tx: UInt32)]?
  private var prevAt = Date()
  private var monitor: NWPathMonitor?
  private var pathKind: InternetLinkKind = .other
  private let probe = InternetLatencyProbe()
  private var tester: InternetSpeedTester?
  private var lastProgressAt = Date.distantPast

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    self.last = InternetSpeedResult.load(defaults)
  }

  func start() {
    guard timer == nil else { return }
    prev = InternetCounters.read(); prevAt = Date()
    tickCount = 0
    startPathMonitor()
    refreshLink()
    runProbe()
    let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func stop() {
    timer?.invalidate(); timer = nil; prev = nil
    monitor?.cancel(); monitor = nil
    probe.cancel()
    cancelTest()
  }

  deinit { timer?.invalidate() }

  private func tick() {
    let at = Date()
    now = at
    tickCount += 1
    let cur = InternetCounters.read()
    if let p = prev {
      let dt = at.timeIntervalSince(prevAt)
      var rx: UInt64 = 0, tx: UInt64 = 0
      for (name, c) in cur {
        guard let o = p[name] else { continue }
        rx &+= InternetMath.counterDelta(prev: o.rx, cur: c.rx)
        tx &+= InternetMath.counterDelta(prev: o.tx, cur: c.tx)
      }
      downMbps = InternetMath.mbps(fromBitsPerSecond: InternetMath.bitsPerSecond(bytes: rx, seconds: dt))
      upMbps = InternetMath.mbps(fromBitsPerSecond: InternetMath.bitsPerSecond(bytes: tx, seconds: dt))
      downHistory.append(downMbps); upHistory.append(upMbps)
      if downHistory.count > InternetSparkline.capacity { downHistory.removeFirst(downHistory.count - InternetSparkline.capacity) }
      if upHistory.count > InternetSparkline.capacity { upHistory.removeFirst(upHistory.count - InternetSparkline.capacity) }
    }
    prev = cur; prevAt = at
    if tickCount % 5 == 0 { refreshLink() }
    if tickCount % 10 == 0, !isRunning { runProbe() }
  }

  // MARK: link

  private func startPathMonitor() {
    let m = NWPathMonitor()
    m.pathUpdateHandler = { [weak self] path in
      let k: InternetLinkKind
      if path.status != .satisfied { k = .offline }
      else if path.usesInterfaceType(.wifi) { k = .wifi }
      else if path.usesInterfaceType(.wiredEthernet) { k = .ethernet }
      else { k = .other }
      Task { @MainActor in self?.pathKind = k; self?.refreshLink() }
    }
    m.start(queue: DispatchQueue(label: "wowwidgets.internet.path"))
    monitor = m
  }

  private func refreshLink() {
    var k = pathKind
    var r = 0
    var rate = 0.0
    if let iface = CWWiFiClient.shared().interface() {
      let v = iface.rssiValue()
      if v < 0 {
        r = v; rate = iface.transmitRate()
        // Associated to Wi-Fi: call it Wi-Fi unless the system routes over Ethernet.
        if k != .ethernet && k != .offline { k = .wifi }
      }
    }
    kind = k; rssi = r; linkRate = rate
  }

  // MARK: latency

  private func runProbe() {
    probe.run { [weak self] ms in
      Task { @MainActor in
        guard let self, self.timer != nil else { return }
        self.latencyMs = ms; self.latencyKnown = true
      }
    }
  }

  // MARK: speed test

  var isRunning: Bool { if case .running = test { return true } else { return false } }

  func toggleTest() { isRunning ? cancelTest() : startTest() }

  func startTest() {
    guard !isRunning else { return }
    let t = InternetSpeedTester()
    t.onProgress = { [weak self] phase, mbps, frac in
      Task { @MainActor in self?.progress(phase == .download, mbps, frac) }
    }
    t.onDone = { [weak self] r in
      Task { @MainActor in self?.finishTest(r) }
    }
    tester = t
    lastProgressAt = .distantPast
    test = .running(download: true, mbps: 0, fraction: 0)
    t.start()
  }

  func cancelTest() {
    tester?.cancel(); tester = nil
    if isRunning { test = .idle }
  }

  private func progress(_ download: Bool, _ mbps: Double, _ frac: Double) {
    guard tester != nil, isRunning else { return }
    let t = Date()
    guard t.timeIntervalSince(lastProgressAt) > 0.15 else { return }
    lastProgressAt = t
    test = .running(download: download, mbps: mbps, fraction: frac)
  }

  private func finishTest(_ r: (down: Double, up: Double)?) {
    guard tester != nil else { return }
    tester = nil
    if let r {
      let res = InternetSpeedResult(down: r.down, up: r.up, at: Date())
      res.save(defaults); last = res; test = .idle
    } else {
      test = .failed
    }
  }
}

// MARK: - View

private struct InternetSparklineShape: Shape {
  var values: [Double]
  var ceiling: Double
  var closed = false
  func path(in rect: CGRect) -> Path {
    let pts = InternetSparkline.points(values, ceiling: ceiling, size: rect.size)
    var p = Path()
    guard let f = pts.first else { return p }
    p.move(to: CGPoint(x: f.x + rect.minX, y: f.y + rect.minY))
    for pt in pts.dropFirst() { p.addLine(to: CGPoint(x: pt.x + rect.minX, y: pt.y + rect.minY)) }
    if closed, let l = pts.last {
      p.addLine(to: CGPoint(x: l.x + rect.minX, y: rect.maxY))
      p.addLine(to: CGPoint(x: f.x + rect.minX, y: rect.maxY))
      p.closeSubpath()
    }
    return p
  }
}

private struct InternetSignalBars: View {
  let bars: Int
  var body: some View {
    HStack(alignment: .bottom, spacing: 1.5) {
      ForEach(0..<4, id: \.self) { i in
        RoundedRectangle(cornerRadius: 0.5)
          .fill(i < bars ? DockPalette.textPrimary : DockPalette.textTertiary.opacity(0.6))
          .frame(width: 2.5, height: CGFloat(3 + i * 2))
      }
    }
    .frame(height: 9)
  }
}

struct InternetDockWidget: View {
  @StateObject private var model = InternetDockModel()
  @State private var hoverGraph = false

  var body: some View {
    DockCard(width: .large) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 10) {
          rates.frame(width: 96, alignment: .leading)
          graph
        }
        .frame(height: 46)
        Spacer(minLength: 0)
        bottomRow.frame(height: 20)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .onAppear { model.start() }
    .onDisappear { model.stop() }
  }

  // MARK: rates

  private var rates: some View {
    VStack(alignment: .leading, spacing: 1) {
      rateRow("arrow.down", model.downMbps, tint: DockPalette.accent)
      rateRow("arrow.up", model.upMbps, tint: DockPalette.textSecondary)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Download \(InternetMath.formatMbps(model.downMbps)) megabits per second, upload \(InternetMath.formatMbps(model.upMbps))")
  }

  private func rateRow(_ symbol: String, _ v: Double, tint: Color) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 3) {
      Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(tint).frame(width: 10)
      Text(InternetMath.formatMbps(v))
        .font(DockFont.value(18)).monospacedDigit().foregroundStyle(DockPalette.textPrimary)
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(width: 48, alignment: .trailing)
      Text("Mbps").font(DockFont.caption).foregroundStyle(DockPalette.textTertiary)
    }
  }

  // MARK: graph

  private var graph: some View {
    let ceil = InternetSparkline.ceiling(model.downHistory, model.upHistory) * 1.15 // headroom so a steady peak isn't clipped at the top edge
    return VStack(alignment: .leading, spacing: 3) {
      caption.frame(height: 11)
      ZStack {
        InternetSparklineShape(values: model.downHistory, ceiling: ceil, closed: true)
          .fill(LinearGradient(colors: [DockPalette.accent.opacity(0.28), DockPalette.accent.opacity(0)], startPoint: .top, endPoint: .bottom))
        InternetSparklineShape(values: model.downHistory, ceiling: ceil)
          .stroke(DockPalette.accent, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        InternetSparklineShape(values: model.upHistory, ceiling: ceil)
          .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
      }
      .padding(.vertical, 1)
      .frame(height: 32)
      .overlay(alignment: .bottom) { Rectangle().fill(DockPalette.hairline).frame(height: 1) }
    }
    .frame(maxWidth: .infinity)
    .contentShape(Rectangle())
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hoverGraph = h } }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Throughput over the last minute")
  }

  @ViewBuilder private var caption: some View {
    Group {
      if hoverGraph, !model.downHistory.isEmpty {
        Text("60s peak  ↓ \(InternetMath.formatMbps(model.downHistory.max() ?? 0))  ↑ \(InternetMath.formatMbps(model.upHistory.max() ?? 0))")
          .foregroundStyle(DockPalette.textSecondary)
      } else if model.test == .failed {
        Text("Test failed — check connection").foregroundStyle(InternetLatencyLevel.fair.color)
      } else if let l = model.last {
        Text("\(InternetMath.resultText(down: l.down, up: l.up)) · \(InternetMath.agoText(seconds: model.now.timeIntervalSince(l.at)))")
          .foregroundStyle(DockPalette.textTertiary)
          .accessibilityLabel("Last test download \(InternetMath.formatMbps(l.down)), upload \(InternetMath.formatMbps(l.up)) megabits, \(InternetMath.agoText(seconds: model.now.timeIntervalSince(l.at)))")
      } else {
        Text("last 60s").foregroundStyle(DockPalette.textTertiary)
      }
    }
    .font(.system(size: 9, weight: .regular)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .transition(.opacity)
  }

  // MARK: bottom row

  private var level: InternetLatencyLevel { InternetLatencyLevel.level(ms: model.latencyKnown ? model.latencyMs : 0) }

  private var bottomRow: some View {
    HStack(spacing: 8) {
      latency
      if case .running(let isDown, let mbps, let frac) = model.test {
        Text("\(isDown ? "↓" : "↑") \(InternetMath.formatMbps(mbps))")
          .font(DockFont.mono(10)).monospacedDigit().foregroundStyle(DockPalette.textPrimary)
          .frame(width: 42, alignment: .leading)
        DockProgressBar(fraction: frac)
          .animation(.easeOut(duration: 0.2), value: frac)
          .accessibilityLabel("Speed test progress \(Int(frac * 100)) percent")
      } else {
        link
        Spacer(minLength: 0)
      }
      DockChip(text: model.isRunning ? "Stop" : "Test", selected: model.isRunning) { model.toggleTest() }
        .accessibilityLabel(model.isRunning ? "Stop speed test" : "Run speed test")
    }
  }

  private var latency: some View {
    HStack(spacing: 4) {
      Circle().fill(model.latencyKnown ? level.color : DockPalette.textTertiary).frame(width: 6, height: 6)
      Text(model.latencyKnown ? (model.latencyMs == nil ? "offline" : InternetMath.formatLatency(model.latencyMs)) : "—")
        .font(DockFont.mono(10)).monospacedDigit().foregroundStyle(DockPalette.textPrimary)
        .lineLimit(1)
    }
    .frame(width: 58, alignment: .leading)
    .animation(.easeOut(duration: 0.2), value: level)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(model.latencyKnown ? "Latency \(InternetMath.formatLatency(model.latencyMs)), \(level.label)" : "Latency measuring")
  }

  private var link: some View {
    HStack(spacing: 5) {
      switch model.kind {
      case .wifi:
        Text("Wi-Fi").font(DockFont.detail).foregroundStyle(DockPalette.textSecondary)
        InternetSignalBars(bars: InternetMath.signalBars(rssi: model.rssi))
        if model.linkRate > 0 {
          Text(InternetMath.formatLinkRate(model.linkRate)).font(DockFont.mono(10)).foregroundStyle(DockPalette.textTertiary)
        }
      case .ethernet:
        Text("Ethernet").font(DockFont.detail).foregroundStyle(DockPalette.textSecondary)
      case .offline:
        Text("No network").font(DockFont.detail).foregroundStyle(InternetLatencyLevel.poor.color)
      case .other:
        Text("Network").font(DockFont.detail).foregroundStyle(DockPalette.textSecondary)
      }
    }
    .lineLimit(1)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(linkLabel)
  }

  private var linkLabel: String {
    switch model.kind {
    case .wifi:
      let bars = InternetMath.signalBars(rssi: model.rssi)
      return "Wi-Fi, \(bars) of 4 bars" + (model.linkRate > 0 ? ", link rate \(Int(model.linkRate)) megabits" : "")
    case .ethernet: return "Ethernet"
    case .offline: return "No network"
    case .other: return "Network"
    }
  }
}
