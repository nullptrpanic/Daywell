import Darwin
import Foundation

/// The actions shown on a particular system shield. An exemption belongs to the displayed occurrences.
public enum ShieldButtonContext: Codable, Equatable, Sendable {
  case dismiss
  case fitness
  case exemption(Set<String>, categoryKey: String? = nil)
}

/// A shared file lock protects the complete read-modify-write transaction across app processes.
public final class StateStore: @unchecked Sendable {
  private let directory: URL
  private var stateURL: URL { directory.appendingPathComponent("state.json") }
  private let navigationPrefix = "open-fitness-"
  private var shieldPresentationsURL: URL {
    directory.appendingPathComponent("shield-buttons.json")
  }
  private struct ShieldPresentation: Codable {
    let buttons: ShieldButtonContext
    let shownAt: Date
  }

  public init(directory: URL) throws {
    self.directory = directory
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  // Atomic replacement exposes either the previous or the next complete file.
  // Shield UI callbacks must be able to read it while a writer applies restrictions.
  public func read() throws -> DaywellState { try load() }

  /// Each tap has its own atomic marker. A foreground reader cannot remove a newer tap.
  public func requestFitnessNavigation(at date: Date) throws {
    let marker = directory.appendingPathComponent(
      navigationPrefix + String(date.timeIntervalSinceReferenceDate))
    try Data().write(to: marker, options: .atomic)
  }

  public func consumeFitnessNavigation(at date: Date? = nil) throws -> Bool {
    // Startup and the foreground signal can race. Only consumers serialize; a tap
    // can always publish while they are reading or waiting for this lock.
    try withLock(name: "fitness-reader.lock") {
      try takeFitnessNavigation(at: date ?? Date())
    }
  }

  private func takeFitnessNavigation(at date: Date) throws -> Bool {
    let files = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil,
      options: .skipsHiddenFiles)
    var handled = false
    for file in files {
      let name = file.lastPathComponent
      let requestedAt: Date?
      if name.hasPrefix(navigationPrefix),
        let timestamp = Double(name.dropFirst(navigationPrefix.count))
      {
        requestedAt = Date(timeIntervalSinceReferenceDate: timestamp)
      } else if name == "open-fitness.json" {
        // Accept the previous version's marker if the app was upgraded while returning.
        do {
          let data = try Data(contentsOf: file)
          requestedAt = try? JSONDecoder().decode(Date.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { continue }
      } else {
        continue
      }
      let age = requestedAt.map { date.timeIntervalSince($0) }
      if let age, age < 0 { continue }
      if unlink(file.path) == 0 {
        if let age, age < 30 { handled = true }
      } else if errno != ENOENT {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
      }
    }
    return handled
  }

  private func readShieldPresentations() throws -> [String: ShieldPresentation] {
    do {
      return try JSONDecoder().decode(
        [String: ShieldPresentation].self, from: Data(contentsOf: shieldPresentationsURL))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return [:]
    } catch is DecodingError { return [:] }  // Only an ephemeral display cache, never the saved schedule or quota.
  }

  public func rememberShieldButtons(
    _ buttons: ShieldButtonContext, for keys: [String], at date: Date
  ) throws {
    guard !keys.isEmpty else { return }
    try withLock(name: "shield-buttons.lock") {
      var saved = try readShieldPresentations()
      let cutoff = date.addingTimeInterval(-86400)
      saved = saved.filter { $0.value.shownAt >= cutoff }
      for key in keys where saved[key].map({ $0.shownAt <= date }) ?? true {
        saved[key] = ShieldPresentation(buttons: buttons, shownAt: date)
      }
      try JSONEncoder().encode(saved).write(to: shieldPresentationsURL, options: .atomic)
    }
  }

  public func shieldButtons(for key: String, at date: Date) throws -> ShieldButtonContext? {
    guard let presentation = try readShieldPresentations()[key],
      date.timeIntervalSince(presentation.shownAt) < 86400
    else { return nil }
    return presentation.buttons
  }

  /// A system monitor call may call the extension before returning. Reentrant
  /// callbacks save their state but must not wait for, or reenter, that call.
  public func coordinateMonitoring<Value>(_ operation: () throws -> Value) throws -> Value {
    try withLock(name: "monitoring.lock", timeout: .zero, operation)
  }

  @discardableResult
  public func transaction<Value>(
    _ update: (inout DaywellState) throws -> Value,
    afterSave: (DaywellState) throws -> Void = { _ in }
  ) throws -> (state: DaywellState, value: Value) {
    try withLock {
      var state = try load()
      let original = state
      let value = try update(&state)
      try state.validate()
      if state != original {
        guard original.revision < UInt64.max else { throw DaywellError.invalidState }
        state.revision = original.revision + 1
        let data = try JSONEncoder().encode(state)
        #if os(iOS)
          try data.write(
            to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
          try data.write(to: stateURL, options: .atomic)
        #endif
      }
      // Apply shields only after durable state, while the same lock prevents stale writers.
      try afterSave(state)
      return (state, value)
    }
  }

  private func load() throws -> DaywellState {
    let data: Data
    do {
      data = try Data(contentsOf: stateURL)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return DaywellState()
    }
    var state = try JSONDecoder().decode(DaywellState.self, from: data)
    try state.validate()
    state.policy = state.policy.normalizedForConfiguration
    return state
  }

  private func withLock<Value>(
    name: String = "state.lock", timeout: Duration = .seconds(1), _ body: () throws -> Value
  ) throws -> Value {
    let descriptor = open(
      directory.appendingPathComponent(name).path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { close(descriptor) }
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
      let failure = errno
      if failure != EINTR && failure != EWOULDBLOCK && failure != EAGAIN {
        throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
      }
      guard ContinuousClock.now < deadline else { throw DaywellError.stateBusy }
      usleep(10_000)
    }
    defer { _ = flock(descriptor, LOCK_UN) }
    return try body()
  }
}
