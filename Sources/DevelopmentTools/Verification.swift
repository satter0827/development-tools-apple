import Foundation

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
