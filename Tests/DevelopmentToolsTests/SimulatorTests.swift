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
