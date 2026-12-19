import Core
import Foundation

// A test-only bridge to the same Swift code used by Floppy for Mac.
// Each invocation receives a disposable directory created by interop.js.
let args = CommandLine.arguments
guard args.count == 3 else { exit(2) }
let folder = URL(fileURLWithPath: args[2], isDirectory: true)
let names = ["Zero.txt", "Résumé.txt", "Large.dat"]
func path(_ name: String) -> URL { folder.appendingPathComponent(name) }
if args[1] == "create" {
  let kit = Kit()
  try kit.save(path("Mac.floppykit"))
  let vault = try Vault.create(path("MacVault"), kit: kit)
  var packages = [[String: String]]()
  for name in names {
    let file = path(name)
    try vault.store(file, path: "Documents/" + name, stamp: Stamp(file))
    let package = try FileShare(file: file, stagingIn: folder)
    let stored = try package.save()
    packages.append(["name": name, "object": stored.lastPathComponent, "code": package.code])
  }
  try JSONEncoder().encode(packages).write(to: path("mac.json"), options: .withoutOverwriting)
} else if args[1] == "verify" {
  let vault = try Vault(path("WindowsVault"), kit: Kit(file: path("Windows.floppykit")))
  guard vault.entries.count == names.count else { exit(3) }
  for item in vault.entries {
    let exported = try vault.export(item, to: path("MacOutput"))
    guard try digest(exported) == digest(path(exported.lastPathComponent)) else { exit(4) }
  }
  let packages = try JSONDecoder().decode([[String:String]].self, from: Data(contentsOf: path("windows.json")))
  guard packages.count == names.count else { exit(5) }
  for package in packages {
    let file = try FileShare.open(path(package["object"]!), code: package["code"]!, into: path("MacOutput"))
    guard try digest(file) == digest(path(package["name"]!)) else { exit(6) }
  }
} else { exit(7) }
