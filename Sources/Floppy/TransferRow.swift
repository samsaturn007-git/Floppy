import Core
import SwiftUI

struct TransferRow: View {
  let row: CloudPlacement
  @ObservedObject var hub: CloudHub
  @EnvironmentObject private var m: Model
  @Local private var signingIn = false
  private var connected: Bool { hub.connected && hub.online && hub.matchingAccount(row) != nil }
  private var trash: TrashRecord? {
    guard let id = row.trashID else { return nil }
    return m.trashRecords.first { $0.id == id && $0.cloudPath == row.path && $0.original == row.source }
  }
  private var status: String {
    if row.finished {
      if row.trashID == nil { return "Verified online · original kept" }
      return trash == nil ? "Verified online · no pending Trash record" : "Verified online · moved to Trash"
    }
    switch row.issue {
    case .cancelled: return row.mayHaveUploaded ? "Stopped · check both locations" : "Stopped · no upload started"
    case .account: return "Check account and available space"
    case .changed: return "File or exclusions changed · review again"
    case .uncertain: return "Upload unconfirmed · original kept"
    case .checkCopy: return "Couldn’t verify · original kept"
    case .checkTrash: return "Check the shortcut and Trash"
    case .waiting: return connected ? (row.resumable ? "Waiting to resume" : "Waiting to check online copy") : "Waiting for connection"
    case .signIn: return "Sign in again to check the copy"
    case .permission: return "Check folder permissions"
    case .quota: return "Account full · original kept"
    case .revision: return "Online file changed · compare both copies"
    case nil: break
    }
    if row.phase == .retiring { return "Checking move to Trash" }
    if !connected { return "Reconnect \(row.accountName) to continue" }
    if hub.busy == nil { return row.mayHaveUploaded ? "Interrupted · check copy" : "Waiting for review" }
    switch row.phase {
    case .queued: return "Queued"
    case .uploading: return "Uploading"
    case .checking: return "Checking online copy"
    case .verified: return "Verified online"
    case .retiring, .complete: return "Finishing"
    }
  }

  var body: some View {
    if row.phase != .retiring, let date = m.archivePause(row.account)?.until, date > Date() {
      TimelineView(.explicit([Date(), date])) { context in
        content(until: context.date < date ? date : nil)
      }
    } else {
      content(until: nil)
    }
  }

  private func content(until deadline: Date?) -> some View {
    HStack(spacing: 12) {
      Image(systemName: row.finished ? "checkmark.icloud" : "icloud.and.arrow.up")
        .font(.title2).foregroundStyle(row.finished ? FloppyStyle.jade : FloppyStyle.link)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(row.source.name).font(.headline).lineLimit(1).truncationMode(.middle)
          .help(row.source.path)
        Text(row.accountName + " · " + bytes(row.stamp.size) + " · " + status)
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          .help(row.path)
        if row.resumable, let n = row.acknowledgedBytes, n > 0 && n < row.stamp.size {
          ProgressView(value: Double(n), total: Double(row.stamp.size)) {
            Text(bytes(n) + " accepted by the server").font(.caption)
          }.progressViewStyle(.linear).frame(maxWidth: 250)
        }
        if let deadline {
          Label("Account paused until " + deadline.formatted(date: .abbreviated, time: .standard),
                systemImage: "clock")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 0)
      if !row.finished {
        if row.issue == .signIn, let account = hub.matchingAccount(row) {
          Button("Sign In Again…") { signingIn = true }
            .disabled(!hub.online || m.busy != nil || hub.busy != nil || hub.indexing)
            .sheet(isPresented: $signingIn) { AddCloudAccount(hub: hub, repair: account).sheetStyle() }
        } else if row.issue != .changed {
          Button(row.phase == .retiring ? "Check Trash" : row.resumable ? "Resume Upload…" : row.mayHaveUploaded ? "Check Copy" : "Copy & Verify") {
            hub.resumePlacement(row, model: m)
          }.disabled(deadline != nil || !connected || m.busy != nil || hub.busy != nil)
          .help(row.resumable ? "Check the online version and resume the original transfer." : row.mayHaveUploaded ? "Check the existing transfer without uploading or moving files." : "Review this upload. Keep the original.")
        }
        Menu {
          Button("Stop Tracking…", role: .destructive) { hub.stopTracking(row, model: m) }
        } label: { Label("Transfer options", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
        .menuStyle(.borderlessButton).fixedSize().disabled(m.busy != nil || hub.busy != nil)
      } else {
        if let trash {
          Button("Put Back") { m.putBack([trash]) }
            .disabled(!m.idle || m.emptyingTrash || hub.busy != nil)
            .help("Restore the original locally and keep the online copy.")
        }
        Menu("Restore") {
          Button("Restore Copy…") { hub.restorePlacement(row, model: m) }
            .disabled(deadline != nil || !hub.online || hub.matchingAccount(row) == nil)
          if let copy = hub.offlineCopies.first(where: { $0.account == row.account && $0.path == row.relative }) {
            Button("Open offline snapshot") { hub.openOffline(copy) }
          } else if let account = hub.matchingAccount(row) {
            Button("Keep offline…") {
              guard confirm("Keep a verified snapshot?", row.path + "\nUses " + bytes(row.stamp.size)
                + " on this Mac. Later cloud edits stay separate. Floppy checks the offline budget and leaves 1 GiB free.",
                "Keep Offline") else { return }
              hub.keepOffline(DriveFile(account: row.account, relative: row.relative, size: row.stamp.size), in: account)
            }.disabled(deadline != nil || !connected)
          }
        }.fixedSize().disabled(m.busy != nil || hub.busy != nil)
        Button("Show in Finder", systemImage: "folder") {
          reveal(hub.disk.mount.appendingPathComponent(row.path, isDirectory: false))
        }.labelStyle(.iconOnly).disabled(!connected).help(connected ? row.path : "Reconnect \(row.accountName) to show this file.")
      }
    }.padding(.vertical, 6).buttonStyle(.bordered)
  }
}
