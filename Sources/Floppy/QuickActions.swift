import Core
import SwiftUI

// Rank only the space the helper can account for. An explicit choice still goes
// through offload's source checks, independent readback and final confirmation.
struct CloudFit: Identifiable {
  let account: DriveAccount
  let free: Int64?
  enum Block: String {
    case offline = "Offline"
    case disconnected = "Connect Cloud Drive"
    case busy = "Wait for Cloud Drive"
    case pending = "Wait for pending saves"
    case access = "Check account access in Cloud Drive"
    case saves = "Resolve the save issue first"
    case stale = "Refresh space in Cloud Drive"
    case unknown = "Space unavailable"
    case full = "Too little space"
    case invalid = "Invalid file size"
  }
  let block: Block?
  var fits: Bool { block == nil }
  var id: UUID { account.id }

  static func reserve(_ size: Int64) -> Int64 {
    RoomEstimate.reserve(size)
  }

  static func total(_ items: [Item]) -> Int64 {
    var total: Int64 = 0
    for file in items {
      let sum = total.addingReportingOverflow(file.size)
      guard file.size > 0, !sum.overflow else { return 0 }
      total = sum.partialValue
    }
    return total
  }

  static func ranked(_ accounts: [DriveAccount], size: Int64, report: DriveActivity?,
                     blocked: Block? = nil) -> [Self] {
    accounts.filter { $0.provider != .folder }.map { account -> Self in
      func unavailable(_ reason: Block) -> Self {
        Self(account: account, free: nil, block: reason)
      }
      if let blocked { return unavailable(blocked) }
      guard size > 0 else { return unavailable(.invalid) }
      guard let report else { return unavailable(.unknown) }
      guard report.pending == 0, report.uploading == 0, report.retrying == 0
      else { return unavailable(.pending) }
      // Save holds and listing denials follow the persistent account. Quotas
      // belong to a particular credential, which changes on reauthorization.
      let id = account.id.uuidString
      guard report.denied?[id] != true else { return unavailable(.access) }
      guard report.issues?[id] == nil else { return unavailable(.saves) }
      guard let space = report.space[account.remote] else { return unavailable(.unknown) }
      guard space.stale != true, let measured = space.measured, (-330...0).contains(measured.timeIntervalSinceNow)
      else { return unavailable(.stale) }
      guard let free = space.free, free >= 0, free <= (space.total ?? Int64.max)
      else { return unavailable(.unknown) }
      return Self(account: account, free: free, block: free - size >= reserve(size) ? nil : .full)
    }.sorted { left, right in
      if left.free != right.free { return (left.free ?? -1) > (right.free ?? -1) }
      if left.account.name != right.account.name { return left.account.name < right.account.name }
      return left.id.uuidString < right.id.uuidString
    }
  }
}

extension CloudHub {
  func fits(for file: Item) -> [CloudFit] { fits(size: file.size) }

  func fits(size: Int64) -> [CloudFit] {
    let block: CloudFit.Block?
    if !online { block = .offline }
    else if !connected { block = .disconnected }
    else if pending != 0 { block = .pending }
    else if busy != nil || indexing || refreshing { block = .busy }
    else { block = nil }
    return CloudFit.ranked(accounts, size: size, report: activity, blocked: block)
  }
}

struct CloudSuggestion: View {
  let file: Item
  let disk: DiskHeadroom
  let open: () -> Void
  @ObservedObject private var hub = CloudHub.shared
  @EnvironmentObject private var model: Model

  var body: some View {
    let best = hub.choices([file], model: model, scope: model.roomScope, move: true).first
    return Button(action: open) {
      HStack(spacing: 12) {
        Tile(icon: "icloud.and.arrow.up", color: FloppyStyle.jade, size: 36)
        VStack(alignment: .leading, spacing: 3) {
          Text(best?.allowed == true ? "Review a move to " + (best?.account.name ?? "") : "Compare cloud space")
            .font(.headline).lineLimit(1)
          Text(file.name + (file.used == nil ? " · last used unknown" : " · unused for 90+ days"))
            .font(.callout).foregroundStyle(FloppyStyle.muted).lineLimit(1).truncationMode(.middle)
          let available = disk.name + " · " + bytes(disk.free) + " free"
          let potential = "Up to " + bytes(model.ideas.candidateBytes) + " more after emptying Trash"
          ViewThatFits(in: .horizontal) {
            Text(available + " · " + potential).fixedSize()
            VStack(alignment: .leading, spacing: 3) {
              Text(available).lineLimit(1).truncationMode(.middle)
              Text(potential).fixedSize(horizontal: false, vertical: true)
            }
          }.font(.callout).foregroundStyle(FloppyStyle.muted)
        }
        Spacer(minLength: 0)
        Label("Quick Actions", systemImage: "circle.hexagongrid").fontWeight(.medium)
          .foregroundStyle(FloppyStyle.link).fixedSize()
      }.padding(13).contentShape(Rectangle())
    }.buttonStyle(RowButton(radius: 14)).card(14).help(file.url.path)
  }
}

struct QuickActions: View {
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var m: Model
  @ObservedObject var hub: CloudHub
  let file: Item
  var selection: [Item] = []
  let perform: (Action) -> Void
  private var batch: [Item] { selection.isEmpty ? [file] : selection }
  private var root: URL? { FileTools.root(batch, model: m) }
  @Local private var copied: String?
  @Local private var exporting = false

  private var local: Bool {
    batch.allSatisfy { item in
      item.readyToOrganize && !m.managedRoots.contains { item.url.pathComponents.starts(with: $0.pathComponents) }
    }
  }

  enum Action { case copy, inspect, cloud, offload(DriveAccount) }

