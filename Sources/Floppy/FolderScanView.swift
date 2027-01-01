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

  private func metric(_ title: String, _ value: String) -> some View {
    VStack(spacing: 3) {
      Text(value).font(FloppyStyle.amount(18)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
      Text(title).font(.callout).foregroundStyle(FloppyStyle.muted)
    }.frame(maxWidth: .infinity)
  }

  @AccessibilityFocusState private var readingTitle: Bool
  private var progress: ScanMeter.Reading { m.scanReading }
  var body: some View {
    GeometryReader { frame in
      let small = frame.size.height < 510
      ScrollView {
        VStack(spacing: small ? 9 : 14) {
          ScanArtwork(paused: paused, waiting: waiting, fraction: progress.fraction)
            .frame(width: 222, height: 222)
            .scaleEffect(small ? 0.78 : 1).frame(height: small ? 175 : 222)
          Text(paused ? "Scan paused" : waiting ? "Waiting for access" : "Scanning " + target)
            .font(FloppyStyle.display(small ? 26 : 32)).foregroundStyle(FloppyStyle.ink)
            .lineLimit(2).truncationMode(.middle).accessibilityAddTraits(.isHeader)
            .accessibilityFocused($readingTitle)
          if m.folderPhase == .scanning {
            VStack(spacing: 7) {
              HStack(spacing: 8) {
                metric("Files", progress.files.formatted())
                Divider()
                metric("Scanned", bytes(progress.bytes))
                Divider()
                metric("Skipped", progress.skipped.formatted())
              }.frame(height: 42).padding(.vertical, 9).padding(.horizontal, 12)
                .frame(maxWidth: 412).glassPlate(17)
                .accessibilityElement(children: .ignore).accessibilityLabel("Scan progress")
                .accessibilityValue(progress.spoken)
              Text("Estimated by top-level items. Command Shift I reads progress.")
                .font(.callout).foregroundStyle(FloppyStyle.muted)
            }
          } else {
            Text(waiting ? "Respond to the macOS access request to continue." : "Checking folder access…")
              .foregroundStyle(FloppyStyle.muted)
          }
          if m.diskGeneration == m.linkedDiskGeneration, m.diskUsage.current != nil {
            Text("Disk measurement · " + m.diskUsage.progressText).font(.callout.monospacedDigit())
          }
          HStack(spacing: 12) {
            if manual && !waiting {
              Button(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                m.pause()
              }.buttonStyle(WorkspaceAction(primary: paused))
            }
            Button("Cancel", role: .cancel) { m.requestStopScan() }
              .keyboardShortcut(.cancelAction).buttonStyle(WorkspaceAction(primary: false))
              .accessibilityHint("Asks before discarding the partial scan.")
          }.controlSize(.large).padding(.top, 6)
        }.multilineTextAlignment(.center).padding(16)
          .frame(maxWidth: .infinity, minHeight: frame.size.height)
      }.scrollWhenNeeded()
    }
    .onAppear { readingTitle = true }
    .onChange(of: paused) { AccessibilityNotification.Announcement(paused ? "Scan paused" : "Scanning resumed").post() }
    .onChange(of: waiting) {
      if waiting { AccessibilityNotification.Announcement("Waiting for macOS folder access").post() }
    }
  }
}

