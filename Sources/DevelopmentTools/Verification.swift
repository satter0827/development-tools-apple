import Foundation

struct TestSummary: Decodable {
  struct Destination: Decodable {
    struct Device: Decodable { let deviceId, platform: String }
    struct Configuration: Decodable { let configurationName: String }
    let device: Device
    let testPlanConfiguration: Configuration
  }
  struct Warning: Decodable {}
  let result: String
  let totalTestCount, passedTests, failedTests, skippedTests, expectedFailures: Int
  let runtimeWarnings: [Warning]?
  let devicesAndConfigurations: [Destination]

  func verify(
    count: Int, configuration: String, platform: String, simulator: String?,
    checkActionLog: () throws -> Void
  ) throws {
    try require(
      count > 0 && totalTestCount == count && passedTests == count && result == "Passed"
        && failedTests == 0 && skippedTests == 0 && expectedFailures == 0,
      "テストの件数と合否を確認してください。")
    if let runtimeWarnings {
      try require(runtimeWarnings.isEmpty, "テスト実行時の警告を確認してください。")
    } else {
      try checkActionLog()
    }
    guard devicesAndConfigurations.count == 1, let target = devicesAndConfigurations.first,
      !configuration.isEmpty, target.testPlanConfiguration.configurationName == configuration,
      !platform.isEmpty, target.device.platform == platform, !target.device.deviceId.isEmpty
    else { throw Failure("実行先またはテスト構成が一致しません。") }
    if platform == "iOS Simulator", let simulator {
      try require(target.device.deviceId == simulator, "選択したシミュレータの結果を指定してください。")
    }
  }
}

// Older xcresulttool versions report diagnostics in the action log only.
struct TestAction: Decodable {
  struct Message: Decodable { let type: String }
  let result: String?
  let messages: [Message]
  let subsections: [TestAction]

  private var clean: Bool {
    (result == nil || result == "succeeded") && messages.allSatisfy { $0.type == "notice" }
      && subsections.allSatisfy(\.clean)
  }

  static func verify(summary: Data, schema: Data, log: () throws -> Data) throws {
    let report = try JSONSerialization.jsonObject(with: summary) as? [String: Any]
    let format = try JSONSerialization.jsonObject(with: schema) as? [String: Any]
    let schemas = format?["schemas"] as? [String: Any]
    let definition = schemas?["Summary"] as? [String: Any]
    guard let fields = definition?["properties"] as? [String: Any],
      fields["totalTestCount"] != nil, fields["runtimeWarnings"] == nil,
      let report, report["runtimeWarnings"] == nil
    else { throw Failure("テスト結果に実行時の警告欄がありません。") }
    let action = try JSONDecoder().decode(Self.self, from: log())
    try require(
      action.result == "succeeded" && !action.subsections.isEmpty && action.clean,
      "テストの実行ログに警告があるか、合格を確認できません。")
  }
}

struct TestReport: Decodable {
  struct Node: Decodable {
    let nodeType: String
    let result: String?
    let nodeIdentifier: String?
    let nodeIdentifierURL: String?
    let children: [Node]?

    func cases() throws -> [String] {
      if let result {
        try require(result == "Passed", "合格していないテストがあります。\(nodeIdentifier ?? nodeType)")
      }
      if nodeType == "Test Case" {
        guard result == "Passed",
          let value = nodeIdentifierURL.flatMap(URL.init(string:))?.path ?? nodeIdentifier
        else {
          throw Failure("テストの合否または識別子がありません。")
        }
        return [
          TestReport.normalize(String(value.split(separator: "/").suffix(3).joined(separator: "/")))
        ]
      }
      return try (children ?? []).flatMap { try $0.cases() }
    }
  }
  let testNodes: [Node]

  static func normalize(_ text: String) -> String {
    text.hasSuffix("()") ? String(text.dropLast(2)) : text
  }
  func verify(_ text: String) throws -> Int {
    let required = text.split(whereSeparator: \.isNewline).map {
      Self.normalize($0.trimmingCharacters(in: .whitespaces))
    }.filter { !$0.hasPrefix("#") && !$0.isEmpty }
    try require(!required.isEmpty && Set(required).count == required.count, "必須テストが未指定または重複しています。")
    let tests = try testNodes.flatMap { try $0.cases() }
    try require(!tests.isEmpty && Set(tests).count == tests.count, "テスト結果が空または重複しています。")
    var matched = Set<String>()
    for name in required {
      let count = name.split(separator: "/").count
      let found = tests.filter { $0 == name || (count == 2 && $0.hasSuffix("/" + name)) }
      try require(
        (2...3).contains(count) && found.count == 1 && matched.insert(found[0]).inserted,
        "必須テストの合格を一意に確認できません。\(name)")
    }
    try require(matched.count == tests.count, "必須一覧にないテストが実行されました。")
    return tests.count
  }
}

enum Documentation {
  static func verify(_ files: Set<String>, load: (String) throws -> String) throws {
    let link = try NSRegularExpression(pattern: #"\]\(\s*(?:<([^>]+)>|([^\s\)]+))"#)
    let base = URL(fileURLWithPath: "/project/", isDirectory: true)
    var missing = [String]()
    let documents = files.filter { $0.lowercased().hasSuffix(".md") }
    try require(!documents.isEmpty, "検査できるMarkdown文書がありません。")
    for file in documents.sorted() {
      let folder = base.appendingPathComponent(file).deletingLastPathComponent()
      var fence: String?
      for (index, line) in try load(file).components(separatedBy: "\n").enumerated() {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if let marker = fence {
          if trimmed.hasPrefix(marker) { fence = nil }
          continue
        }
        if trimmed.hasPrefix("~~~") || trimmed.hasPrefix(String(repeating: "\u{60}", count: 3)) {
          fence = String(trimmed.prefix(3))
          continue
        }
        for match in link.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
          let nsRange =
            match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
          guard let range = Range(nsRange, in: line) else { continue }
          let reference = String(line[range])
          if reference.hasPrefix("#") || reference.hasPrefix("//")
            || URL(string: reference)?.scheme != nil
          {
            continue
          }
          let name = String(reference.prefix { $0 != "#" && $0 != "?" })
          let relative = name.removingPercentEncoding ?? name
          let path = URL(fileURLWithPath: relative, relativeTo: folder).standardizedFileURL.path
          let target = String(path.dropFirst(base.path.count + 1))
          if !path.hasPrefix(base.path + "/")
            || !(files.contains(target) || files.contains(where: { $0.hasPrefix(target + "/") }))
          {
            missing.append("\(file):\(index+1) \(reference)")
          }
        }
      }
    }
    try require(missing.isEmpty, "リンク先を確認できません。\n" + missing.joined(separator: "\n"))
  }
}