  private func button(_ name: String, _ symbol: String, _ slot: Int,
                      _ action: @escaping () -> Void) -> some View {
    let angle = Double(slot) * .pi / 3
    return Button(action: action) {
      VStack(spacing: 5) {
        Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(FloppyStyle.link)
        Text(name).font(.caption.weight(.medium)).lineLimit(1)
      }.frame(width: 84, height: 54)
    }.buttonStyle(RowButton(radius: 15)).glassPlate(15, interactive: true)
      .offset(x: 104 * sin(angle), y: -101 * cos(angle))
  }

  private func pasteboard(_ text: String, message: String) {
    NSPasteboard.general.clearContents()
    copied = NSPasteboard.general.setString(text, forType: .string) ? message : "Copy failed"
  }

  private var wheel: some View {
    ZStack {
      Circle().stroke(FloppyStyle.jade.opacity(0.20), lineWidth: 2).frame(width: 202, height: 202)
      Button { dismiss() } label: {
        VStack(spacing: 4) {
        Image(systemName: FileGlyph.style(file.category).symbol).font(.title)
        Text(bytes(file.size)).font(.callout.weight(.semibold)).monospacedDigit()
      }.frame(width: 93, height: 93)
        .glassDisc(tint: FloppyStyle.selected, interactive: true).foregroundStyle(FloppyStyle.link)
      }.buttonStyle(.plain).help("Close Quick Actions").accessibilityLabel("Close Quick Actions")
      button("Quick Look", "eye", 0) { Preview.shared.show(file.url) }
      button("Finder", "folder", 1) { reveal(file.url) }
      button("Copy path", "link", 2) { pasteboard(file.url.path, message: "Path copied") }
      button("Inspect", "info.circle", 3) { perform(.inspect) }
      if local && FittedJPEG.supports(file) {
        button("Fit image", "photo", 4) { exporting = true }
      } else {
        button("Copy name", "character.cursor.ibeam", 4) { pasteboard(file.name, message: "Name copied") }
      }
      button("Review copy", "doc.on.doc", 5) { perform(.copy) }
    }.frame(width: 276, height: 268)
  }

  private var accounts: some View {
    let scope = root.flatMap { try? RoomPolicy.scope($0) } ?? ""
    let options = hub.choices(batch, model: m, scope: scope, manual: true)
    return VStack(alignment: .leading, spacing: 9) {
      Label("Copy or move to cloud", systemImage: "icloud.and.arrow.up").font(.headline)
      Text("Compare space with " + bytes(CloudFit.reserve(CloudFit.total(batch))) + " left in reserve.")
        .font(.callout).foregroundStyle(FloppyStyle.muted)
      if !selection.isEmpty && root == nil {
        Text("Choose files from one folder or scan a common parent first.").foregroundStyle(FloppyStyle.muted)
      } else if !local {
        Text("Choose a local file outside managed folders.").foregroundStyle(FloppyStyle.muted)
      } else if options.isEmpty {
        Text("Connect a cloud account to compare destinations. Local folders are excluded.")
          .fixedSize(horizontal: false, vertical: true)
      } else if !hub.connected || !hub.online || hub.pending > 0 {
        Text(hub.pending > 0 ? "Wait for pending saves." : "Reconnect Cloud Drive to compare space.")
          .foregroundStyle(FloppyStyle.muted)
      }
      ScrollView {
        VStack(spacing: 7) {
          ForEach(options) { option in
            let top = local && option.id == options.first?.id && option.allowed
            let row = HStack {
              VStack(alignment: .leading, spacing: 3) {
                Text(option.account.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(option.account.provider.rawValue + " · " + (option.reason
                  ?? (bytes(option.available ?? 0) + " free")))
                  .font(.caption).monospacedDigit().lineLimit(2)
              }
              Spacer()
              if top && m.roomPolicy.owners[option.id] == .personal { Text("Fits").font(.caption.weight(.semibold)) }
              if option.allowed && local { Image(systemName: "chevron.forward") }
            }.padding(10).contentShape(Rectangle())
            if option.allowed && local && (selection.isEmpty || root != nil) {
              Button { perform(.offload(option.account)) } label: { row }
                .buttonStyle(RowButton(radius: 12, selected: top && m.roomPolicy.owners[option.id] == .personal)).card(12)
                .disabled(hub.indexing || m.busy != nil)
                .help(option.account.name + " · " + option.account.provider.rawValue)
            } else {
              row.foregroundStyle(FloppyStyle.muted).card(12).accessibilityElement(children: .combine)
            }
          }
        }.padding(2)
      }.scrollBounceBehavior(.basedOnSize)
      Button("Manage Cloud Drive…") { perform(.cloud) }
        .buttonStyle(.plain).foregroundStyle(FloppyStyle.link)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(batch.count == 1 ? file.name : "\(batch.count) files · \(bytes(CloudFit.total(batch)))").font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle)
      HStack {
        Text(file.url.path).foregroundStyle(FloppyStyle.muted).lineLimit(1).truncationMode(.middle)
          .help(file.url.path)
        if let copied { Text(copied).foregroundStyle(FloppyStyle.link).fixedSize() }
      }
      HStack(spacing: 21) {
        if batch.count == 1 { wheel }
        else {
          List(batch) { item in
            Text(item.url.path).lineLimit(2).truncationMode(.middle).help(item.url.path)
          }.listSurface().frame(width: 276)
        }
        Divider()
        accounts
      }.frame(height: 283)
      Divider()
      HStack {
        Text("Keep your original or replace it with a Finder shortcut after verification. Space stays in use until you empty Trash.")
          .foregroundStyle(FloppyStyle.muted).font(.callout).fixedSize(horizontal: false, vertical: true)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }.padding(22).frame(width: 692)
      .sheet(isPresented: $exporting) { ImageExport(file: file).sheetStyle() }
  }
}