/// The percentage and arc only move when the scanner publishes a new reading.
/// A separate clock drives the page lift and light pass, including during discovery.
struct ScanArtwork: View {
  var paused = false
  var waiting = false
  var fraction: Double? = nil
  @ReducedMotion private var reduce: Bool
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.scenePhase) private var phase
  @Environment(\.colorScheme) private var scheme
  private var solid: Bool { opaque || contrast == .increased }
  private var moving: Bool { !paused && !waiting && !reduce && phase != .background }
  private var ink: Color { waiting ? FloppyStyle.amber : paused ? FloppyStyle.slate : FloppyStyle.colors.graph }
  private var progress: Double? { fraction.map { min(1, max(0, $0)) } }

  var body: some View {
    let accent = waiting || paused ? ink : FloppyStyle.colors.highlight
    let edge = contrast == .increased ? FloppyStyle.ink : ink
    ZStack {
      if !solid {
        Circle().fill(.radialGradient(colors: [ink.opacity(0.17), ink.opacity(0.034), .clear],
                                      center: .center, startRadius: 23, endRadius: 111))
      }
      Circle().fill(solid ? FloppyStyle.surface : FloppyStyle.surface.opacity(0.42))
        .overlay(Circle().strokeBorder(FloppyStyle.rim(scheme)))
        .padding(21)
      Circle().stroke(ink.opacity(0.32), style: .init(lineWidth: 5, dash: [1.3, 5.55])).padding(2)
      Circle().stroke(ink.opacity(0.17), lineWidth: 8).padding(14)
      if let progress {
        Circle().trim(from: 0, to: progress)
          .stroke(AngularGradient(colors: [edge, solid ? edge : accent, edge], center: .center),
                  style: StrokeStyle(lineWidth: 8, lineCap: .round))
          .rotationEffect(.degrees(-90)).padding(14)
          .overlay {
            Circle().fill(accent).frame(width: 13, height: 13)
              .overlay(Circle().strokeBorder(FloppyStyle.ink, lineWidth: 1.6))
              .shadow(color: ink.opacity(0.4), radius: 4)
              .offset(y: -97).rotationEffect(.degrees(progress * 360))
          }
          .animation(reduce || paused ? nil : .easeOut(duration: 0.19), value: progress)
      }
      TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { clock in
        let angle = moving ? clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.6) * (.pi / 1.8) : 0
        ZStack {
          if progress == nil && moving {
            Circle().trim(from: 0, to: 0.62)
              .stroke(AngularGradient(colors: [.clear, ink], center: .center,
                                       startAngle: .zero, endAngle: .degrees(223)),
                      style: StrokeStyle(lineWidth: 7, lineCap: .round))
              .rotationEffect(.radians(2 * angle)).padding(14)
          }
          folder(angle).offset(y: -14)
        }
      }
      Group {
        if waiting || paused {
          Label(waiting ? "Access" : "Paused", systemImage: waiting ? "lock.fill" : "pause.fill")
            .font(.headline)
        } else if let progress {
          Text(progress >= 1 ? "Finishing" : "\(min(99, Int((progress * 100).rounded())))%")
            .font(FloppyStyle.amount(progress >= 1 ? 16 : 25)).monospacedDigit()
            .contentTransition(reduce ? .identity : .numericText(value: progress * 100))
            .animation(reduce ? nil : .easeOut(duration: 0.16), value: Int(progress * 100))
        } else { Text("Preparing").font(.headline) }
      }.foregroundStyle(FloppyStyle.ink).offset(y: 58)
    }.frame(width: 222, height: 222).accessibilityHidden(true)
  }

  private func sheet(_ index: Int, angle: Double) -> some View {
    let side = Double(index)
    let lift = moving ? (1 - cos(angle + side * 1.65)) / 2 : 0.4
    let color = FloppyStyle.link
    let sheet = FloppyStyle.surface.mix(with: FloppyStyle.colors.highlight, by: index == 0 ? 0.09 : 0.24, in: .device)
    return RoundedRectangle(cornerRadius: 6).fill(.linearGradient(colors: [FloppyStyle.surface, sheet],
      startPoint: .top, endPoint: .bottom)).frame(width: 56, height: 63)
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color.opacity(solid ? 0.75 : 0.26)))
      .overlay(alignment: .topLeading) {
        VStack(alignment: .leading, spacing: 5) {
          RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 13, height: 6)
          ForEach([36, 27, 33], id: \.self) { w in
            Capsule().fill(color.opacity(0.38)).frame(width: CGFloat(w), height: 2.5)
          }
        }.padding(8)
      }
      .shadow(color: .black.opacity(0.17), radius: 3, y: 2)
      .rotationEffect(.degrees(side * (10 + lift * 7)), anchor: .bottom)
      .offset(x: side * 14, y: -9 - 16 * lift)
  }

  private func folder(_ angle: Double) -> some View {
    let wave = moving ? sin(angle) : 0
    let scanY = -3 - cos(angle * 2) * 46
    return ZStack {
      Circle().fill(.radialGradient(colors: [ink.opacity(0.30), .clear], center: .center,
                                    startRadius: 0, endRadius: 57))
        .frame(width: 116, height: 116).scaleEffect(x: 1, y: 0.13).offset(y: 46)
      RoundedRectangle(cornerRadius: 12).fill(FloppyStyle.colors.end).frame(width: 108, height: 66)
        .overlay(alignment: .topLeading) {
          RoundedRectangle(cornerRadius: 8).fill(FloppyStyle.colors.end).frame(width: 46, height: 22).offset(y: -8)
        }.offset(y: 5)
      sheet(-1, angle: angle)
      sheet(1, angle: angle)
      sheet(0, angle: angle)
      RoundedRectangle(cornerRadius: 13)
        .fill(.linearGradient(colors: [FloppyStyle.colors.highlight, FloppyStyle.colors.graph, FloppyStyle.colors.end],
                              startPoint: .topLeading, endPoint: .bottomTrailing))
        .frame(width: 117, height: 57)
        .glassEffect(solid ? .identity : .regular, in: RoundedRectangle(cornerRadius: 13))
        .overlay {
          let shape = RoundedRectangle(cornerRadius: 13)
          if !solid { shape.fill(FloppyStyle.reflection(scheme, primary: true)) }
          shape.strokeBorder(FloppyStyle.rim(scheme, primary: true), lineWidth: 1.3)
        }
        .overlay { Mascot(size: 32).foregroundStyle(.white).shadow(color: .black.opacity(0.17), radius: 2, y: 1) }
        .rotation3DEffect(.degrees(13 + wave * 5), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.35)
        .shadow(color: FloppyStyle.accent.opacity(0.24), radius: 5, y: 3).offset(y: 12)
      if moving {
        ZStack {
          if !solid {
            Capsule().fill(ink.opacity(0.38)).frame(width: 145, height: 8).blur(radius: 4)
          }
          Capsule().fill(.linearGradient(colors: [.clear, FloppyStyle.colors.highlight, .white, FloppyStyle.colors.highlight, .clear],
                                         startPoint: .leading, endPoint: .trailing))
            .frame(width: 161, height: 2).shadow(color: ink, radius: 3)
          ForEach([-1, 1], id: \.self) { side in
            Circle().fill(FloppyStyle.link).frame(width: 5).offset(x: CGFloat(side * 71))
          }
        }.offset(y: scanY)
      }
    }.offset(y: wave * 2.5)
  }
}
