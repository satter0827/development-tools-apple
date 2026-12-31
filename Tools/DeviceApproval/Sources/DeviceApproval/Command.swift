import Foundation

@main
@MainActor
struct Command {
  let read: (Target) throws -> Candidate
  let ask: (String) -> String?
  let display: (String) -> Void
  let store: (AppKey, String) throws -> Void
  let submit: (AppKey, Approval) async throws -> Int

  static func main() async {
    do {
      let checkout = try TrustedCheckout.owner(
        terminal: isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1,
        ci: ProcessInfo.processInfo.environment["CI"] != nil, user: getuid(),
        revision: Bundle.main.object(forInfoDictionaryKey: "ToolRevision") as? String)
      let command = Command(
        read: checkout.candidate,
        ask: {
          print($0)
          return readLine()
        },
        display: { print($0) },
        store: { try $0.store($1) },
        submit: { key, approval in
          let github = GitHub(appID: key.appID, send: GitHub.transport)
          return try await github.register(approval) {
            try key.sign($0, candidate: approval.candidate)
          }
        })
      try await command.run(Array(CommandLine.arguments.dropFirst()))
    } catch {
      let message = (error as? ApprovalError)?.message ?? "処理を完了できません。GitHubで対象と登録状況を確認してください。"
      FileHandle.standardError.write(Data((message + "\n").utf8))
      exit(1)
    }
  }

  func run(_ args: [String]) async throws {
    let help = ApprovalError(
      "approve-device import APP_ID FILE.pem\napprove-device approve APP_ID OWNER/REPO PR")
    guard args.count >= 2, let appID = Int(args[1]), appID > 0 else { throw help }
    let key = AppKey(appID: appID)
    if args[0] == "import", args.count == 3 {
      try store(key, args[2])
      display("GitHub App \(appID) の鍵をキーチェーンに登録しました。")
      return
    }
    guard args[0] == "approve", args.count == 4, let pr = Int(args[3]) else { throw help }
    let target = try Target(repository: args[2], pr: pr)
    display("GitHub App \(appID) から承認を登録します。個人情報や端末番号は入力しないでください。")
    let approval = try Approval.prepare(
      readCandidate: { try read(target) }, ask: ask, display: display)
    let id = try await submit(key, approval)
    display("実機の承認 \(id) を登録しました。")
  }
}

struct TrustedCheckout {
  let root: URL
  let revision: String

  func candidate(for target: Target) throws -> Candidate {
    func run(_ binary: String, _ arguments: [String]) throws -> Data {
      let process = Process()
      let output = Pipe()
      process.executableURL = URL(fileURLWithPath: binary)
      process.arguments = arguments
      process.currentDirectoryURL = root
      process.environment = [
        "PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin",
        "HOME": NSHomeDirectory(),
        "GH_HOST": "github.com",
        "GH_NO_UPDATE_NOTIFIER": "1",
        "GH_PROMPT_DISABLED": "1",
      ]
      process.standardInput = FileHandle.nullDevice
      process.standardOutput = output
      try process.run()
      let data = output.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard process.terminationStatus == 0 else { throw ApprovalError("候補の検査記録を確認できません。") }
      return data
    }
    let head = try run("/usr/bin/git", ["rev-parse", "--verify", "HEAD"])
    guard String(decoding: head, as: UTF8.self) == revision + "\n" else {
      throw ApprovalError("署名時と同じ版の基盤を使用してください。")
    }
    let changes = try run(
      "/usr/bin/git", ["status", "--porcelain", "--", "ci", "Tools/DeviceApproval"])
    guard changes.isEmpty else { throw ApprovalError("変更のない基盤の作業場所を使ってください。") }
    let data = try run("/bin/bash", ["ci/candidate.sh", target.repository, String(target.pr)])
    return try Candidate.read(data, for: target)
  }
}

extension TrustedCheckout {
  static func owner(terminal: Bool, ci: Bool, user: uid_t, revision: String?) throws -> Self {
    guard terminal, !ci, user != 0 else { throw ApprovalError("本人のMacのターミナルから操作してください。") }
    guard let revision, revision.wholeMatch(of: /[a-f0-9]{40}/) != nil else {
      throw ApprovalError("署名した承認用の実行ファイルを使用してください。")
    }
    var root = URL(fileURLWithPath: #filePath)
    for _ in 1...5 { root.deleteLastPathComponent() }
    return Self(root: root, revision: revision)
  }
}
