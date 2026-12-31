import Foundation
import Testing

@testable import DevelopmentTools

@Test(arguments: [true, false])
func releaseBundleRejectsUnsafeArtifacts(_ mac: Bool) throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString, isDirectory: true)
  let app = root.appendingPathComponent("Example.app")
  let contents = mac ? app.appendingPathComponent("Contents") : app
  let dir = mac ? contents.appendingPathComponent("MacOS") : contents
  let symbols = root.appendingPathComponent("Example.app.dSYM")
  let file = dir.appendingPathComponent("Example")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let plist = try PropertyListEncoder().encode(["CFBundleExecutable": "Example"])
  try plist.write(to: contents.appendingPathComponent("Info.plist"))
  try Data("sample".utf8).write(to: file)
  try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
  var section = "sectname __text"
  let first = UUID().uuidString
  let second = UUID().uuidString
  let ids = "UUID: \(first) (arm64) Example\nUUID: \(second) (x86_64) Example"
  var symbolIDs = ids
  var size = "0x2"
  let tool = ReleaseBundle { cmd in
    let dwarf = cmd.last?.contains(".dSYM/") == true
    if cmd[1] == "dwarfdump" { return Data((dwarf ? symbolIDs : ids).utf8) }
    if dwarf {
      let bytes = cmd.contains("x86_64") ? size : "0x30"
      return Data("sectname __debug_info\n segname __DWARF\n size \(bytes)".utf8)
    }
    return Data(section.utf8)
  }
  let args = ["verify-bundle", app.path, symbols.path]
  #expect(try Command.run(args, read: tool.read) == 0)
  for value in ["0x0000", "invalid"] {
    size = value
    #expect(throws: Failure.self) { try tool.verify(app: app, symbols: symbols) }
  }
  #expect(!ReleaseBundle.hasDebugInfo(["sectname __debug_line", "size 0xff"]))
  size = "0x20"
  for value in ["UUID: \(first) (arm64) Example", "UUID: wrong", ids + "\n" + ids] {
    symbolIDs = value
    #expect(throws: Failure.self) { try tool.verify(app: app, symbols: symbols) }
  }
  for unsafe in ["__llvm_covmap", "__llvm_prf_cnts"] {
    section = "sectname __text\nsectname " + unsafe
    #expect(throws: Failure.self) { try tool.verify(app: app, symbols: nil) }
  }
  section = "sectname __text"
  try Data("/Users/example/source".utf8).write(to: file)
  #expect(throws: Failure.self) { try tool.verify(app: app, symbols: nil) }
  try Data().write(to: app.appendingPathComponent("secret.P12"))
  #expect(throws: Failure.self) { try tool.verify(app: app, symbols: nil) }
  #expect(ReleaseBundle.isPrivate("dir/.env.test"))
  #expect(!ReleaseBundle.isPrivate("embedded.mobileprovision"))
}
