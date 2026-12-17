import Core
import SwiftUI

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
    case .google: "https://storage.googleapis.com/bucket/folder/"
    }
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
    password = ""
    token = ""
    authorization = nil
  }
  func store(folder: Bool = false) throws -> CloudStore {
    if let authorization {
      try check(provider == .google && authorization.expires > Date(), "Sign in to Google again.")
    }
    let endpoint = try CloudStore(
      address: address, username: username, password: authorization?.token ?? password,
      provider: provider, region: region, token: token)
    return try folder || selected.isEmpty ? endpoint : endpoint.object(named: selected)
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
        .onChange(of: form.address) {
          if form.provider != .google { form.forgetCredentials() }
          form.list = nil
          form.selected = ""
        }
      switch form.provider {
      case .s3:
        HStack {
          TextField("Access key ID", text: $form.username)
          SecureField("Secret access key", text: $form.password)
        }
        HStack {
          TextField("Region", text: $form.region)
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
            Button("Sign in with Google…", action: login)
            SecureField("Or enter an access token", text: $form.password)
          }
        }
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
