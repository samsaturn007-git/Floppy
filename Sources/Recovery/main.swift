import Core
import Foundation

do {
  let args = CommandLine.arguments
  guard args.count == 4 else {
    throw Problem("Usage: floppy-recover VAULT KIT OUTPUT_FOLDER|--verify [active versions only]")
  }
  let vault = try Vault(
    URL(fileURLWithPath: args[1]), kit: Kit(file: URL(fileURLWithPath: args[2])))
  let items = vault.entries.filter { $0.deleted == nil }
  for item in items { try vault.verify(item) }
  if args[3] != "--verify" {
    let out = URL(fileURLWithPath: args[3])
    try fm.createDirectory(at: out, withIntermediateDirectories: true)
    let n = try vault.exportBatch(items, to: out)
    print("Restored \(n) files. Matched \(items.count-n) existing checkpoint entries.")
  }
  print("Verified \(items.count) versions.")
} catch {
  FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
  exit(1)
}
