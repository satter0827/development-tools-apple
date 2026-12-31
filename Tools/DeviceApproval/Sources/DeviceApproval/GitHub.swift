import Foundation

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

@MainActor
struct GitHub {
  typealias Send = @MainActor (URLRequest) async throws -> (Data, Int)
  let appID: Int
  let send: Send

  static func transport(_ request: URLRequest) async throws -> (Data, Int) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    let session = URLSession(
      configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let (body, response) = try await session.data(for: request)
    return (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
  }

  private func request(
    _ method: String, _ path: String, _ credential: String, _ expected: Int,
    body: [String: Any]? = nil
  ) async throws -> Data {
    guard let url = URL(string: "https://api.github.com/\(path)") else {
      throw ApprovalError("登録先が不正です。")
    }
    var request = URLRequest(url: url, timeoutInterval: 20)
    request.httpMethod = method
    request.setValue("Bearer \(credential)", forHTTPHeaderField: "Authorization")
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (result, status) = try await send(request)
    guard status == expected else {
      throw ApprovalError("GitHubから期待した応答がありません（HTTP \(status)）。登録状況を確認してください。")
    }
    return result
  }

  func jwt(at now: Date, sign: (Data) throws -> Data) throws -> String {
    func encode(_ data: Data) -> String {
      data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    let timestamp = Int(now.timeIntervalSince1970)
    let header = Data(#"{"alg":"RS256","typ":"JWT"}"#.utf8)
    let payload = try JSONSerialization.data(withJSONObject: [
      "iat": timestamp - 60, "exp": timestamp + 300, "iss": String(appID),
    ])
    let message = "\(encode(header)).\(encode(payload))"
    let signature = try sign(Data(message.utf8))
    return "\(message).\(encode(signature))"
  }

  private struct Installation: Decodable {
    let id: Int
    let appId: Int
    let permissions: [String: String]
  }

  private struct Token: Decodable {
    struct Repository: Decodable {
      let id: Int
      let fullName: String
    }
    let token: String
    let permissions: [String: String]
    let repositories: [Repository]?
  }

  private struct Check: Decodable {
    struct Provider: Decodable { let id: Int }
    let id: Int
    let app: Provider
    let name: String
    let headSha: String
    let externalId: String
    let status: String
    let conclusion: String
  }

  func register(_ approval: Approval, sign: (Data) throws -> Data) async throws -> Int {
    let candidate = approval.candidate
    let auth = try jwt(at: Date(), sign: sign)
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let installation = try await decoder.decode(
      Installation.self,
      from:
        request("GET", "repos/\(candidate.repository)/installation", auth, 200))
    let allowed = ["checks": "write", "metadata": "read"]
    func restricted(_ permissions: [String: String]) -> Bool {
      permissions == allowed || permissions == ["checks": "write"]
    }
    guard installation.appId == appID, installation.id > 0, restricted(installation.permissions)
    else { throw ApprovalError("実機承認専用のGitHub Appと権限を確認してください。") }
    let token = try await decoder.decode(
      Token.self,
      from: request(
        "POST", "app/installations/\(installation.id)/access_tokens", auth, 201,
        body: ["repository_ids": [candidate.repositoryId], "permissions": ["checks": "write"]]))
    func revoke() async throws {
      _ = try await request("DELETE", "installation/token", token.token, 204)
    }

    let check: Check
    do {
      guard !token.token.isEmpty, restricted(token.permissions),
        let repositories = token.repositories, repositories.count == 1,
        repositories[0].id == candidate.repositoryId,
        repositories[0].fullName == candidate.repository
      else { throw ApprovalError("登録先か一時トークンの権限が一致しません。") }
      let record = approval.summary.split(separator: "\n").map { "    " + $0 }.joined(
        separator: "\n")
      let response = try await request(
        "POST", "repos/\(candidate.repository)/check-runs", token.token,
        201,
        body: [
          "name": "device-approval", "external_id": candidate.externalId,
          "head_sha": candidate.head,
          "status": "completed", "conclusion": "success",
          "output": ["title": "実機確認に合格しました", "summary": record],
        ])
      check = try decoder.decode(Check.self, from: response)
      guard check.id > 0, check.app.id == appID, check.name == "device-approval",
        check.headSha == candidate.head, check.externalId == candidate.externalId,
        check.status == "completed", check.conclusion == "success"
      else { throw ApprovalError("登録結果が候補と一致しません。GitHubで内容を確認してください。") }
    } catch {
      try await revoke()
      throw error
    }
    do {
      try await revoke()
    } catch {
      throw ApprovalError("承認 \(check.id) は登録済みです。一時トークンの失効を確認できません。")
    }
    return check.id
  }
}
