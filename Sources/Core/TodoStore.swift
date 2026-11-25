import Foundation

struct Todo: Codable, Equatable, Identifiable {
  var id: String
  var text: String
  var done: Bool = false
  /// Pinned to the top of the card.
  var today: Bool = false
}

/// A tiny JSON-file todo list at ~/Library/Application Support/wow-widgets/todos.json (single mutation choke point).
enum TodoStore {
  private static let lock = NSLock()

  static func path() -> URL? { ConfigStore.directory.appendingPathComponent("todos.json") }

  static func newID() -> String { UUID().uuidString }

  static func load() -> [Todo] {
    lock.lock(); defer { lock.unlock() }
    return read()
  }

  /// Apply `change` to the stored list, persist it, and return the new list.
  @discardableResult
  static func mutate(_ change: (inout [Todo]) -> Void) -> [Todo] {
    lock.lock(); defer { lock.unlock() }
    var list = read()
    change(&list)
    write(list)
    return list
  }

  private static func read() -> [Todo] {
    guard let url = path(), let data = try? Data(contentsOf: url) else { return [] }
    return (try? JSONDecoder().decode([Todo].self, from: data)) ?? []
  }

  private static func write(_ list: [Todo]) {
    guard let url = path() else { return }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(list) {
      try? data.write(to: url, options: .atomic)
      try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
  }
}
