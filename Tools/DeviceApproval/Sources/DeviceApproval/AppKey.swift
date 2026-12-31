import Foundation
import LocalAuthentication
import Security

struct AppKey {
  let appID: Int

  private var query: [CFString: Any] {
    [
      kSecClass: kSecClassKey,
      kSecAttrKeyType: kSecAttrKeyTypeRSA,
      kSecAttrKeyClass: kSecAttrKeyClassPrivate,
      kSecAttrApplicationTag: Data("device-approval.github.\(appID)".utf8),
      kSecUseDataProtectionKeychain: true,
    ]
  }

  static func privateKey(_ pem: Data) throws -> SecKey {
    let lines = String(decoding: pem, as: UTF8.self).split(whereSeparator: \.isNewline)
    guard lines.first == "-----BEGIN RSA PRIVATE KEY-----",
      lines.last == "-----END RSA PRIVATE KEY-----",
      let der = Data(base64Encoded: lines.dropFirst().dropLast().joined()),
      let key = SecKeyCreateWithData(
        der as CFData,
        [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
          as CFDictionary,
        nil
      ), SecKeyGetBlockSize(key) >= 256
    else { throw ApprovalError("GitHub AppのRSA秘密鍵を確認してください。") }
    return key
  }

  func store(_ file: String) throws {
    let descriptor = open(file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard descriptor >= 0 else { throw ApprovalError("鍵ファイルを開けません。") }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { try? handle.close() }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_uid == getuid(), info.st_mode & 0o077 == 0, info.st_size < 65_536,
      let data = try handle.read(upToCount: 65_536)
    else { throw ApprovalError("所有者本人だけが読める通常ファイルを指定してください。") }
    let key = try Self.privateKey(data)
    guard
      let access = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil
      )
    else { throw ApprovalError("本人確認を設定できません。") }
    var attributes = query
    attributes[kSecAttrLabel] = "Device Approval \(appID)"
    attributes[kSecAttrAccessControl] = access
    attributes[kSecValueRef] = key
    let status = SecItemAdd(attributes as CFDictionary, nil)
    guard status == errSecSuccess else {
      throw ApprovalError("鍵を登録できません。署名と同じIDの既存の鍵を確認してください（\(status)）。")
    }
  }

  func sign(
    _ data: Data, candidate: Candidate,
    read: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching
  ) throws -> Data {
    let context = LAContext()
    defer { context.invalidate() }
    context.localizedReason = "\(candidate.repository) #\(candidate.pr) の実機承認に署名します。"
    var attributes = query
    attributes[kSecUseAuthenticationContext] = context
    attributes[kSecReturnRef] = true
    var result: CFTypeRef?
    let status = read(attributes as CFDictionary, &result)
    guard status == errSecSuccess, let result, CFGetTypeID(result) == SecKeyGetTypeID() else {
      throw ApprovalError("鍵を使用できません。登録状況と本人確認を確かめてください（\(status)）。")
    }
    let key = result as! SecKey
    guard
      let signature = SecKeyCreateSignature(
        key, .rsaSignatureMessagePKCS1v15SHA256, data as CFData, nil)
    else { throw ApprovalError("署名できません。") }
    return signature as Data
  }
}
