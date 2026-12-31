import Foundation

struct ReleaseBundle {
  var read: ([String]) throws -> Data = output

  private func lines(_ command: [String]) throws -> [String] {
    let data = try read(["xcrun"] + command)
    guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
      throw Failure("配布物の解析結果が空か、不正です。")
    }
    return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
  }

  func identifiers(_ url: URL) throws -> [String: UUID] {
    var result = [String: UUID]()
    for line in try lines(["dwarfdump", "--uuid", url.path]) where line.hasPrefix("UUID:") {
      let fields = line.split(whereSeparator: \.isWhitespace)
      guard fields.count >= 3, let uuid = UUID(uuidString: String(fields[1])),
        fields[2].first == "(", fields[2].last == ")"
      else {
        throw Failure("配布物のUUIDを読み取れません。")
      }
      let arch = String(fields[2].dropFirst().dropLast())
      try require(!arch.isEmpty && result[arch] == nil, "配布物のアーキテクチャを一意に特定できません。")
      result[arch] = uuid
    }
    try require(!result.isEmpty, "配布物のUUIDがありません。")
    return result
  }

  static func hasDebugInfo(_ lines: [String]) -> Bool {
    var section = false
    for row in lines {
      if row.hasPrefix("sectname ") { section = row == "sectname __debug_info" }
      if section && row.hasPrefix("size ") {
        let size = row.dropFirst(5).trimmingCharacters(in: .whitespaces)
        return size.hasPrefix("0x") && (UInt64(size.dropFirst(2), radix: 16) ?? 0) > 0
      }
    }
    return false
  }

  static func isPrivate(_ path: String) -> Bool {
    let name = (path as NSString).lastPathComponent.lowercased()
    return name == ".env" || name.hasPrefix(".env.") || name.contains(".keychain")
      || [
        ".p8", ".p12", ".pfx", ".pem", ".key", ".xcconfig", ".profraw", ".profdata", ".log",
        ".jsonl",
      ]
      .contains { name.hasSuffix($0) }
  }

  func verify(app: URL, symbols: URL?) throws {
    let files = try FileManager.default.subpathsOfDirectory(atPath: app.path)
    try require(!files.contains(where: Self.isPrivate), "アプリに認証情報や検査用のファイルが含まれています。")
    let mac = files.contains("Contents/Info.plist")
    let plist = app.appendingPathComponent(mac ? "Contents/Info.plist" : "Info.plist")
    let metadata = try PropertyListSerialization.propertyList(
      from: Data(contentsOf: plist), format: nil)
    guard let info = metadata as? [String: Any], let name = info["CFBundleExecutable"] as? String,
      !name.isEmpty, name != ".", name != "..", !name.contains("/")
    else {
      throw Failure("配布物の実行ファイル名を確認してください。")
    }
    let executable = (mac ? app.appendingPathComponent("Contents/MacOS") : app)
      .appendingPathComponent(name)
    try require(
      executable.resolvingSymlinksInPath().path.hasPrefix(app.resolvingSymlinksInPath().path + "/")
        && FileManager.default.isExecutableFile(atPath: executable.path), "アプリ内の実行ファイルを確認してください。")
    let sections = try lines(["otool", "-arch", "all", "-l", executable.path])
    try require(sections.contains("sectname __text"), "実行可能なコードがありません。")
    try require(
      !sections.contains {
        $0.hasPrefix("sectname __llvm_prf") || $0.hasPrefix("sectname __llvm_cov")
      }, "配布物にカバレッジ計測用の処理が残っています。")
    let binary = try Data(contentsOf: executable, options: .mappedIfSafe)
    for marker in ["/Users/", "/home/", "/Volumes/workspace/", "/private/var/folders/"] {
      try require(binary.range(of: Data(marker.utf8)) == nil, "実行ファイルに開発環境のパスが残っています。")
    }
    guard let symbols else { return }
    let dwarf = symbols.appendingPathComponent("Contents/Resources/DWARF").appendingPathComponent(
      name)
    let expected = try identifiers(executable)
    let actual = try identifiers(dwarf)
    try require(expected == actual, "実行ファイルとdSYMのアーキテクチャまたはUUIDが一致しません。")
    for arch in expected.keys.sorted() {
      let rows = try lines(["otool", "-arch", arch, "-l", dwarf.path])
      try require(Self.hasDebugInfo(rows), "\(arch) のdSYMにデバッグ情報がありません。")
    }
  }
}
