import Foundation

struct ApprovalError: Error, Equatable {
  let message: String

  init(_ message: String) {
    self.message = message
  }
}

struct Target: Equatable {
  let repository: String
  let pr: Int

  init(repository: String, pr: Int) throws {
    guard pr > 0, repository.wholeMatch(of: /[A-Za-z0-9-]+\/[A-Za-z0-9_.-]+/) != nil,
      !repository.hasSuffix("/."), !repository.hasSuffix("/..")
    else { throw ApprovalError("対象のリポジトリ名とPR番号を確認してください。") }
    self.repository = repository
    self.pr = pr
  }
}

struct Candidate: Decodable, Equatable {
  let repository: String
  let repositoryId: Int
  let pr: Int
  let base: String
  let head: String
  let version: String
  let build: String
  let runId: Int
  let attempt: Int
  let externalId: String

  static func read(_ data: Data, for target: Target) throws -> Self {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let value = try decoder.decode(Self.self, from: data)
    guard value.repository == target.repository, value.pr == target.pr,
      value.repositoryId > 0, value.runId > 0, value.attempt > 0,
      value.base.wholeMatch(of: /[a-f0-9]{40}/) != nil,
      value.head.wholeMatch(of: /[a-f0-9]{40}/) != nil,
      value.version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil,
      value.build.wholeMatch(of: /[1-9][0-9]*/) != nil,
      value.externalId
        == "\(value.repositoryId):\(value.pr):\(value.base):\(value.head):\(value.runId):\(value.attempt)"
    else { throw ApprovalError("検査記録と候補が一致しません。") }
    return value
  }

  var summary: String {
    """
    \(repository) #\(pr)  \(version) (ビルド \(build))
    統合先  \(base)
    候補    \(head)
    自動検査  \(runId) (試行 \(attempt))
    """
  }
}

struct Approval {
  let candidate: Candidate
  let summary: String

  static func prepare(
    readCandidate: () throws -> Candidate,
    ask: (String) -> String?,
    display: (String) -> Void
  ) throws -> Self {
    func entry(_ prompt: String) throws -> String {
      guard let value = ask(prompt)?.trimmingCharacters(in: .whitespaces),
        !value.isEmpty, value.count <= 500,
        value.rangeOfCharacter(from: .controlCharacters) == nil,
        value.rangeOfCharacter(from: CharacterSet(charactersIn: "<>@`")) == nil
      else { throw ApprovalError("実機の記録が不足しているか、使用できない文字を含んでいます。") }
      return value
    }
    let initial = try readCandidate()
    display(initial.summary)
    let model = try entry("機種名")
    let os = try entry("OSと版")
    let results = try entry("確認した項目と各結果")
    let record = """
      \(initial.summary)
      実機  \(model)  \(os)
      確認結果  \(results)
      """
    display(record)
    guard ask("全項目に合格し、この記録をGitHubに登録する場合は「承認」と入力してください") == "承認"
    else { throw ApprovalError("登録を中止しました。") }
    guard try readCandidate() == initial else {
      throw ApprovalError("候補か検査結果が変わりました。もう一度実機で確認してください。")
    }
    return Approval(candidate: initial, summary: record)
  }
}
