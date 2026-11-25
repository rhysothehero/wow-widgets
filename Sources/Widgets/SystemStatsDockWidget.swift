import Darwin
import SwiftUI

// MARK: - Pure logic

/// Pure maths for the System Stats card (unit-tested).
enum SystemStatsMath {
  struct CPUTicks: Equatable { var user: UInt64; var system: UInt64; var idle: UInt64; var nice: UInt64
    var total: UInt64 { user &+ system &+ idle &+ nice }
    var busy: UInt64 { user &+ system &+ nice }
  }
  /// Busy share between two tick snapshots, 0...100. Counter wrap / no elapsed ticks -> 0.
  static func cpuPercent(prev: CPUTicks, cur: CPUTicks) -> Double {
    guard cur.total > prev.total, cur.busy >= prev.busy else { return 0 }
    let dt = Double(cur.total - prev.total)
    let db = Double(cur.busy - prev.busy)
    return min(100, max(0, db / dt * 100))
  }
  static func memoryPercent(usedBytes: UInt64, totalBytes: UInt64) -> Double {
    guard totalBytes > 0 else { return 0 }
    return min(100, max(0, Double(usedBytes) / Double(totalBytes) * 100))
  }
  /// Bytes/second from two cumulative counters; wrap or zero interval -> 0.
  static func rate(prev: UInt64, cur: UInt64, seconds: Double) -> Double {
    guard seconds > 0, cur >= prev else { return 0 }
    return Double(cur - prev) / seconds
  }
  /// Compact, width-stable rate: "0 B", "512 B", "1.2 K", "34 K", "5.6 M", "1.1 G" (per second implied).
  static func formatRate(_ bps: Double) -> String {
    let v = max(0, bps)
    let units: [(Double, String)] = [(1_000_000_000, "G"), (1_000_000, "M"), (1_000, "K")]
    for (size, u) in units where v >= size {
      let x = v / size
      return x < 10 ? String(format: "%.1f %@", x, u) : String(format: "%.0f %@", x, u)
    }
    return String(format: "%.0f B", v)
  }
  static func percentText(_ p: Double) -> String { "\(Int(p.rounded()))%" }
}

// MARK: - Sampler

private struct SystemStatsRaw {
  var cpu: SystemStatsMath.CPUTicks?
  var usedMemory: UInt64
  var totalMemory: UInt64
  var netIn: UInt64
  var netOut: UInt64
}

private enum SystemStatsSampler {
  static func read() -> SystemStatsRaw {
    SystemStatsRaw(cpu: cpuTicks(), usedMemory: usedMemory(), totalMemory: ProcessInfo.processInfo.physicalMemory,
                   netIn: net().0, netOut: net().1)
  }
  static func cpuTicks() -> SystemStatsMath.CPUTicks? {
    var info = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
    let kr = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
    }
    guard kr == KERN_SUCCESS else { return nil }
    let t = info.cpu_ticks // (user, system, idle, nice)
    return .init(user: UInt64(t.0), system: UInt64(t.1), idle: UInt64(t.2), nice: UInt64(t.3))
  }
  static func usedMemory() -> UInt64 {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
    let kr = withUnsafeMutablePointer(to: &stats) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    guard kr == KERN_SUCCESS else { return 0 }
    let page = UInt64(vm_kernel_page_size)
    // Activity-Monitor-style "used": app (active) + wired + compressed.
    return (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
  }
  static func net() -> (UInt64, UInt64) {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0, let first = head else { return (0, 0) }
    defer { freeifaddrs(head) }
    var rx: UInt64 = 0, tx: UInt64 = 0
    var p: UnsafeMutablePointer<ifaddrs>? = first
    while let cur = p {
      let a = cur.pointee
      if let addr = a.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
         (a.ifa_flags & UInt32(IFF_LOOPBACK)) == 0, (a.ifa_flags & UInt32(IFF_UP)) != 0, let d = a.ifa_data {
        let data = d.assumingMemoryBound(to: if_data.self).pointee
        rx &+= UInt64(data.ifi_ibytes); tx &+= UInt64(data.ifi_obytes)
      }
      p = a.ifa_next
    }
    return (rx, tx)
  }
}

