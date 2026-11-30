import CryptoKit
import Foundation
import Network
import Security

enum BambuFailure: Equatable {
  case unreachable, badAccessCode, certificateChanged, dropped

  var message: String {
    switch self {
    case .unreachable: return "Can't reach the printer"
    case .badAccessCode: return "Access code rejected"
    case .certificateChanged: return "Printer identity changed"
    case .dropped: return "Connection lost"
    }
  }
  /// Retrying cannot fix these; the user has to open setup.
  var needsSetup: Bool { self == .badAccessCode || self == .certificateChanged }
}

/// One connection attempt to the printer's local MQTT broker (TLS, port 8883). Reads status only: the single thing it
/// publishes is "pushall", which asks for a full report. Reports exactly one `.failed`, then is finished.
final class BambuConnection {
  enum Event {
    case connected(certificateSHA256: String)
    case report(Data)
    case failed(BambuFailure)
  }

  private let settings: BambuSettings
  private let onEvent: (Event) -> Void
  private let queue = DispatchQueue(label: "wowwidgets.bambu")
  private var connection: NWConnection?
  private var timer: DispatchSourceTimer?
  private var buffer = Data()
  private var finished = false
  private var seenFingerprint = ""
  private var certificateMismatch = false
  private var lastReceived = Date()
  private var lastPushAll: Date?

  private static let keepAlive: UInt16 = 30
  private static let tick: TimeInterval = 10
  private static let silenceLimit: TimeInterval = 45
  /// P1 series printers lag if asked for a full report more often than this.
  private static let pushAllInterval: TimeInterval = 300

  /// `onEvent` is called on the main queue.
  init(settings: BambuSettings, onEvent: @escaping (Event) -> Void) {
    self.settings = settings
    self.onEvent = onEvent
  }

  func start() { queue.async { self.open() } }

  /// Closes without reporting anything further.
  func stop() { queue.async { self.close() } }

  private func open() {
    guard !finished, let port = NWEndpoint.Port(rawValue: settings.port) else { return }
    let tls = NWProtocolTLS.Options()
    // The printer's certificate is signed by Bambu's own authority, so it is pinned on first use instead.
    sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { [weak self] _, trust, complete in
      let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
      guard let self, let leaf = (SecTrustCopyCertificateChain(secTrust) as? [SecCertificate])?.first else { return complete(false) }
      let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
      self.seenFingerprint = digest.map { String(format: "%02x", $0) }.joined()
      if let pinned = self.settings.certificateSHA256, pinned != self.seenFingerprint {
        self.certificateMismatch = true
        return complete(false)
      }
      complete(true)
    }, queue)

    let c = NWConnection(host: NWEndpoint.Host(settings.host), port: port, using: NWParameters(tls: tls))
    connection = c
    c.stateUpdateHandler = { [weak self] state in
      guard let self else { return }
      switch state {
      case .ready:
        self.send(BambuMQTT.connect(clientID: "wowwidgets-\(UUID().uuidString.prefix(8))", username: "bblp",
                                    password: self.settings.accessCode, keepAlive: Self.keepAlive))
        self.receive()
      case .waiting, .failed:
        self.fail(self.certificateMismatch ? .certificateChanged : .unreachable)
      default:
        break
      }
    }
    lastReceived = Date()
    let t = DispatchSource.makeTimerSource(queue: queue)
    t.schedule(deadline: .now() + Self.tick, repeating: Self.tick)
    t.setEventHandler { [weak self] in self?.heartbeat() }
    t.resume()
    timer = t
    c.start(queue: queue)
  }

  private func heartbeat() {
    if Date().timeIntervalSince(lastReceived) > Self.silenceLimit { return fail(.dropped) }
    guard lastPushAll != nil else { return }   // not subscribed yet
    send(BambuMQTT.pingRequest)
    if Date().timeIntervalSince(lastPushAll!) >= Self.pushAllInterval { requestFullReport() }
  }

  private func requestFullReport() {
    lastPushAll = Date()
    let payload = Data(#"{"pushing":{"sequence_id":"0","command":"pushall"}}"#.utf8)
    send(BambuMQTT.publish(topic: "device/\(settings.serial)/request", payload: payload))
  }

  private func send(_ data: Data) {
    connection?.send(content: data, completion: .contentProcessed { [weak self] error in
      if error != nil { self?.fail(.dropped) }
    })
  }

  private func receive() {
    connection?.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
      guard let self, !self.finished else { return }
      if let data, !data.isEmpty {
        self.lastReceived = Date()
        self.buffer.append(data)
        do {
          while !self.finished, let packet = try BambuMQTT.next(from: &self.buffer) { self.handle(packet) }
        } catch {
          return self.fail(.dropped)
        }
      }
      if isComplete || error != nil { return self.fail(.dropped) }
      self.receive()
    }
  }

  private func handle(_ packet: BambuMQTT.Packet) {
    switch packet.type {
    case 2:   // CONNACK
      let body = [UInt8](packet.body)
      guard body.count == 2 else { return fail(.dropped) }
      if body[1] == 4 || body[1] == 5 { return fail(.badAccessCode) }
      guard body[1] == 0 else { return fail(.dropped) }
      send(BambuMQTT.subscribe(topic: "device/\(settings.serial)/report", packetID: 1))
    case 9:   // SUBACK
      guard packet.body.last != 0x80 else { return fail(.dropped) }
      emit(.connected(certificateSHA256: seenFingerprint))
      requestFullReport()
    case 3:   // PUBLISH
      if let payload = BambuMQTT.publishPayload(packet) { emit(.report(payload)) }
    default:
      break
    }
  }

  private func emit(_ event: Event) {
    DispatchQueue.main.async { self.onEvent(event) }
  }

  private func fail(_ failure: BambuFailure) {
    guard !finished else { return }
    close()
    emit(.failed(failure))
  }

  private func close() {
    finished = true
    timer?.cancel(); timer = nil
    connection?.stateUpdateHandler = nil
    connection?.cancel(); connection = nil
  }
}
