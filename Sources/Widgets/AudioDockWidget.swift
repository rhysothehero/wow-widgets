import AudioToolbox
import CoreAudio
import SwiftUI

// MARK: - Pure logic

enum AudioMath {
  static func clamp(_ v: Double) -> Double { min(1, max(0, v.isFinite ? v : 0)) }
  static func percent(_ v: Double) -> Int { Int((clamp(v) * 100).rounded()) }
  /// Speaker glyph reflecting level / mute.
  static func symbol(volume: Double, muted: Bool) -> String {
    if muted || volume <= 0.001 { return "speaker.slash.fill" }
    if volume < 0.34 { return "speaker.wave.1.fill" }
    if volume < 0.67 { return "speaker.wave.2.fill" }
    return "speaker.wave.3.fill"
  }
}

// MARK: - CoreAudio

enum AudioDockCore {
  static func defaultOutput() -> AudioDeviceID? {
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    let s = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
    return (s == noErr && id != 0) ? id : nil
  }
  static func name(_ dev: AudioDeviceID) -> String? {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var cf: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &cf) == noErr, let cf else { return nil }
    return cf.takeRetainedValue() as String
  }
  private static func volAddr() -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
  }
  static func volume(_ dev: AudioDeviceID) -> Double? {
    var a = volAddr()
    guard AudioObjectHasProperty(dev, &a) else { return nil }
    var v = Float32(0); var size = UInt32(MemoryLayout<Float32>.size)
    return AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr ? Double(v) : nil
  }
  static func setVolume(_ dev: AudioDeviceID, _ value: Double) -> Bool {
    var a = volAddr()
    var settable: DarwinBoolean = false
    guard AudioObjectHasProperty(dev, &a), AudioObjectIsPropertySettable(dev, &a, &settable) == noErr, settable.boolValue else { return false }
    var v = Float32(AudioMath.clamp(value))
    return AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
  }
  private static func muteAddr() -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
  }
  static func muted(_ dev: AudioDeviceID) -> Bool? {
    var a = muteAddr()
    guard AudioObjectHasProperty(dev, &a) else { return nil }
    var m = UInt32(0); var size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &m) == noErr ? m != 0 : nil
  }
  static func setMuted(_ dev: AudioDeviceID, _ on: Bool) -> Bool {
    var a = muteAddr()
    var settable: DarwinBoolean = false
    guard AudioObjectHasProperty(dev, &a), AudioObjectIsPropertySettable(dev, &a, &settable) == noErr, settable.boolValue else { return false }
    var m = UInt32(on ? 1 : 0)
    return AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m) == noErr
  }
}

// MARK: - Model

@MainActor
final class AudioDockModel: ObservableObject {
  @Published var volume: Double = 0
  @Published var muted = false
  @Published var deviceName = "No output"
  @Published var controllable = false
  /// True while the user drags, so polling doesn't fight the thumb.
  var dragging = false
  private var timer: Timer?
  private var lastVolume: Double = 0.5

  func start() {
    poll()
    guard timer == nil else { return }
    let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.poll() } }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }
  func stop() { timer?.invalidate(); timer = nil }
  deinit { timer?.invalidate() }

  func poll() {
    guard let dev = AudioDockCore.defaultOutput() else { deviceName = "No output"; controllable = false; return }
    deviceName = AudioDockCore.name(dev) ?? "Output"
    if let v = AudioDockCore.volume(dev) {
      controllable = true
      if !dragging { volume = v }
      if v > 0.01 { lastVolume = v }
    } else if let v = Self.scriptVolume() {
      controllable = true
      if !dragging { volume = v }
    } else { controllable = false }
    muted = AudioDockCore.muted(dev) ?? (volume <= 0.001)
  }

  func setVolume(_ v: Double) {
    let c = AudioMath.clamp(v)
    volume = c
    if c > 0.01 { lastVolume = c }
    if let dev = AudioDockCore.defaultOutput(), AudioDockCore.setVolume(dev, c) { return }
    DispatchQueue.global(qos: .userInitiated).async { _ = TogglesShellAudio.run(["-e", "set volume output volume \(AudioMath.percent(c))"]) }
  }

  func toggleMute() {
    let target = !muted
    if let dev = AudioDockCore.defaultOutput(), AudioDockCore.setMuted(dev, target) { muted = target; return }
    // Device has no mute switch: emulate with volume 0 / last level.
    if target { setVolume(0) } else { setVolume(max(lastVolume, 0.2)) }
    muted = target
  }

  private static func scriptVolume() -> Double? {
    guard let s = TogglesShellAudio.run(["-e", "output volume of (get volume settings)"]), let n = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
    return n / 100
  }
}

enum TogglesShellAudio {
  static func run(_ args: [String]) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = args
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
    do { try p.run() } catch { return nil }
    let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return p.terminationStatus == 0 ? String(data: d, encoding: .utf8) : nil
  }
}

// MARK: - View

struct AudioDockWidget: View {
  @StateObject private var model = AudioDockModel()
  @State private var hover = false

  var body: some View {
    DockCard(width: .medium, title: "Audio", symbol: "speaker.wave.2.fill") {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          Button { model.toggleMute() } label: {
            Image(systemName: AudioMath.symbol(volume: model.volume, muted: model.muted))
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(model.muted ? DockPalette.textSecondary : DockPalette.textPrimary)
              .frame(width: 28, height: 28)
              .background(hover ? DockPalette.controlHover : DockPalette.control)
              .clipShape(Circle())
          }
          .buttonStyle(.plain)
          .onHover { hover = $0 }
          .animation(.easeOut(duration: 0.15), value: hover)
          .disabled(!model.controllable)
          .help(model.muted ? "Unmute" : "Mute")
          .accessibilityLabel(model.muted ? "Unmute" : "Mute")

          Slider(value: Binding(get: { model.volume }, set: { model.setVolume($0) }), in: 0...1) { editing in model.dragging = editing }
            .tint(DockPalette.accent)
            .controlSize(.small)
            .disabled(!model.controllable)
            .opacity(model.muted ? 0.45 : 1)
            .animation(.easeOut(duration: 0.2), value: model.muted)
            .accessibilityLabel("Output volume")

          Text("\(AudioMath.percent(model.volume))")
            .font(DockFont.mono(10)).monospacedDigit()
            .foregroundStyle(DockPalette.textPrimary)
            .frame(width: 24, alignment: .trailing)
        }
        Text(model.controllable ? model.deviceName : "\(model.deviceName) - fixed volume")
          .font(DockFont.detail).foregroundStyle(DockPalette.textSecondary).lineLimit(1).truncationMode(.tail)
      }
    }
    .onAppear { model.start() }
    .onDisappear { model.stop() }
  }
}
