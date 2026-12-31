import Foundation
import Testing

@testable import DeviceApproval

private func sample(attempt: Int = 1, changes: [String: Any] = [:]) throws -> Candidate {
  let base = String(repeating: "a", count: 40)
  let head = String(repeating: "b", count: 40)
  let target = try Target(repository: "sample/product", pr: 5)
  var record: [String: Any] = [
    "repository": target.repository, "repository_id": 123, "pr": target.pr, "head": head,
    "base": base,
    "version": "1.0.0", "build": "2", "run_id": 8, "attempt": attempt,
    "external_id": "123:5:\(base):\(head):8:\(attempt)",
  ]
  record.merge(changes) { _, new in new }
  return try Candidate.read(JSONSerialization.data(withJSONObject: record), for: target)
}

@Test
func rejectOtherTargetsAndRecords() throws {
  for repository in ["sample/..", "sample/product/extra", "a/b?query", "a/b\n", "-/a%2f"] {
    #expect(throws: ApprovalError.self) { try Target(repository: repository, pr: 1) }
  }
  let changes: [[String: Any]] = [
    ["repository": "other/product"], ["pr": 2], ["repository_id": 9], ["run_id": 0],
    ["external_id": "another"], ["base": "wrong"], ["version": "1.0.0\n"], ["build": "0"],
  ]
  for change in changes {
    #expect(throws: ApprovalError.self) { try sample(changes: change) }
  }
  #expect(throws: ApprovalError.self) { try AppKey.privateKey(Data("invalid".utf8)) }
}

@Test
func displayAndRecheckBeforeSigning() throws {
  let candidate = try sample()
  var reads = 0
  var inputs = ["Phone", "OS 1", "起動と保存に合格", "承認"]
  var shown = [String]()
  let approval = try Approval.prepare(
    readCandidate: {
      reads += 1
      return candidate
    },
    ask: { _ in inputs.removeFirst() }, display: { shown.append($0) })
  #expect(reads == 2)
  #expect(shown == [candidate.summary, approval.summary])
  #expect(approval.summary.contains("起動と保存に合格"))
  #expect(approval.summary.contains(candidate.head))
  #expect(approval.summary.contains(candidate.base))
}

@Test
func noApprovalOnChangedAttemptCancellationOrMissingRecord() throws {
  let candidate = try sample()
  let replacement = try sample(attempt: 2)
  for inputs in [
    ["Phone", "OS", "合格", "承認"],
    ["Phone", "OS", "合格", "中止"],
    ["Phone", "OS", "    ", "承認"],
    ["Phone", "OS", "合格\n他の対象", "承認"],
  ] {
    var answers = inputs
    var reads = [candidate, replacement]
    #expect(throws: ApprovalError.self) {
      try Approval.prepare(
        readCandidate: { reads.removeFirst() }, ask: { _ in answers.removeFirst() },
        display: { _ in })
    }
    #expect(reads.isEmpty == (inputs[2] == "合格" && inputs[3] == "承認"))
  }
}

@MainActor
@Test
func jwtUsesShortValidityAndBase64URL() throws {
  let github = GitHub(appID: 77) { _ in throw ApprovalError("unexpected request") }
  let encoded = try github.jwt(at: Date(timeIntervalSince1970: 3600)) { input in
    let pieces = String(decoding: input, as: UTF8.self).split(separator: ".")
    let header = try #require(Data(base64Encoded: String(pieces[0])))
    #expect(String(decoding: header, as: UTF8.self).contains("RS256"))
    var claims = String(pieces[1])
    while !claims.count.isMultiple(of: 4) { claims += "=" }
    let decoded = try #require(Data(base64Encoded: claims))
    let values = try #require(JSONSerialization.jsonObject(with: decoded) as? [String: Any])
    #expect(values["iss"] as? String == "77")
    #expect(values["iat"] as? Int == 3540)
    #expect(values["exp"] as? Int == 3900)
    return Data([0xfb, 0xff])
  }
  #expect(encoded.hasSuffix(".-_8"))
}

@MainActor
@Test(arguments: ["success", "app", "scope", "repository", "response", "revoke", "auth"])
func registerOnlyOneCheckOnApprovedTarget(_ scenario: String) async throws {
  let approval = Approval(candidate: try sample(), summary: "検査結果")
  var calls = [String]()
  let github = GitHub(appID: 77) { request in
    #expect(request.url?.scheme == "https")
    #expect(request.url?.host == "api.github.com")
    let command = "\(request.httpMethod ?? "") \(request.url?.path ?? "")"
    calls.append(command)
    func reply(_ json: [String: Any], _ status: Int) throws -> (Data, Int) {
      (try JSONSerialization.data(withJSONObject: json), status)
    }
    switch command {
    case "GET /repos/sample/product/installation":
      var permissions = ["checks": "write", "metadata": "read"]
      if scenario == "app" { permissions["contents"] = "write" }
      return try reply(["id": 4, "app_id": 77, "permissions": permissions], 200)
    case "POST /app/installations/4/access_tokens":
      let body = try #require(
        JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
      #expect(body["permissions"] as? [String: String] == ["checks": "write"])
      #expect(body["repository_ids"] as? [Int] == [123])
      let repository = scenario == "repository" ? "sample/other" : "sample/product"
      var permissions = ["checks": "write"]
      if scenario == "scope" { permissions["pull_requests"] = "write" }
      return try reply(
        [
          "token": "example", "permissions": permissions,
          "repositories": [["id": 123, "full_name": repository]],
        ], 201)
    case "POST /repos/sample/product/check-runs":
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer example")
      var body = try #require(
        JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
      #expect(body["name"] as? String == "device-approval")
      #expect(body["head_sha"] as? String == approval.candidate.head)
      #expect(body["external_id"] as? String == approval.candidate.externalId)
      #expect(body["conclusion"] as? String == "success")
      #expect((body["output"] as? [String: String])?["summary"] == "    検査結果")
      body["id"] = 55
      body["app"] = ["id": scenario == "response" ? 3 : 77]
      return try reply(body, 201)
    case "DELETE /installation/token":
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer example")
      return (Data(), scenario == "revoke" ? 500 : 204)
    default: throw ApprovalError("unexpected request")
    }
  }
  do {
    let id = try await github.register(approval) { _ in
      if scenario == "auth" { throw ApprovalError("cancel") }
      return Data([1])
    }
    #expect(scenario == "success")
    #expect(id == 55)
  } catch let error as ApprovalError {
    #expect(scenario != "success")
    if scenario == "revoke" { #expect(error.message.contains("登録済み")) }
  }
  if scenario == "auth" {
    #expect(calls.isEmpty)
  } else if scenario == "app" {
    #expect(calls.count == 1)
  } else {
    #expect(calls.last == "DELETE /installation/token")
    #expect(calls.count == (["scope", "repository"].contains(scenario) ? 3 : 4))
  }
}
