import Foundation
import Testing

@testable import DevelopmentTools

private func sample(
  _ names: Set<String> = ["a.swift"], minimum: Double = 90, include: String = "*.swift"
) throws -> Coverage {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString, isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  for name in names {
    try "one\ntwo\nthree".write(
      to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
  }
  let policy = Policy(
    sources: ["*"], groups: [.init(name: "All", minimum: minimum, include: [include])])
  return try Coverage(policy: policy, files: names, root: folder)
}

@Test func combineLineReports() throws {
  var coverage = try sample()
  try coverage.ingest(Data("SF:a.swift\nDA:1,1\nDA:2,0\nend_of_record\n".utf8))
  #expect(throws: Failure.self) { try coverage.evaluate() }
  try coverage.ingest(Data(#"{"lines":{"a.swift":{"2":1,"1":0}}}"#.utf8))
  try coverage.ingest(
    Data(
      #"{"files":{"a.swift":{"executed_lines":[3],"missing_lines":[2],"excluded_lines":[]}}}"#.utf8)
  )
  #expect(try coverage.evaluate().first?.contains("3/3") == true)
}

@Test func summaryOnlyOnce() throws {
  var coverage = try sample()
  let data = Data(
    #"{"data":[{"files":[{"filename":"a.swift","summary":{"lines":{"count":2,"covered":2}}}]}]}"#
      .utf8)
  try coverage.ingest(data)
  #expect(try coverage.evaluate().count == 1)
  #expect(throws: Failure.self) { try coverage.ingest(data) }
  #expect(throws: Failure.self) {
    try coverage.ingest(Data(#"{"lines":{"a.swift":{"1":0}}}"#.utf8))
  }
}

@Test(arguments: [
  #"{}"#, #"{"lines":{"a.swift":{"4":0}}}"#, #"{"lines":{"a.swift":{"1":-1}}}"#,
  #"{"files":{"a.swift":{"executed_lines":[1],"missing_lines":[],"excluded_lines":[2]}}}"#,
  "SF:a.swift\nDA:1,2\n", "DA:1,2\n", "SF:x.swift\nDA:1,2\nend_of_record",
])
func rejectIncompleteReports(_ report: String) throws {
  var coverage = try sample()
  #expect(throws: Failure.self) { try coverage.ingest(Data(report.utf8)) }
}

@Test func inventoryRequired() throws {
  #expect(throws: Failure.self) { try sample([]) }
  var coverage = try sample(["a.swift", "other"])
  try coverage.ingest(Data(#"{"lines":{"a.swift":{"1":1}}}"#.utf8))
  #expect(throws: Failure.self) { try coverage.evaluate() }
  try coverage.ingest(Data(#"{"lines":{"other":{"1":1}}}"#.utf8))
  #expect(throws: Failure.self) { try coverage.evaluate() }
}

@Test func compilerSummaryCanIncludeOverlappingRegions() throws {
  var coverage = try sample()
  try coverage.ingest(
    Data(
      #"{"data":[{"files":[{"filename":"a.swift","summary":{"lines":{"count":4,"covered":4}}}]}]}"#
        .utf8))
  #expect(try coverage.evaluate().first?.contains("4/4") == true)
}

@Test func checkRepositoryCoverageCommand() throws {
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let policy = file.appendingPathExtension("json")
  defer {
    try? FileManager.default.removeItem(at: file)
    try? FileManager.default.removeItem(at: policy)
  }
  try
    #"{"sources":["Package.swift"],"groups":[{"name":"Test","minimum":100,"include":["Package.swift"]}]}"#
    .write(to: policy, atomically: true, encoding: .utf8)
  try #"{"lines":{"Package.swift":{"1":1}}}"#.write(to: file, atomically: true, encoding: .utf8)
  #expect(try Command.run(["coverage", policy.path, file.path]) == 0)
}
