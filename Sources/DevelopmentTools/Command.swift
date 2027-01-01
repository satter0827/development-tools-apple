import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

struct Failure: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

func require(_ condition: Bool, _ message: String) throws {
  if !condition { throw Failure(message) }
}

func output(_ arguments: [String]) throws -> Data {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = arguments
  let pipe = Pipe()
  process.standardOutput = pipe
  try process.run()
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  try require(
    process.terminationStatus == 0, "\(arguments.prefix(2).joined(separator: " ")) に失敗しました。")
  return data
}

@main
enum Command {
  static let help = """
    apple-tools with-simulator -- <command> [arguments...]
    apple-tools docs
    apple-tools coverage <policy.json> <report> [...]
    apple-tools verify-tests <result.xcresult> <required.txt> <configuration> <platform>
    apple-tools verify-bundle <app> [symbols.dSYM]
    """
  static func main() {
    do {
      exit(try run(Array(CommandLine.arguments.dropFirst())))
    } catch {
      FileHandle.standardError.write(Data("apple-tools: \(error)\n".utf8))
      exit(1)
    }
  }
  static func run(_ args: [String], read: @escaping ([String]) throws -> Data = output) throws
    -> Int32
  {
    switch args.first {
    case "with-simulator" where args.count > 2 && args[1] == "--":
      return try Simulator().run(Array(args.dropFirst(2)))
    case "coverage" where args.count >= 3:
      let policy = try JSONDecoder().decode(
        Policy.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
      var coverage = try Coverage(
        policy: policy, files: trackedFiles(),
        root: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
      for path in args.dropFirst(2) {
        try coverage.ingest(Data(contentsOf: URL(fileURLWithPath: path)))
      }
      for line in try coverage.evaluate() { print(line) }
    case "verify-bundle" where args.count == 2 || args.count == 3:
      try ReleaseBundle(read: read).verify(
        app: URL(fileURLWithPath: args[1]),
        symbols: args.count == 3 ? URL(fileURLWithPath: args[2]) : nil)
    case "verify-tests" where args.count == 5:
      let get = ["xcrun", "xcresulttool", "get"]
      let results = get + ["test-results"]
      let path = ["--path", args[1]]
      let report = try JSONDecoder().decode(
        TestReport.self, from: read(results + ["tests"] + path))
      let total = try report.verify(String(contentsOfFile: args[2], encoding: .utf8))
      let summary = try read(results + ["summary"] + path)
      try JSONDecoder().decode(TestSummary.self, from: summary).verify(
        count: total, configuration: args[3], platform: args[4],
        simulator: ProcessInfo.processInfo.environment["SIMULATOR_ID"]
      ) {
        try TestAction.verify(
          summary: summary, schema: read(results + ["summary", "--schema"])
        ) {
          try read(get + ["log", "--type", "action"] + path)
        }
      }
      print("テスト合格", total)
    case "docs" where args.count == 1:
      try Documentation.verify(trackedFiles()) { try String(contentsOfFile: $0, encoding: .utf8) }
    case "--help", "-h": print(help)
    default: throw Failure(help)
    }
    return 0
  }
}
