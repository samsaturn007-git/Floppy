import Core
import SwiftUI

private struct QuickAction: View {
  let title: String, detail: String, icon: String, color: Color, go: () -> Void
  @Local private var hovered = false
  var body: some View {
    Button(action: go) {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Tile(icon: icon, color: color, size: 42)
          Spacer()
          Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold))
            .foregroundStyle(hovered ? color : FloppyStyle.muted.opacity(0.65))
        }.padding(.bottom, 9)
        Text(title).font(.system(size: 16, weight: .bold, design: .rounded))
          .foregroundStyle(FloppyStyle.ink).lineLimit(1).minimumScaleFactor(0.8)
        Text(detail).foregroundStyle(FloppyStyle.muted).lineLimit(1).minimumScaleFactor(0.8)
      }.padding(17)
    }.buttonStyle(CardButton())
      .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(color.opacity(hovered ? 0.6 : 0)))
      .onHover { hovered = $0 }
  }
}

struct Overview: View {
  @EnvironmentObject var m: Model
  var attention: Int { m.pending.count + m.interrupted.count }
  func heading(_ title: String) -> some View {
    Text(title).font(.system(size: 19, weight: .bold, design: .rounded))
      .foregroundStyle(FloppyStyle.ink).accessibilityAddTraits(.isHeader)
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 23) {
        StorageBanner()
        VStack(alignment: .leading, spacing: 12) {
          heading("Quick actions")
          HStack(spacing: 14) {
            QuickAction(
              title: "Free up space", detail: "Scan a folder", icon: "sparkles",
              color: FloppyStyle.blue
            ) {
              m.chooseScan()
            }.disabled(m.busy != nil)
            QuickAction(
              title: "Connect a drive", detail: "Add storage or a vault",
              icon: "externaldrive.badge.plus", color: FloppyStyle.violet
            ) {
              m.plan = []
              m.panel = .connect
            }
            QuickAction(
              title: "Restore files", detail: "Recover a copy", icon: "arrow.counterclockwise",
              color: FloppyStyle.mint
            ) {
              m.panel = .restore
            }
          }
        }
        activity
        if !m.pins.isEmpty { OfflineList() }
        if !m.drives.isEmpty {
          VStack(alignment: .leading, spacing: 10) {
            heading("Locations")
            ForEach(m.drives) { d in
              Button {
                m.route = .drive(d.id)
              } label: {
                HStack(spacing: 14) {
                  Tile(
                    icon: d.vault ? "lock.shield" : d.sync ? "cloud" : "externaldrive",
                    color: FloppyStyle.blue)
                  VStack(alignment: .leading) {
                    Text(d.title).bold().lineLimit(1).truncationMode(.middle)
                    Text(d.mode).foregroundStyle(.secondary)
                  }
                  Spacer()
                  if d.connected {
                    let free = d.url.free
                    Text(free < 0 ? "Connected" : bytes(free) + " free")
                  } else {
                    Text("Reconnect").foregroundStyle(.secondary)
                  }
                  Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }.padding(14)
              }.buttonStyle(CardButton())
            }
          }
        }
        HStack {
          Label("Drop files anywhere to review a copy", systemImage: "square.and.arrow.down")
          Spacer()
          Button("Scan sample files") { m.demo() }.buttonStyle(.link).disabled(m.busy != nil)
        }.foregroundStyle(FloppyStyle.muted).padding(.horizontal, 3)
      }.frame(maxWidth: 1050).padding(.horizontal, 26).padding(.vertical, 20)
        .frame(maxWidth: .infinity)
    }
  }

  var activity: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        heading("Recent activity")
        Spacer()
        Button {
          m.route = .page(.activity)
        } label: {
          HStack(spacing: 5) {
            Text("View all")
            Image(systemName: "chevron.right").font(.caption.bold())
          }.foregroundStyle(FloppyStyle.link)
        }.buttonStyle(.plain)
      }
      VStack(spacing: 10) {
        if attention > 0 {
          Button {
            m.route = .page(.activity)
          } label: {
            HStack {
              Label(
                "\(attention) unfinished \(attention == 1 ? "task" : "tasks")",
                systemImage: "exclamationmark.circle.fill"
              ).bold()
              Spacer()
              Text("Review").foregroundStyle(FloppyStyle.link)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
        if m.receipts.isEmpty && attention == 0 {
          HStack(spacing: 15) {
            Image(systemName: "checkmark.shield.fill").font(.system(size: 26))
              .foregroundStyle(FloppyStyle.mint).frame(width: 51, height: 51)
              .background(FloppyStyle.mint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
              Text(m.lastCheck == nil ? "Try a sample restore" : "Recovery test passed")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(FloppyStyle.ink)
              if let check = m.lastCheck {
                Text(
                  "Restored bytes matched · \(check.formatted(date: .omitted, time: .shortened))"
                ).foregroundStyle(FloppyStyle.muted)
              } else {
                Text("Test a copy and restore without touching your files.").foregroundStyle(
                  FloppyStyle.muted
                )
                .fixedSize(horizontal: false, vertical: true)
              }
            }
            Spacer()
            Button(m.lastCheck == nil ? "Run Test" : "Run Again") { m.sample() }
              .controlSize(.large).disabled(m.busy != nil)
          }
        }
        ForEach(m.receipts.prefix(4)) { r in
          Button {
            m.route = .page(.activity)
          } label: {
            ReceiptLine(r: r).contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
      }.padding(18).card()
    }
  }
}
struct ReceiptLine: View {
  let r: Receipt
  var body: some View {
    HStack(spacing: 11) {
      Tile(icon: r.trash != nil ? "trash" : "checkmark.circle", color: .teal, size: 34)
      VStack(alignment: .leading, spacing: 3) {
        Text(r.target.name).font(.headline).lineLimit(1).truncationMode(.middle)
        Text(
          r.kind + " · "
            + (r.trash != nil
              ? "Sent to Trash" : r.location?.sync == true ? "Local staging only" : "Verified")
            + " · " + bytes(r.before.size)
        ).foregroundStyle(.secondary)
      }
      Spacer()
      Text(r.time, style: .relative).foregroundStyle(.secondary).font(.callout)
    }.padding(.vertical, 4)
  }
}
