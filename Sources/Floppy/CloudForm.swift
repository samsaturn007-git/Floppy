import Core
import SwiftUI

struct FloppyPrivacyLink: View {
  var body: some View {
    Link("Privacy Policy", destination: URL(string: "https://samsaturn007-git.github.io/privacy.html")!)
      .accessibilityLabel("Floppy Privacy Policy")
  }
}

struct CloudForm {
  var provider = CloudProvider.webDAV
  var address = ""
  var username = ""
  var password = ""
  var region = "us-east-1"
  var token = ""
  var authorization: GoogleAuthorization?
  var list: CloudList?
  var selected = ""

  var placeholder: String {
    switch provider {
    case .webDAV: "https://server.example/dav/folder/"
    case .s3: "https://server.example/bucket/folder/"
    case .google: "gs://bucket/folder/ or a Google Cloud Storage URL"
    }
  }
  private var resolvedAddress: String {
    let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
    if provider == .google && value.hasPrefix("gs://") {
      return "https://storage.googleapis.com/" + value.dropFirst(5)
    }
    return value.contains("://") ? value : "https://" + value
  }

  mutating func addressChanged() {
    if provider != .google { forgetCredentials() }
    list = nil
    selected = ""
    guard provider == .s3, let host = URL(string: resolvedAddress)?.host?.lowercased(),
      let match = host.firstMatch(
        of:
          #/(?:^|\.)s3[.-](?:dualstack\.)?([a-z]{2}(?:-[a-z]+)+-[0-9]+)\.amazonaws\.com(?:\.cn)?$/#)
    else { return }
    region = String(match.1)
  }
  var access: String {
    if authorization != nil { return "Use Google sign-in for this request" }
    if password.isEmpty { return "Anonymous request" }
    switch provider {
    case .webDAV: return "Send credentials to this server"
    case .s3: return "Sign the request for \(region)"
    case .google: return "Send an access token to Google Cloud Storage"
    }
  }
  mutating func forgetCredentials() {
    username = ""
    password = ""
    token = ""
    authorization = nil
  }
  func store(folder: Bool = false) throws -> CloudStore {
    if let authorization {
      try check(provider == .google && authorization.expires > Date(), "Sign in to Google again.")
    }
    let endpoint = try CloudStore(
      address: resolvedAddress, username: username, password: authorization?.token ?? password,
      provider: provider, region: region, token: token)
    return try folder || selected.isEmpty ? endpoint : endpoint.object(named: selected)
  }
}

/// Use the provider's sign-in artwork when packaged. Keep native buttons and
/// accessibility labels even in a standalone SwiftPM build.
struct BrowserSignInButton: View {
  enum Service: String {
    case google = "Google"
    case microsoft = "Microsoft"
    case dropbox = "Dropbox"
    case box = "Box"
  }
  let service: Service
  var action: () -> Void
  @Environment(\.colorScheme) private var scheme
  private var title: String { "Sign in with " + service.rawValue }
  private func asset(_ name: String, _ ext: String) -> NSImage? {
    var url = Bundle.main.url(forResource: name, withExtension: ext)
    #if SWIFT_PACKAGE
      if url == nil { url = Bundle.module.url(forResource: name, withExtension: ext) }
    #endif
    return url.flatMap(NSImage.init(contentsOf:))
  }
  var body: some View {
    Button(action: action) {
      if service == .google,
        let icon = asset(scheme == .dark ? "GoogleDark" : "GoogleLight", "png")
      {
        Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit).frame(
          width: 188, height: 44)
      } else {
        HStack(spacing: 8) {
          if service == .microsoft, let icon = asset("Microsoft", "svg") {
            Image(nsImage: icon).resizable().frame(width: 20, height: 20)
          }
          Text(title).font(.system(size: 14, weight: .medium))
          if service == .box || service == .dropbox {
            Image(systemName: "arrow.up.right").font(.callout).foregroundStyle(.secondary)
          }
        }
        .frame(width: service == .dropbox ? 188 : 206, height: 44)
        .background(
          scheme == .dark ? Color(white: 0.08) : .white, in: RoundedRectangle(cornerRadius: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary, lineWidth: 1))
      }
    }.buttonStyle(.plain).accessibilityLabel(title)
  }
}

struct CloudFields: View {
  @Binding var form: CloudForm
  let sending: Bool
  let browse: () -> Void
  let nextPage: () -> Void
  let login: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Picker("Provider", selection: $form.provider) {
        ForEach(CloudProvider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }
      .onChange(of: form.provider) { form = CloudForm(provider: form.provider) }
      Text(sending ? "Destination folder" : "File URL or folder to browse").font(.callout.bold())
      TextField(form.placeholder, text: $form.address)
        .onChange(of: form.address) { form.addressChanged() }
      switch form.provider {
      case .s3:
        HStack {
          TextField("Access key ID", text: $form.username)
          SecureField("Secret access key", text: $form.password)
        }
        LabeledContent("Region") { TextField("Region", text: $form.region).labelsHidden() }
        DisclosureGroup("Temporary credentials") {
          SecureField("Session token (optional)", text: $form.token)
        }
      case .google:
        HStack {
          if let authorization = form.authorization {
            Label(
              "Google access until "
                + authorization.expires.formatted(date: .omitted, time: .shortened),
              systemImage: "checkmark.circle")
            Spacer()
            Button("Forget Access") {
              form.forgetCredentials()
              form.list = nil
              form.selected = ""
            }
          } else {
            BrowserSignInButton(service: .google, action: login)
            SecureField("Or enter an access token", text: $form.password)
          }
        }
        FloppyPrivacyLink()
      case .webDAV:
        HStack {
          TextField("User (optional)", text: $form.username)
          SecureField("App password", text: $form.password)
        }
      }
      if !sending {
        HStack {
          Button(form.list == nil ? "List Folder…" : "First Page…", action: browse).disabled(
            form.address.isEmpty)
          if let list = form.list {
            if list.names.isEmpty {
              Text("No files on this page.")
            } else {
              Picker("File", selection: $form.selected) {
                Text("Choose a file").tag("")
                ForEach(list.names, id: \.self) { Text($0).tag($0) }
              }.labelsHidden()
            }
          }
        }
        if let list = form.list {
          HStack {
            Text("Page \(list.page) · \(list.names.count) files").foregroundStyle(.secondary)
            Spacer()
            if list.hasNextPage {
              Button("Next Page…", action: nextPage)
            } else if list.truncated {
              Text("For other files, use a direct URL.").font(.caption)
            }
          }
        }
      }
      Text(
        "Use trusted storage with no charges for requests, transfer or space. Leave credentials blank for public reads. Credentials stay in memory for this panel."
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }
}
