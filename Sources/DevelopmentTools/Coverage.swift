import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

func trackedFiles() throws -> Set<String> {
  let data = try output(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"])
  guard let string = String(data: data, encoding: .utf8) else {
    throw Failure("ファイル名をUTF-8で読み取れません。")
  }
  return Set(string.split(separator: "\0").map(String.init))
}

func matches(_ path: String, _ patterns: [String]) -> Bool {
  patterns.contains { fnmatch($0, path, 0) == 0 }
}

struct Policy: Decodable {
  struct Group: Decodable {
    let name: String
    let minimum: Double
    let include: [String]
    var exclude: [String]?
  }
  let sources: [String]
  let groups: [Group]
  var exclude: [String]?
}

struct Report: Decodable {
  struct LLVM: Decodable {
    struct File: Decodable {
      struct Summary: Decodable {
        let lines: Counts
      }
      let filename: String
      let summary: Summary
    }
    let files: [File]
  }
  struct Script: Decodable {
    enum CodingKeys: String, CodingKey {
      case executedLines = "executed_lines"
      case missingLines = "missing_lines"
      case excludedLines = "excluded_lines"
    }
    let executedLines: [Int]
    let missingLines: [Int]
    let excludedLines: [Int]
  }
  let data: [LLVM]?
  let files: [String: Script]?
  let lines: [String: [String: Int]]?
}

struct Counts: Decodable {
  let count: Int
  let covered: Int
}

struct Coverage {
  let policy: Policy
  let paths: Set<String>
  let root: URL
  private var summaries = [String: Counts]()
  private var lines = [String: [Int: Bool]]()
  private var limits = [String: Int]()

  init(policy: Policy, files: Set<String>, root: URL) throws {
    self.policy = policy
    self.root = root.standardizedFileURL
    paths = files.filter { matches($0, policy.sources) }
    try require(!paths.isEmpty && !policy.groups.isEmpty, "計測対象がありません。")
    try require(Set(policy.groups.map(\.name)).count == policy.groups.count, "領域名が重複しています。")
    for path in paths {
      let url = root.appendingPathComponent(path)
      try require(
        url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
        "計測対象がリポジトリの外を参照しています。")
      let bytes = try Data(contentsOf: url)
      limits[path] =
        bytes.reduce(0) { $0 + ($1 == 10 ? 1 : 0) } + (bytes.last == 10 || bytes.isEmpty ? 0 : 1)
    }
  }

  private func local(_ file: String) -> String? {
    let path = URL(fileURLWithPath: file, relativeTo: root).standardizedFileURL.path
    let prefix = root.path + "/"
    guard path.hasPrefix(prefix) else { return nil }
    let name = String(path.dropFirst(prefix.count))
    return paths.contains(name) ? name : nil
  }

  mutating func ingest(_ input: Data) throws {
    var added = false
    func record(_ file: String, _ number: Int, _ hits: Int) throws {
      guard let path = local(file) else { return }
      try require(
        number > 0 && number <= (limits[path] ?? 0) && hits >= 0 && summaries[path] == nil,
        "行の計測値が不正です。\(path)")
      let seen = lines[path]?[number] == true
      lines[path, default: [:]][number] = seen || hits > 0
      added = true
    }
    if input.first(where: { ![9, 10, 13, 32].contains($0) }) == 123 {
      let report = try JSONDecoder().decode(Report.self, from: input)
      try require(
        [report.lines != nil, report.files != nil, report.data != nil].filter { $0 }.count == 1,
        "計測形式を一つにしてください。")
      for element in report.data ?? [] {
        for file in element.files {
          guard let path = local(file.filename) else { continue }
          let value = file.summary.lines
          // LLVM counts regions from overlapping functions in its file summary. Only raw line numbers map to the source.
          try require(
            value.count > 0 && value.count <= Int(Int32.max)
              && (0...value.count).contains(value.covered), "計測値が不正です。\(path)")
          try require(summaries[path] == nil && lines[path] == nil, "集計済みの結果を重複して使用できません。\(path)")
          summaries[path] = value
          added = true
        }
      }
      for (file, detail) in report.files ?? [:] {
        guard local(file) != nil else { continue }
        try require(
          detail.excludedLines.isEmpty
            && Set(detail.executedLines).isDisjoint(with: detail.missingLines),
          "除外行または矛盾する計測行があります。\(file)")
        for line in detail.executedLines { try record(file, line, 1) }
        for line in detail.missingLines { try record(file, line, 0) }
      }
      for (file, detail) in report.lines ?? [:] {
        for (line, hits) in detail { try record(file, Int(line) ?? 0, hits) }
      }
    } else {
      var file: String?
      guard let text = String(data: input, encoding: .utf8) else { throw Failure("LCOVを読み取れません。") }
      for row in text.split(whereSeparator: \.isNewline) {
        if row.hasPrefix("SF:") {
          try require(file == nil, "LCOVのファイル終端がありません。")
          file = String(row.dropFirst(3))
        } else if row.hasPrefix("DA:") {
          let pair = row.dropFirst(3).split(separator: ",", omittingEmptySubsequences: false)
          guard let file, pair.count >= 2, let line = Int(pair[0]), let hits = Int(pair[1]) else {
            throw Failure("LCOVの行情報が不正です。")
          }
          try record(file, line, hits)
        } else if row == "end_of_record" {
          file = nil
        }
      }
      try require(file == nil, "LCOVの記録が途中で終わっています。")
    }
    try require(added, "検査結果に計測対象が含まれていません。")
  }

  func evaluate() throws -> [String] {
    var results = [String]()
    var failed = [String]()
    var metrics = summaries
    for (path, detail) in lines {
      metrics[path] = Counts(count: detail.count, covered: detail.values.filter { $0 }.count)
    }
    let missing = paths.subtracting(metrics.keys)
    try require(missing.isEmpty, "計測結果がありません。\(missing.sorted().joined(separator:", "))")
    let required = paths.filter { !matches($0, policy.exclude ?? []) }
    var remaining = required
    for group in policy.groups {
      let selected = required.filter {
        matches($0, group.include) && !matches($0, group.exclude ?? [])
      }
      try require(
        !group.name.isEmpty && (0...100).contains(group.minimum) && !selected.isEmpty,
        "領域の指定を確認してください。\(group.name)")
      remaining.subtract(selected)
      let values = selected.compactMap { metrics[$0] }
      let total = values.reduce(0) { $0 + $1.count }
      let hit = values.reduce(0) { $0 + $1.covered }
      let rate = Double(hit) * 100 / Double(total)
      let line =
        "\(group.name) \(hit)/\(total)  \(String(format:"%.2f",rate))%  下限 \(group.minimum)%"
      results.append(line)
      if rate < group.minimum { failed.append(line) }
    }
    try require(remaining.isEmpty, "未分類の計測対象があります。\(remaining.sorted().joined(separator:", "))")
    try require(failed.isEmpty, "カバレッジが下限に届きません。\n" + results.joined(separator: "\n"))
    return results
  }
}
