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
