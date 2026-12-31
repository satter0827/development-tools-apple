import Foundation
import Testing

@testable import DevelopmentTools

@Test func selectDevice() throws {
  let id = UUID()
  let phone = Inventory.Device(name: "iPhone 17e", state: "Booted", isAvailable: true, udid: id)
  let offline = Inventory.Device(
    name: "iPhone 17e", state: "Shutdown", isAvailable: false, udid: UUID())
  let devices = Inventory(devices: [
    "com.apple.CoreSimulator.SimRuntime.iOS-27-3": [phone, offline], "iOS-18-0": [offline],
  ])
  #expect(try devices.select([:]).udid == id)
  #expect(try devices.select(["SIMULATOR_ID": id.uuidString.lowercased()]).udid == id)
  #expect(throws: Failure.self) { try devices.select(["SIMULATOR_ID": ""]) }
  #expect(throws: Failure.self) { try devices.select(["SIMULATOR_RUNTIME": "iOS-18-0"]) }
  #expect(throws: Failure.self) {
    try Inventory(devices: ["iOS-27-3": [phone, phone]]).select([:])
  }
  #expect(throws: Failure.self) {
    try Simulator(environment: ["wait": "inf"]).duration("wait", fallback: 1)
  }
}

@Test func lockSurvivesFailure() throws {
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  let lock = DeviceLock(file: file)
  #expect(throws: Failure.self) {
    try lock.acquire(timeout: 1) { try lock.acquire(timeout: 0) {} }
  }
  #expect(try lock.acquire(timeout: 1) { 3 } == 3)
}

@Test func bootOwnershipAndChildStatus() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString, isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let command = folder.appendingPathComponent("xcrun")
  try "#!/bin/sh\nexit \"$BOOT_STATUS\"\n".write(to: command, atomically: true, encoding: .utf8)
  try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command.path)
  let id = UUID().uuidString
  for state in ["Booted", "Shutdown", "Creating"] {
    var operations = [String]()
    let device =
      #"{"devices":{"iOS-27-3":[{"udid":"\#(id)","name":"iPhone 17e","state":"\#(state)","isAvailable":true}]}}"#
    var sim = Simulator(
      environment: ["PATH": folder.path, "BOOT_STATUS": "0"],
      read: { args in
        operations.append(args[2])
        return Data(device.utf8)
      }, handlesSignals: false, lockDirectory: folder)
    if state == "Creating" {
      #expect(throws: Failure.self) { try sim.run(["/usr/bin/true"]) }
      continue
    }
    #expect(try sim.run(["/bin/sh", "-c", "[ \"$SIMULATOR_ID\" = '\(id)' ] && exit 23"]) == 23)
    #expect(
      operations
        == (state == "Shutdown" ? ["list", "list", "boot", "shutdown"] : ["list", "list"]))
    sim.environment["BOOT_STATUS"] = "1"
    #expect(throws: Failure.self) { try sim.run(["/usr/bin/true"]) }
    #expect(operations.last == (state == "Shutdown" ? "shutdown" : "list"))
  }
}

@Test func bootTimeoutCancelsCommand() throws {
  let relay = SignalRelay()
  let status = try relay.execute(["/bin/sleep", "5"], environment: [:], timeout: 0.05)
  #expect(status != 0)
  #expect(throws: Failure.self) { try relay.execute(["/usr/bin/true"], environment: [:]) }
}
