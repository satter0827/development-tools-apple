import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

struct Inventory: Decodable {
  struct Device: Decodable {
    let name: String
    let state: String
    let isAvailable: Bool
    let udid: UUID
  }
  let devices: [String: [Device]]

  func select(_ environment: [String: String]) throws -> Device {
    let runtime = environment["SIMULATOR_RUNTIME"] ?? "iOS-27-3"
    let name = environment["SIMULATOR_MODEL"] ?? "iPhone 17e"
    let id = environment["SIMULATOR_ID"]
    let matches = devices.flatMap { key, values in
      values.filter { device in
        guard device.isAvailable else { return false }
        if let id { return UUID(uuidString: id) == device.udid }
        return (key == runtime || key == "com.apple.CoreSimulator.SimRuntime." + runtime)
          && device.name == name
      }
    }
    try require(matches.count == 1, "利用可能な端末を1台に絞れません。機種とOS、またはSIMULATOR_IDを確認してください。")
    return matches[0]
  }
}

struct DeviceLock {
  let file: URL

  func acquire<T>(timeout: TimeInterval, _ action: () throws -> T) throws -> T {
    let descriptor = open(file.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    try require(descriptor >= 0, "端末のロックファイルを開けません。")
    defer { _ = close(descriptor) }
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
      try require(
        errno == EWOULDBLOCK && ProcessInfo.processInfo.systemUptime < deadline, "端末の使用を待つ時間を超えました。"
      )
      Thread.sleep(forTimeInterval: 0.2)
    }
    return try action()
  }
}

struct Simulator {
  var environment = ProcessInfo.processInfo.environment
  var read: ([String]) throws -> Data = output
  var handlesSignals = true
  var lockDirectory: URL?

  func duration(_ name: String, fallback: TimeInterval) throws -> TimeInterval {
    guard let text = environment[name] else { return fallback }
    guard let value = Double(text), value.isFinite, value > 0 else {
      throw Failure("\(name) に秒数を指定してください。")
    }
    return value
  }

  func select() throws -> Inventory.Device {
    let data = try read(["xcrun", "simctl", "list", "devices", "available", "-j"])
    return try JSONDecoder().decode(Inventory.self, from: data).select(environment)
  }

  func run(_ args: [String]) throws -> Int32 {
    let id = try select().udid.uuidString
    let directory =
      lockDirectory
      ?? FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Caches/apple-tools/simulator-locks")
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return try DeviceLock(file: directory.appendingPathComponent(id)).acquire(
      timeout: duration("SIMULATOR_LOCK_TIMEOUT", fallback: 600)
    ) {
      let device = try select()
      try require(device.udid.uuidString == id, "使用する端末が変わりました。")
      let owned = device.state == "Shutdown"
      try require(owned || device.state == "Booted", "端末の起動状態を確認してください。")
      let timeout = try duration("SIMULATOR_BOOT_TIMEOUT", fallback: 180)
      let relay = SignalRelay()
      let sources = handlesSignals ? relay.observe() : []
      defer { for source in sources { source.cancel() } }
      if owned { _ = try read(["xcrun", "simctl", "boot", id]) }
      let result: Int32
      do {
        let status = try relay.execute(
          ["xcrun", "simctl", "bootstatus", id], environment: environment, timeout: timeout)
        try require(status == 0, "端末の起動が完了しませんでした。")
        result = try relay.execute(
          args, environment: environment.merging(["SIMULATOR_ID": id]) { _, new in new })
      } catch {
        if owned { _ = try? read(["xcrun", "simctl", "shutdown", id]) }
        throw error
      }
      if owned { _ = try read(["xcrun", "simctl", "shutdown", id]) }
      return result
    }
  }
}

// A signal is recorded even between boot and test. Keep the lock until the child exits.
final class SignalRelay: @unchecked Sendable {
  private let lock = NSLock()
  private var current: Process?
  private var received: Int32?

  func observe() -> [DispatchSourceSignal] {
    [SIGINT, SIGTERM, SIGHUP].map { number in
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
      source.setEventHandler { self.stop(number) }
      source.resume()
      return source
    }
  }
  private func stop(_ number: Int32, target: Process? = nil) {
    lock.withLock {
      if let target, current !== target { return }
      received = number
      guard let current, current.isRunning else { return }
      let pid = current.processIdentifier
      guard pid > 1 else { return }
      let group = getpgid(pid) == pid ? -pid : pid
      _ = kill(group, SIGTERM)
      DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
        self.lock.withLock {
          if self.current === current, current.isRunning { _ = kill(group, SIGKILL) }
        }
      }
    }
  }
  func execute(_ args: [String], environment: [String: String], timeout: TimeInterval? = nil) throws
    -> Int32
  {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    child.arguments = args
    child.environment = environment
    if timeout != nil { child.standardOutput = FileHandle.nullDevice }
    try lock.withLock {
      try require(received == nil, "端末の検査を中止しました。")
      try child.run()
      current = child
    }
    if let timeout {
      DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
        self.stop(SIGTERM, target: child)
      }
    }
    child.waitUntilExit()
    return lock.withLock {
      current = nil
      if let received { return 128 + received }
      return child.terminationReason == .exit
        ? child.terminationStatus : 128 + child.terminationStatus
    }
  }
}
