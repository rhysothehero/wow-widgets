import Foundation

struct BambuSettings: Codable, Equatable {
  var host: String
  var serial: String
  var accessCode: String
  var port: UInt16 = 8883
  /// SHA-256 of the printer's TLS certificate, remembered on the first successful connection.
  var certificateSHA256: String?

  var isValid: Bool {
    !host.isEmpty && !host.contains(where: \.isWhitespace) && !accessCode.isEmpty
      && !serial.isEmpty && serial.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
  }
}

/// ~/Library/Application Support/wow-widgets/bambu.json (user-only permissions), never in the repo.
enum BambuConfigStore {
  static var fileURL: URL { ConfigStore.directory.appendingPathComponent("bambu.json") }

  static func load() -> BambuSettings? {
    (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(BambuSettings.self, from: $0) }
  }

  static func save(_ s: BambuSettings) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: ConfigStore.directory, withIntermediateDirectories: true)
    try JSONEncoder().encode(s).write(to: fileURL, options: .atomic)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
  }

  static func forget() { try? FileManager.default.removeItem(at: fileURL) }
}

/// Reads the serial and access code Bambu Studio saved. Runs only when the user presses the import button.
enum BambuStudioImport {
  static var fileURL: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("BambuStudio/BambuStudio.conf")
  }

  static func parse(_ text: String) -> (serial: String, accessCode: String)? {
    // The file is JSON followed by a checksum comment line.
    guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
          let root = (try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8))) as? [String: Any],
          let codes = root["access_code"] as? [String: String] else { return nil }
    let last = (root["app"] as? [String: Any])?["user_last_selected_machine"] as? String
    guard let serial = last.flatMap({ codes[$0] == nil ? nil : $0 }) ?? codes.keys.sorted().first,
          let code = codes[serial], !code.isEmpty else { return nil }
    return (serial, code)
  }

  static func read() -> (serial: String, accessCode: String)? {
    (try? String(contentsOf: fileURL, encoding: .utf8)).flatMap(parse)
  }
}
