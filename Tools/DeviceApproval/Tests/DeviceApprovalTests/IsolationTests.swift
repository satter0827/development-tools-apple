import Foundation
import Security
import Testing

@testable import DeviceApproval

private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
  let location = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: location) }
  try body(location)
}

private let record = """
  {
   "repository":"sample/product","repository_id":123,"pr":5,"run_id":8,"attempt":1,
   "head":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","base":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
   "version":"1.0.0","build":"2","external_id":"123:5:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb:8:1"
  }
  """

@Test
func rejectUnreadableUnsafeOrMalformedKeyFilesAndCancelledAuthentication() throws {
  let key = AppKey(appID: 23)
  try withTemporaryDirectory { directory in
    let file = directory.appending(path: "sample")
    #expect(throws: ApprovalError.self) { try key.store(file.path) }
    try Data("invalid".utf8).write(to: file)
    for mode in [0o644, 0o600] {
      try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
      #expect(throws: ApprovalError.self) { try key.store(file.path) }
    }
    let link = directory.appending(path: "link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    #expect(throws: ApprovalError.self) { try key.store(link.path) }
  }
  let target = try Target(repository: "sample/product", pr: 5)
  let candidate = try Candidate.read(Data(record.utf8), for: target)
  var queried = false
  #expect(throws: ApprovalError.self) {
    try key.sign(Data(), candidate: candidate) { query, _ in
      queried = true
      let attributes = query as NSDictionary
      #expect(attributes[kSecUseDataProtectionKeychain] as? Bool == true)
      #expect(attributes[kSecUseAuthenticationContext] != nil)
      return errSecUserCanceled
    }
  }
  #expect(queried)
}

@Test
func onlyReadCandidateFromTheOriginalUnmodifiedToolRevision() throws {
  try withTemporaryDirectory { root in
    @discardableResult
    func git(_ arguments: String...) throws -> String {
      let process = Process()
      let output = Pipe()
      process.currentDirectoryURL = root
      process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
      process.environment = [
        "HOME": root.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1",
      ]
      process.arguments = arguments
      process.standardOutput = output
      try process.run()
      let result = output.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      try #require(process.terminationStatus == 0)
      return String(decoding: result, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
    let script = root.appending(path: "ci/candidate.sh")
    try FileManager.default.createDirectory(
      at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
    let contents = """
      [[ "$1" == sample/product && "$2" == 5 && -z "$GH_TOKEN" && -z "$GITHUB_TOKEN" ]] || exit 1
      cat <<'EOF'
      \(record)
      EOF
      """
    try Data(contents.utf8).write(to: script)
    try git("init", "--quiet")
    try git("add", "ci")
    try git(
      "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm",
      "fixture")
    let checkout = TrustedCheckout(root: root, revision: try git("rev-parse", "HEAD"))
    let target = try Target(repository: "sample/product", pr: 5)
    let candidate = try checkout.candidate(for: target)
    #expect(candidate.repository == target.repository)
    let stale = TrustedCheckout(root: root, revision: candidate.head)
    #expect(throws: ApprovalError("署名時と同じ版の基盤を使用してください。")) {
      try stale.candidate(for: target)
    }
    try Data("exit 0".utf8).write(to: script)
    #expect(throws: ApprovalError("変更のない基盤の作業場所を使ってください。")) {
      try checkout.candidate(for: target)
    }
  }
}

@Test
func requireSignedVersionAndOwnerTerminal() throws {
  let sha = String(repeating: "c", count: 40)
  for (terminal, ci, user, revision) in [
    (false, false, 1, sha), (true, true, 1, sha), (true, false, 0, sha), (true, false, 1, nil),
    (true, false, 1, "wrong"),
  ] {
    #expect(throws: ApprovalError.self) {
      try TrustedCheckout.owner(terminal: terminal, ci: ci, user: uid_t(user), revision: revision)
    }
  }
  let checkout = try TrustedCheckout.owner(terminal: true, ci: false, user: 1, revision: sha)
  #expect(checkout.revision == sha)
  #expect(
    FileManager.default.fileExists(atPath: checkout.root.appending(path: "ci/candidate.sh").path))
}

@MainActor
@Test
func commandUsesOnlyExplicitInputsAndConfirmsBeforeSubmission() async throws {
  var calls = [String]()
  var replies = ["Phone", "OS", "合格", "承認"]
  let command = Command(
    read: { target in
      calls.append("read")
      return try Candidate.read(Data(record.utf8), for: target)
    },
    ask: { _ in replies.removeFirst() },
    display: { _ in },
    store: { key, file in calls.append("import \(key.appID) \(file)") },
    submit: { key, approval in
      calls.append("submit \(key.appID) \(approval.candidate.pr)")
      return 7
    })
  for input in [[], ["approve", "0"], ["--approve", "1"], ["import", "2", "x", "other"]] {
    do {
      try await command.run(input)
      Issue.record("Unexpectedly accepted invalid arguments")
    } catch is ApprovalError {}
  }
  #expect(calls.isEmpty)
  try await command.run(["import", "3", "sample"])
  try await command.run(["approve", "3", "sample/product", "5"])
  #expect(calls == ["import 3 sample", "read", "read", "submit 3 5"])
}
