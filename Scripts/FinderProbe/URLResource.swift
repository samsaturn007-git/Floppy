import Foundation
#if canImport(FSKit) && compiler(>=6.2)
import FSKit

// FSResource accepts an XPC coder only. Use a private, anonymous endpoint
// without an installed service or a registered filesystem.
@available(macOS 26, *)
@objc private protocol ResourceEndpoint {
  func check(_ resource: FSGenericURLResource, reply: @escaping (Bool) -> Void)
}

@available(macOS 26, *)
private final class ResourceOwner: NSObject, NSXPCListenerDelegate, ResourceEndpoint {
  let account = UUID()
  var mapping: String { "floppy-fixture://account/" + account.uuidString }

  func listener(_ listener: NSXPCListener, shouldAcceptNewConnection peer: NSXPCConnection) -> Bool {
    peer.exportedInterface = NSXPCInterface(with: ResourceEndpoint.self)
    peer.exportedObject = self
    peer.resume()
    return true
  }

  // Only look up existing local identifiers. A URL cannot supply a server,
  // credential, file path or a new account.
  func check(_ resource: FSGenericURLResource, reply: @escaping (Bool) -> Void) {
    reply(resource.url.absoluteString == mapping)
  }
}
#endif

func checkVolumeResource() throws {
  #if canImport(FSKit) && compiler(>=6.2)
  if #available(macOS 26, *) {
    let owner = ResourceOwner()
    let listener = NSXPCListener.anonymous()
    listener.delegate = owner
    listener.resume()
    defer { listener.invalidate() }
    let client = NSXPCConnection(listenerEndpoint: listener.endpoint)
    client.remoteObjectInterface = NSXPCInterface(with: ResourceEndpoint.self)
    client.resume()
    defer { client.invalidate() }
    let remote = client.remoteObjectProxyWithErrorHandler { error in
      print("Resource probe failed", error.localizedDescription)
    } as! ResourceEndpoint
    for value in [owner.mapping, "floppy-fixture://account/" + UUID().uuidString,
                  "floppy-fixture://other@account/" + owner.account.uuidString,
                  owner.mapping + "?other=1", owner.mapping + "/extra", owner.mapping + "#other", "file:///tmp"] {
      let finished = DispatchSemaphore(value: 0)
      remote.check(FSGenericURLResource(url: URL(string: value)!)) { accepted in
        precondition(accepted == (value == owner.mapping))
        finished.signal()
      }
      guard finished.wait(timeout: .now() + 10) == .success else { throw CocoaError(.xpcConnectionInterrupted) }
    }
    print("PASS FSKit URL resource over anonymous XPC, one mapping accepted, six refused, no volume registered")
    return
  }
  #endif
  print("SKIP FSKit URL resource requires macOS 26 and a compatible SDK")
}
