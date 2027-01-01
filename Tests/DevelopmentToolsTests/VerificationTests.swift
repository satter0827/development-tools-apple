import Foundation
import Testing

@testable import DevelopmentTools

@Test func matchTestResults() throws {
  let test = TestReport.Node(
    nodeType: "Test Case", result: "Passed", nodeIdentifier: nil,
    nodeIdentifierURL: "test://com.apple.xcode/Scheme/UITests/Flow/testStart", children: nil)
  let report = TestReport(testNodes: [
    .init(
      nodeType: "UI test bundle", result: "Passed", nodeIdentifier: nil, nodeIdentifierURL: nil,
      children: [test])
  ])
  #expect(try report.verify("Flow/testStart()\n") == 1)
  #expect(try report.verify("# required\nUITests/Flow/testStart") == 1)
  let other = TestReport.Node(
    nodeType: "Test Case", result: "Passed", nodeIdentifier: "Flow/testOther",
    nodeIdentifierURL: nil, children: nil)
  #expect(throws: Failure.self) {
    try TestReport(testNodes: [test, other]).verify("Flow/testStart")
  }
  for text in [
    "", "testStart", "Flow/testStop", "Flow/testStart\nFlow/testStart",
    "Flow/testStart\nUITests/Flow/testStart",
  ] {
    #expect(throws: Failure.self) { try report.verify(text) }
  }
  #expect(throws: Failure.self) {
    try TestReport(testNodes: [test, test]).verify("Flow/testStart")
  }
  for status in ["Skipped", "Failed", nil] {
    let bad = TestReport.Node(
      nodeType: "Test Case", result: status, nodeIdentifier: "Flow/testStart",
      nodeIdentifierURL: nil, children: nil)
    #expect(throws: Failure.self) { try TestReport(testNodes: [bad]).verify("Flow/testStart") }
  }
}

@Test func localLinks() throws {
  let files: Set<String> = ["docs/a.md", "x y.swift"]
  try Documentation.verify(files) { _ in
    "[x](../x%20y.swift#L2) [a](#here) [b](https://example.org)\n~~~\n[x](missing)\n~~~"
  }
  for link in ["../unknown", "../../outside", "/tmp/file"] {
    #expect(throws: Failure.self) { try Documentation.verify(files) { _ in "[x](\(link))" } }
  }
  #expect(throws: Failure.self) { try Documentation.verify([]) { _ in "" } }
}

private let summaryJSON = """
  {"result":"Passed","totalTestCount":1,"passedTests":1,"failedTests":0,"skippedTests":0,
  "expectedFailures":0,"runtimeWarnings":[],"devicesAndConfigurations":[{
  "device":{"deviceId":"sim","platform":"iOS Simulator"},
  "testPlanConfiguration":{"configurationName":"Development"}}]}
  """

@Test func runIdentity() throws {
  func verify(
    _ json: String = summaryJSON, count: Int = 1, config: String = "Development",
    platform: String = "iOS Simulator", simulator: String? = "sim"
  ) throws {
    try JSONDecoder().decode(TestSummary.self, from: Data(json.utf8))
      .verify(count: count, configuration: config, platform: platform, simulator: simulator) {
        throw Failure("警告の確認が必要です。")
      }
  }
  try verify()
  try verify(simulator: nil)
  #expect(throws: Failure.self) { try verify(count: 2) }
  #expect(throws: Failure.self) { try verify(config: "Regression") }
  #expect(throws: Failure.self) { try verify(platform: "macOS") }
  #expect(throws: Failure.self) { try verify(simulator: "other") }
  for (key, replacement) in [
    ("Passed", "Failed"), ("[]", "[{}]"), ("Tests\":0", "Tests\":1"),
    ("Failures\":0", "Failures\":1"), ("sim\"", "\""),
  ] {
    #expect(throws: Failure.self) {
      try verify(summaryJSON.replacingOccurrences(of: key, with: replacement))
    }
  }
}

@Test func commandInputs() throws {
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try "Flow/testStart".write(to: file, atomically: true, encoding: .utf8)
  defer { try? FileManager.default.removeItem(at: file) }
  let data = Data(
    #"{"testNodes":[{"nodeType":"Test Case","result":"Passed","nodeIdentifier":"Flow/testStart()"}]}"#
      .utf8)
  let args = ["verify-tests", "Example.xcresult", file.path, "Development", "macOS"]
  let summary = Data(summaryJSON.replacingOccurrences(of: "iOS Simulator", with: "macOS").utf8)
  #expect(try Command.run(args, read: { $0[4] == "tests" ? data : summary }) == 0)
  let legacy = Data(
    String(decoding: summary, as: UTF8.self)
      .replacingOccurrences(of: #""runtimeWarnings":[],"#, with: "").utf8)
  let schema = #"{"schemas":{"Summary":{"properties":{"totalTestCount":{}}}}}"#
  let log = """
    {"result":"succeeded","messages":[],"subsections":[
      {"messages":[{"type":"notice"}],"subsections":[]}]}
    """
  func run(_ report: Data, format: String, action: String) throws -> Int32 {
    try Command.run(
      args,
      read: { command in
        if command.last == "--schema" { return Data(format.utf8) }
        if command[3] == "log" {
          #expect(command.suffix(4) == ["--type", "action", "--path", args[1]])
          return Data(action.utf8)
        }
        return command[4] == "tests" ? data : report
      })
  }
  #expect(try run(legacy, format: schema, action: log) == 0)
  let current =
    #"{"schemas":{"Summary":{"properties":{"totalTestCount":{},"runtimeWarnings":{}}}}}"#
  for format in [current, "{}", "broken"] {
    #expect(throws: (any Error).self) { try run(legacy, format: format, action: log) }
  }
  let null = Data(
    String(decoding: summary, as: UTF8.self).replacingOccurrences(of: "[]", with: "null").utf8)
  #expect(throws: Failure.self) { try run(null, format: schema, action: log) }
  for bad in [
    "{}", "invalid", #"{"result":"succeeded","messages":[],"subsections":[]}"#,
    log.replacingOccurrences(of: "succeeded", with: "failed"),
    log.replacingOccurrences(of: "notice", with: "warning"),
    log.replacingOccurrences(of: "notice", with: "error"),
  ] {
    #expect(throws: (any Error).self) { try run(legacy, format: schema, action: bad) }
  }
  #expect(throws: Failure.self) { try Command.run(Array(args.prefix(3))) }
  #expect(throws: Failure.self) { try Command.run(["coverage"]) }
  #expect(try Command.run(["--help"]) == 0)
  #expect(throws: Failure.self) { try output(["false"]) }
  #expect(try output(["echo", "ok"]) == Data("ok\n".utf8))
}