// MARK: - Model

@MainActor
final class SystemStatsDockModel: ObservableObject {
  @Published var cpu: Double = 0
  @Published var memory: Double = 0
  @Published var down: Double = 0
  @Published var up: Double = 0
  @Published var ready = false
  private var timer: Timer?
  private var prev: SystemStatsRaw?
  private var prevAt = Date()

  func start() {
    guard timer == nil else { return }
    prev = SystemStatsSampler.read(); prevAt = Date()
    let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    RunLoop.main.add(t, forMode: .common)
    timer = t
    // First number after a short beat so the CPU delta isn't empty.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in if self?.timer != nil { self?.tick() } }
  }
  func stop() { timer?.invalidate(); timer = nil; prev = nil }

  private func tick() {
    let now = Date()
    let cur = SystemStatsSampler.read()
    defer { prev = cur; prevAt = now }
    guard let p = prev else { return }
    let dt = now.timeIntervalSince(prevAt)
    if let a = p.cpu, let b = cur.cpu { cpu = SystemStatsMath.cpuPercent(prev: a, cur: b) }
    memory = SystemStatsMath.memoryPercent(usedBytes: cur.usedMemory, totalBytes: cur.totalMemory)
    down = SystemStatsMath.rate(prev: p.netIn, cur: cur.netIn, seconds: dt)
    up = SystemStatsMath.rate(prev: p.netOut, cur: cur.netOut, seconds: dt)
    ready = true
  }
  deinit { timer?.invalidate() }
}

// MARK: - View

struct SystemStatsDockWidget: View {
  @StateObject private var model = SystemStatsDockModel()

  var body: some View {
    DockCard(width: .medium, title: "System", symbol: "cpu") {
      VStack(alignment: .leading, spacing: 5) {
        row("CPU", model.cpu, tint: DockPalette.accent)
        row("MEM", model.memory, tint: Color(red: 0.62, green: 0.55, blue: 1.0))
        HStack(spacing: 0) {
          Text("NET").font(DockFont.caption).tracking(0.6).foregroundStyle(DockPalette.textSecondary).frame(width: 30, alignment: .leading)
          Image(systemName: "arrow.down").font(.system(size: 8, weight: .bold)).foregroundStyle(DockPalette.textTertiary)
          Text(SystemStatsMath.formatRate(model.down)).frame(width: 40, alignment: .trailing)
          Spacer(minLength: 0)
          Image(systemName: "arrow.up").font(.system(size: 8, weight: .bold)).foregroundStyle(DockPalette.textTertiary)
          Text(SystemStatsMath.formatRate(model.up)).frame(width: 40, alignment: .trailing)
        }
        .font(DockFont.mono(10)).monospacedDigit().foregroundStyle(DockPalette.textPrimary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Network down \(SystemStatsMath.formatRate(model.down)) per second, up \(SystemStatsMath.formatRate(model.up)) per second")
      }
      .opacity(model.ready ? 1 : 0.5)
      .animation(.easeOut(duration: 0.2), value: model.ready)
    }
    .onAppear { model.start() }
    .onDisappear { model.stop() }
  }

  private func row(_ label: String, _ value: Double, tint: Color) -> some View {
    HStack(spacing: 6) {
      Text(label).font(DockFont.caption).tracking(0.6).foregroundStyle(DockPalette.textSecondary).frame(width: 24, alignment: .leading)
      DockProgressBar(fraction: value / 100, tint: tint)
        .animation(.easeOut(duration: 0.2), value: value)
      Text(SystemStatsMath.percentText(value)).font(DockFont.mono(10)).monospacedDigit()
        .foregroundStyle(DockPalette.textPrimary).frame(width: 32, alignment: .trailing)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(label) \(SystemStatsMath.percentText(value))")
  }
}
