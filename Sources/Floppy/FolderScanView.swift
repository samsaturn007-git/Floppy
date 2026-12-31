import Core
import SwiftUI

/// A single scan surface, even when the user moves between file workspaces.
/// Its clock only redraws the artwork, never the model or the results table.
struct FolderScanView: View {
  @EnvironmentObject private var m: Model
  private var waiting: Bool { m.folderPhase == .waiting }
  private var manual: Bool { m.selectionRoot != nil }
  private var paused: Bool { manual && m.paused }
  private var target: String {
    if manual && m.macScan { return "this Mac" }
    if manual && m.personalScan { return "your folders" }
    return m.folderTarget?.name ?? "your files"
  }

  var body: some View {
    VStack(spacing: 0) {
      ScanArtwork(paused: paused, waiting: waiting)
        .frame(width: 222, height: 222)
      Text(paused ? "Scan paused" : waiting ? "Waiting for access" : "Scanning " + target)
        .font(FloppyStyle.display(32)).foregroundStyle(FloppyStyle.ink)
        .lineLimit(2).truncationMode(.middle).accessibilityAddTraits(.isHeader)
        .padding(.top, 20)
      Text(paused ? "Resume when you’re ready." : waiting
           ? "Respond to the macOS access request to continue."
           : m.folderPhase == .checking ? "Checking folder access…"
           : "Looking for files to review. Nothing will be moved.")
        .font(.body).foregroundStyle(FloppyStyle.muted).padding(.top, 7)
      HStack(spacing: 10) {
        if manual && !waiting {
          Button(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
            m.pause()
          }.buttonStyle(WorkspaceAction(primary: paused))
        }
        Button("Cancel", role: .cancel) {
          if manual { m.cancel() } else { m.stopStartupFolder() }
        }.keyboardShortcut(.cancelAction).buttonStyle(WorkspaceAction(primary: false))
      }.controlSize(.large).padding(.top, 24)
    }
    .multilineTextAlignment(.center).padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onChange(of: waiting) {
      if waiting { AccessibilityNotification.Announcement("Waiting for macOS folder access").post() }
    }
  }
}

struct ScanArtwork: View {
  var paused = false
  var waiting = false
  @ReducedMotion private var reduce: Bool
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast
  private var moving: Bool { !paused && !waiting && !reduce }

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { clock in
      let turn = moving ? clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.1) / 2.1 : 0
      let lift = moving ? cos(turn * 2 * .pi) : 0
      ZStack {
        Circle().fill(.radialGradient(colors: [FloppyStyle.accent.opacity(0.12), .clear],
                                      center: .center, startRadius: 8, endRadius: 108))
        Circle().stroke(FloppyStyle.jade.opacity(0.09), lineWidth: 1)
        Circle().stroke(FloppyStyle.jade.opacity(0.11), lineWidth: 3).padding(12)
        Circle().trim(from: 0.02, to: 0.72)
          .stroke(AngularGradient(colors: [.clear, FloppyStyle.jade.opacity(0.35), FloppyStyle.jade],
                                  center: .center, startAngle: .zero, endAngle: .degrees(259)),
                  style: StrokeStyle(lineWidth: 3, lineCap: .round))
          .rotationEffect(.degrees(turn * 360)).padding(12)
        folder(lift)
        if moving {
          Capsule().fill(LinearGradient(colors: [.clear, Color(rgb: 0x65FCD0), .white, Color(rgb: 0x65FCD0), .clear],
                                        startPoint: .leading, endPoint: .trailing))
            .frame(width: 158, height: 2).shadow(color: Color(rgb: 0x65FCD0), radius: 4)
            .offset(y: 55 * lift)
        }
      }
    }.accessibilityHidden(true)
  }

  private func folder(_ lift: Double) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: 12).fill(Color(rgb: 0x006554)).frame(width: 110, height: 78)
        .overlay(alignment: .topLeading) {
          RoundedRectangle(cornerRadius: 8).fill(Color(rgb: 0x006554))
            .frame(width: 49, height: 25).offset(y: -9)
        }.offset(y: 10)
      ForEach([-1, 1], id: \.self) { i in
        RoundedRectangle(cornerRadius: 6).fill(.white)
          .frame(width: 68, height: 76)
          .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 5) {
              ForEach([27, 44, 36], id: \.self) { w in
                Capsule().fill(Color(rgb: 0xB9D7CF)).frame(width: CGFloat(w), height: 3)
              }
            }.padding(10)
          }
          .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
          .rotationEffect(.degrees(Double(i) * (9 + lift * 3)))
          .offset(x: CGFloat(i) * 13, y: -13 + CGFloat(i) * 4 * lift)
      }
      RoundedRectangle(cornerRadius: 12)
        .fill(LinearGradient(colors: [Color(rgb: 0x64D5B6), Color(rgb: 0x008268)],
                             startPoint: .top, endPoint: .bottom))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.45)))
        .frame(width: 115, height: 65)
        .glassEffect(opaque || contrast == .increased ? .identity : .regular,
                     in: RoundedRectangle(cornerRadius: 12))
        .overlay {
          if paused || waiting {
            Image(systemName: waiting ? "lock.fill" : "pause.fill").font(.title).foregroundStyle(.white)
          } else {
            Mascot(size: 35).foregroundStyle(.white)
          }
        }
        .shadow(color: Color(rgb: 0x00402F).opacity(0.22), radius: 6, y: 3).offset(y: 19)
    }
  }
}
