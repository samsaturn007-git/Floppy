import Core
import SwiftUI

struct Sharing: View {
  @EnvironmentObject var m: Model
  @Local var files = [URL]()
  @Local var encrypted = false

  private func chooseFiles() {
    let result = choose("Choose", directories: false, files: true, multiple: true)
    if result.contains(where: {
      m.insideVault($0) || $0.pathExtension.lowercased() == "floppykit"
    }) {
      m.alert = "Export readable copies from the vault first."
    } else if !result.isEmpty {
      files = result
      m.query = ""
    }
  }

  var body: some View {
    WorkspacePage {
      WorkspaceBanner(identity: .page(.shared), title: "Send or receive files", roomy: files.isEmpty)
      ResponsiveColumns {
        VStack(alignment: .leading, spacing: 10) {
          PanelHeading(
            title: "Encrypted file",
            detail: "Send or receive one file up to 4 GiB. Share the key in a separate message.",
            icon: "lock.shield.fill")
          Button("Encrypted Sharing…", systemImage: "lock") { encrypted = true }
            .buttonStyle(WorkspaceAction()).controlSize(.large).padding(.leading, 58)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
        VStack(alignment: .leading, spacing: 10) {
          PanelHeading(
            title: "Readable copy",
            detail:
              "Share with a Mac app. Recipients can keep the files. You can’t revoke access.",
            icon: "square.and.arrow.up", color: FloppyStyle.jade)
          Button("Choose Files…", systemImage: "doc.on.doc") { chooseFiles() }
            .buttonStyle(WorkspaceAction(primary: false)).controlSize(.large).padding(.leading, 58)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
      }
      if !files.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          let matches = files.filter {
            m.query.isEmpty || $0.name.localizedCaseInsensitiveContains(m.query)
          }
          List(matches, id: \.self) { u in
            HStack {
              Image(systemName: "doc").foregroundStyle(FloppyStyle.jade)
              MatchHighlight(u.path, query: m.query).lineLimit(1).truncationMode(.middle).help(
                u.path)
            }
          }.frame(height: 125).listSurface().overlay {
            if matches.isEmpty { NoMatches(items: "files", query: $m.query) }
          }
          if matches.count != files.count {
            Text("Sharing includes all \(files.count) files, even those hidden by search.")
              .font(.callout).foregroundStyle(FloppyStyle.amber)
          }
          ActionRows {
            ShareLink(items: files) {
              Label(
                files.count == 1 ? "Share 1 File" : "Share All \(files.count) Files",
                systemImage: "square.and.arrow.up")
            }
            Button("Show in Finder", systemImage: "folder") {
              NSWorkspace.shared.activateFileViewerSelecting(files)
            }
            Button("Clear", systemImage: "xmark") { files = [] }
          }
        }.padding(16).card()
      }
      if let reader = Bundle.main.url(forResource: "Floppy-Recovery", withExtension: "html") {
        ResponsiveColumns {
          PanelHeading(
            title: "Recover files on another computer",
            detail:
              "Open a vault in a browser on a trusted computer. Keep the recovery kit separate from the reader.",
            icon: "safari", color: FloppyStyle.amber)
          ReaderButton(url: reader)
        }.padding(14).card()
      }
    }
    .searchScope("Search chosen files", available: !files.isEmpty)
    .sheet(isPresented: $encrypted) { SharePanel().sheetStyle() }
  }
}
private struct ReaderButton: View {
  @Environment(\.smallWorkspace) private var small
  let url: URL

  var body: some View {
    Button("Show Offline Reader", systemImage: "folder") { reveal(url) }
      .buttonStyle(WorkspaceAction(primary: false)).fixedSize()
      .padding(.leading, small ? 58 : 0)
  }
}

/// The split System preview shows both assignments, even while editing the inactive mode.
private struct AppearancePreview: View {
  let style: FloppyAppearance
  private func miniature(dark: Bool) -> some View {
    let theme = ThemeSelection.shared.theme(for: dark ? .dark : .light)
    let c = theme.colors
    let paper = c.surface
    let ink = c.ink
    return HStack(spacing: 6) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 2.5) {
          ForEach(0..<3, id: \.self) { _ in Circle().fill(ink.opacity(0.43)).frame(width: 3) }
        }.padding(.bottom, 3)
        Capsule().fill(c.graph).frame(height: 5)
        ForEach(0..<3, id: \.self) { _ in
          Capsule().fill(ink.opacity(0.24)).frame(height: 2.5).padding(.trailing, 4)
        }
        Spacer(minLength: 0)
      }.padding(5).frame(width: 33).background(paper.opacity(0.64), in: RoundedRectangle(cornerRadius: 5))
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Capsule().fill(ink.opacity(0.8)).frame(width: 35, height: 5)
          Spacer(minLength: 2)
          Capsule().fill(c.gradient).frame(width: 22, height: 8)
        }
        HStack(spacing: 8) {
          ZStack {
            Circle().stroke(ink.opacity(0.13), lineWidth: 5)
            Circle().trim(from: 0, to: 0.52).stroke(c.graph, lineWidth: 5)
            Circle().trim(from: 0.54, to: 0.79).stroke(c.storage.secondary, lineWidth: 5)
          }.rotationEffect(.degrees(-90)).frame(width: 21, height: 21)
          VStack(alignment: .leading, spacing: 4) {
            Capsule().fill(c.graph).frame(height: 3)
            Capsule().fill(c.storage.secondary).frame(height: 3).padding(.trailing, 8)
            Capsule().fill(ink.opacity(0.22)).frame(height: 3).padding(.trailing, 14)
          }
        }.padding(.horizontal, 7).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(paper, in: RoundedRectangle(cornerRadius: 5))
      }.padding(.vertical, 2)
    }.padding(6)
      .background {
        if dark && theme == .emerald {
          Color.black
        } else {
          LinearGradient(colors: [c.glow, c.bloom], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
      }
      .environment(\.colorScheme, dark ? .dark : .light)
  }

  var body: some View {
    ZStack {
      miniature(dark: style == .dark)
      if style == .system {
        miniature(dark: true)
          .mask { HStack(spacing: 0) { Color.clear; Color.black } }
      }
    }.frame(height: 56).clipShape(RoundedRectangle(cornerRadius: 9))
      .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(FloppyStyle.hairline))
      .accessibilityHidden(true)
  }
}

private struct AppearanceOptions: View {
  @Binding var appearance: FloppyAppearance
  @Environment(\.colorSchemeContrast) private var contrast
  private let choice = ThemeSelection.shared
  @Local private var editing: ColorScheme?
  private var target: ColorScheme { editing ?? choice.scheme }
  private var selection: ColorTheme { choice.theme(for: target) }

  private func styleButton(_ style: FloppyAppearance) -> some View {
    let selected = style == appearance
    let name = style == .system ? "Follow macOS appearance" : "Use " + style.rawValue
    return Button {
      guard appearance != style else { return }
      appearance = style
      editing = nil
      let value = style == .system ? "Following macOS. " + choice.assignments
        : style.rawValue + " selected. " + choice.theme(for: style == .dark ? .dark : .light).rawValue
      AccessibilityNotification.Announcement(value).post()
    } label: {
      VStack(spacing: 7) {
        AppearancePreview(style: style)
          .overlay {
            if selected { RoundedRectangle(cornerRadius: 11).stroke(FloppyStyle.link, lineWidth: 2).padding(-2) }
          }
        HStack(spacing: 4) {
          if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(FloppyStyle.link) }
          Text(style.rawValue).font(.body.weight(selected ? .semibold : .medium))
        }.lineLimit(1)
      }.padding(5).contentShape(Rectangle())
    }.buttonStyle(RowButton(radius: 12, selected: selected))
      .accessibilityLabel(style.rawValue)
      .accessibilityValue(style == .system ? choice.assignments : choice.theme(for: style == .dark ? .dark : .light).rawValue)
      .accessibilityHint(name)
      .accessibilityAddTraits(selected ? .isSelected : []).help(name)
  }

  private func editButton(_ scheme: ColorScheme) -> some View {
    let selected = scheme == target
    let title = scheme == .dark ? "Dark" : "Light"
    let name = choice.theme(for: scheme).rawValue
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    return Button {
      editing = scheme
      AccessibilityNotification.Announcement("Editing " + title + " theme. " + name + " selected.").post()
    } label: {
      HStack(spacing: 5) {
        Image(systemName: scheme == .dark ? "moon.fill" : "sun.max.fill")
        Text(title + " ·").fontWeight(.medium)
        Text(name).fontWeight(.semibold)
          .foregroundStyle(selected ? FloppyStyle.link : FloppyStyle.muted)
      }.lineLimit(1).minimumScaleFactor(0.87)
        .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 30)
        .background(selected ? FloppyStyle.selected : Color.clear, in: shape)
        .overlay(shape.strokeBorder(selected ? FloppyStyle.link : .clear, lineWidth: 1.5))
        .contentShape(shape)
    }.buttonStyle(RowButton(radius: 9, selected: selected))
      .accessibilityLabel("Edit " + title.lowercased() + " theme")
      .accessibilityValue(name).accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityHint("Choose a palette below without changing the appearance setting.")
      .help("Choose the theme for " + title + " Mode")
  }

  @FocusState private var themeFocus: ColorTheme?
  @Environment(\.layoutDirection) private var direction
  private let columns = 4

  private func themeButton(_ option: ColorTheme) -> some View {
    let selected = selection == option
    let tint = option.colors
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return Button {
      guard !selected else { return }
      choice.select(option, for: target)
      let mode = target == .dark ? "Dark Mode" : "Light Mode"
      let status = target == choice.scheme ? " applied." : " saved for the next switch."
      AccessibilityNotification.Announcement(mode + " theme, " + option.rawValue + status).post()
    } label: {
      VStack(spacing: 6) {
        ThemeSwatch(theme: option)
        HStack(spacing: 4) {
          Text(option.rawValue).font(.body.weight(selected ? .semibold : .medium))
            .lineLimit(1).minimumScaleFactor(0.86)
          if selected {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(tint.link)
          }
        }.frame(height: 16)
      }
      .foregroundStyle(tint.ink)
      .padding(7).frame(maxWidth: .infinity)
      .background(selected ? tint.selected : tint.surface, in: shape)
      .overlay(shape.strokeBorder(selected ? tint.link : tint.ink.opacity(contrast == .increased ? 0.7 : 0.16),
                                  lineWidth: selected ? 2 : 1))
      .contentShape(shape)
    }.buttonStyle(RowButton(radius: 12, selected: selected))
      .focused($themeFocus, equals: option)
      .accessibilityLabel(option.rawValue).accessibilityValue(option.description)
      .accessibilityHint(target == .dark ? "Set the Dark Mode theme." : "Set the Light Mode theme.")
      .accessibilityAddTraits(selected ? .isSelected : []).help(option.description)
  }

  private func move(_ move: MoveCommandDirection) {
    let themes = ColorTheme.allCases
    guard let themeFocus, let index = themes.firstIndex(of: themeFocus) else { return }
    let offset: Int
    switch move {
    case .left: offset = direction == .leftToRight ? -1 : 1
    case .right: offset = direction == .leftToRight ? 1 : -1
    case .up: offset = -columns
    case .down: offset = columns
    default: return
    }
    if themes.indices.contains(index + offset) {
      self.themeFocus = themes[index + offset]
    }
  }

  var body: some View {
    let themes = ColorTheme.allCases
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 11) {
        ForEach([FloppyAppearance.light, .dark, .system], id: \.self) { style in styleButton(style) }
      }.accessibilityElement(children: .contain).accessibilityLabel("Appearance")
      Divider()
      HStack(spacing: 12) {
        Text("Edit theme").font(.headline).accessibilityAddTraits(.isHeader)
          .accessibilityValue(target == .dark ? "Dark Mode" : "Light Mode")
        HStack(spacing: 4) {
          editButton(.light)
          editButton(.dark)
        }.padding(3).background(FloppyStyle.ink.opacity(0.065), in: RoundedRectangle(cornerRadius: 11))
      }
      Grid(horizontalSpacing: 9, verticalSpacing: 8) {
        ForEach(Array(stride(from: 0, to: themes.count, by: columns)), id: \.self) { start in
          GridRow {
            ForEach(themes.dropFirst(start).prefix(columns)) { themeButton($0) }
          }
        }
      }.environment(\.colorScheme, target)
       .onMoveCommand(perform: move)
       .accessibilityElement(children: .contain)
       .accessibilityLabel(target == .dark ? "Dark Mode colors" : "Light Mode colors")
       .transaction { $0.animation = nil }
    }.padding(.vertical, 6).foregroundStyle(FloppyStyle.ink)
  }
}

/// The bands use the same colors as the chart in the current appearance.
private struct ThemeSwatch: View {
  let theme: ColorTheme
  var body: some View {
    let swatches = theme.colors.samples
    Canvas { context, size in
      let width = size.width / CGFloat(swatches.count)
      let slope = size.height * 0.27
      for (index, color) in swatches.enumerated() {
        let left = width * CGFloat(index)
        let right = left + width
        var band = Path()
        band.move(to: .init(x: index == 0 ? 0 : left + slope, y: 0))
        band.addLine(to: .init(x: right + slope + 1, y: 0))
        band.addLine(to: .init(x: index == swatches.count - 1 ? size.width : right - slope + 1, y: size.height))
        band.addLine(to: .init(x: left - slope, y: size.height))
        band.closeSubpath()
        context.fill(band, with: .color(color))
      }
    }.frame(height: 18)
      .clipShape(RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.colors.ink.opacity(0.11)))
      .accessibilityHidden(true)
  }
}

private struct SettingsTabs: View {
  @Binding var selected: SettingsSection
  @FocusState private var focus: SettingsSection?
  @Environment(\.layoutDirection) private var direction
  @ReducedMotion private var reduce: Bool
  private let tabs = SettingsSection.allCases

  var body: some View {
    HStack(spacing: 2) {
      ForEach(tabs, id: \.self) { tab in
        let active = tab == selected
        Button { selected = tab } label: {
          Text(tab.rawValue).font(.system(size: 12.5, weight: active ? .semibold : .medium))
            .lineLimit(1).minimumScaleFactor(0.86)
            .foregroundStyle(active ? FloppyStyle.link : FloppyStyle.ink)
            .frame(minWidth: tab == .appearance || tab == .diagnostics ? 84 : nil,
                   maxWidth: .infinity, minHeight: 30)
            .background {
              if active {
                RoundedRectangle(cornerRadius: 9).fill(FloppyStyle.selected)
                  .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(FloppyStyle.link.opacity(0.5)))
              }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButton(radius: 9, selected: active))
        .focused($focus, equals: tab)
        .accessibilityAddTraits(active ? .isSelected : [])
      }
    }
    .padding(4).glassPlate(13)
    .accessibilityElement(children: .contain).accessibilityLabel("Settings sections")
    .onMoveCommand { move in
      guard move == .left || move == .right, let index = tabs.firstIndex(of: focus ?? selected) else { return }
      let step = (move == .right) == (direction == .leftToRight) ? 1 : -1
      selected = tabs[(index + step + tabs.count) % tabs.count]
      focus = selected
    }
    .animation(reduce ? nil : .easeOut(duration: 0.14), value: selected)
  }
}

struct Preferences: View {
  @EnvironmentObject var m: Model
  @AccessibilityFocusState private var headingFocused: Bool
  private var tab: SettingsSection { m.settingsSection }
  @AppStorage("appearance") private var appearance = FloppyAppearance.initial
  @AppStorage("pauseCostly") var pauseCostly = false
  @AppStorage("speed") var speed = 0
  @AppStorage("previewMiB") var previewMiB = 32
  @AppStorage("autoMeasureStorage") var autoMeasureStorage = false
  @AppStorage("autoScanFolder") var autoScan = false
  @AppStorage("launchScope") var launchScope = LaunchScan.last
  @AppStorage("operationSounds") var operationSounds = false
  @AppStorage("reduceFloppyMotion") var reduceMotion = false
  @AppStorage("flatStorageChart") private var flat = false
  @AppStorage("showStorageBars") private var bars = false
  @AppStorage("spaceMapRectangles") private var rectangles = false
  @Local private var scanOptions = false
  @Local private var accessSetup = false
  @AppStorage("watchRoot") var watch = ""
  var body: some View {
    GeometryReader { frame in
      let small = frame.size.height < 730
      VStack(spacing: frame.size.height < 600 ? 4 : small ? 8 : 12) {
        HStack {
          WorkspaceBanner(identity: .settings, title: "Settings")
            .accessibilityFocused($headingFocused)
          Button("Done", systemImage: "checkmark") {
            if m.canGoBack { m.goBack() } else { m.route = .page(.overview) }
          }.glassAction().help("Return to the previous workspace")
        }.padding(.horizontal, 20).padding(.top, small ? 10 : 18)
        SettingsTabs(selected: $m.settingsSection).padding(.horizontal, small ? 12 : 20)
        options(compact: small)
      }
      .frame(maxWidth: 740, maxHeight: .infinity, alignment: .top)
      .frame(maxWidth: .infinity)
      .environment(\.smallWorkspace, small)
    }
    .onAppear {
      headingFocused = true
      AccessibilityNotification.Announcement("Settings. " + tab.rawValue + ". Use Done or Command left bracket to return.").post()
    }
    .onChange(of: tab) { AccessibilityNotification.Announcement(tab.rawValue + " settings").post() }
    .onChange(of: appearance) { appearance.apply() }
    .onChange(of: autoMeasureStorage) {
      if autoMeasureStorage { m.measureStorage() }
      else if m.diskTask != nil { m.stopStorage() }
    }
    .onChange(of: autoScan) {
      if autoScan {
        m.rememberFolder(m.selectionRoot)
        m.prepareStartupFolder()
      } else {
        m.stopStartupFolder()
        m.rememberFolder(nil)
      }
    }
    .onChange(of: previewMiB) { m.session?.setPreviewCache(bytes: previewMiB * block) }
  }

  private func options(compact: Bool) -> some View {
    Form { contents }.formStyle(.grouped).toggleStyle(.switch)
      .contentMargins(.vertical, compact ? 0 : 8, for: .scrollContent)
      .scrollWhenNeeded()
      .scrollContentBackground(.hidden).id(tab)
  }

  @ViewBuilder private var contents: some View {
    switch tab {
    case .appearance:
      Section {
        AppearanceOptions(appearance: $appearance)
      } header: {
        let choice = ThemeSelection.shared
        let mode = choice.scheme == .dark ? "Dark Mode" : "Light Mode"
        HStack {
          Text("Appearance")
          Spacer()
          Text((appearance == .system ? "Following macOS · " : "") + mode + " · " + choice.theme.rawValue)
            .font(.callout).foregroundStyle(FloppyStyle.muted)
        }.accessibilityElement(children: .ignore).accessibilityAddTraits(.isHeader)
          .accessibilityLabel("Appearance")
          .accessibilityValue(appearance.rawValue + ". Now using " + mode + ". " + choice.assignments)
      }
    case .desktop:
      Section("Desktop & startup") {
        DesktopOptions()
        Toggle("Play a sound when work finishes", systemImage: "speaker.wave.2", isOn: $operationSounds)
        Toggle("Reduce motion in Floppy", systemImage: "figure.walk.motion", isOn: $reduceMotion)
      }
    case .storage:
      Section("Graphs") {
        Picker("Ring charts", selection: $flat) {
          Text("3D").tag(false)
          Text("Flat").tag(true)
        }.pickerStyle(.segmented)
        Picker("Disk usage", selection: $bars) {
          Text("Ring").tag(false)
          Text("Bars").tag(true)
        }.pickerStyle(.segmented)
        Picker("Space Map", selection: $rectangles) {
          Text("3D bubbles").tag(false)
          Text("Treemap").tag(true)
        }.pickerStyle(.segmented)
      }
      Section("Free space") { MonitorOptions(monitor: m.space) }
    case .menu: MenuPreferences()
    case .files:
      Section("Saved scans") {
        Toggle("Reopen the last completed scans", systemImage: "clock.arrow.circlepath", isOn: $m.keepSnapshots)
          .onChange(of: m.keepSnapshots) {
            UserDefaults.standard.set(m.keepSnapshots, forKey: "keepScanSnapshots")
            if !m.keepSnapshots { m.clearSnapshots() }
          }
        Text("Stores file paths, sizes, dates, duplicate groups, app and disk summaries on this Mac. Refresh to see changes. Turning this off clears saved scans.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Button("Clear Saved Scans…") {
          if confirm("Clear saved scans?", "The next launch will start without these results. Your files and activity history stay in place.", "Clear Saved Scans", destructive: true) {
            m.clearSnapshots()
            m.notice = "Saved scans cleared"
          }
        }.disabled(!m.keepSnapshots)
      }
      Section("Scanning") {
        Toggle("Measure Mac storage at launch", systemImage: "chart.pie", isOn: $autoMeasureStorage)
        Text("When saved scans are enabled, launch scans run only if no matching snapshot is available.").foregroundStyle(.secondary)
        Toggle("Scan files at launch", systemImage: "folder", isOn: $autoScan)
        if autoScan {
          Picker("Review", selection: $launchScope) {
            ForEach(LaunchScan.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.pickerStyle(.segmented)
          Text(launchScope.detail).foregroundStyle(.secondary)
        }
        HStack(spacing: 12) {
          Button("Review Permissions…", systemImage: "hand.raised") { accessSetup = true }
            .sheet(isPresented: $accessSetup) { AccessGuide().sheetStyle() }
          Button("Comparisons & Exclusions…", systemImage: "slider.horizontal.3") { scanOptions = true }
            .sheet(isPresented: $scanOptions) { ScanOptionsView() }
        }
      }
      Section("Transfers") {
        Picker(selection: $speed) {
          Text("Automatic").tag(0)
          Text("Gentle · 4 MiB/s").tag(4)
          Text("10 MiB/s").tag(10)
          Text("25 MiB/s").tag(25)
          Text("50 MiB/s").tag(50)
        } label: {
          Label("Speed limit", systemImage: "speedometer")
        }
        Toggle(
          "Pause transfers on metered or limited networks", systemImage: "wifi",
          isOn: $pauseCostly)
        Text("Applies to the next copy or verification.").foregroundStyle(.secondary)
      }
    case .vault:
      Section("Vault previews") {
        Picker(selection: $previewMiB) {
          Text("Off").tag(0)
          ForEach([16, 32, 64, 128], id: \.self) { Text("\($0) MiB").tag($0) }
        } label: {
          Label("Memory cache", systemImage: "memorychip")
        }
        Text(
          "Floppy keeps recently viewed encrypted blocks in memory until the vault locks. Older blocks leave first. Finder manages its own cache."
        )
        .foregroundStyle(.secondary)
      }
      Section("Privacy & recovery") {
        Text(
          "Vault keys stay in memory while unlocked. Lock on display sleep is enabled. Keep recovery kits on separate storage."
        )
        if m.session != nil {
          Button("Lock Vault", systemImage: "lock") { m.lock() }.disabled(m.busy != nil)
        }
        if !watch.isEmpty {
          Button("Stop Watching Folder", systemImage: "eye.slash") { watch = "" }
        }
        Button("Show Activity Folder", systemImage: "folder") {
          reveal(
            fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy"))
        }
      }
    case .diagnostics:
      UpdateSettings()
      Section("Diagnostics · local only") {
        let text =
          "Floppy \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development") experimental · macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(m.drives.count) locations · \(m.receipts.count) receipts · \(m.pending.count) pending"
          + (m.summary.map { " · " + $0.report } ?? "")
        Text(text).textSelection(.enabled)
        Button("Copy Diagnostics", systemImage: "doc.on.doc") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(text, forType: .string)
        }
        Button("Reset Preferences…", systemImage: "arrow.counterclockwise") {
          guard
            confirm(
              "Reset Floppy preferences?",
              "Follow macOS with Retro Beige in Light Mode and Emerald in Dark Mode, restore the Dock and menu bar icons, hide the drop tray, stop watching the current folder, turn off startup scans and reset transfer and cache settings. Files and connected locations stay in place.",
              "Reset Preferences")
          else { return }
          UserDefaults.standard.set(false, forKey: "tray")
          m.space.reset()
          MenuPreferences.reset()
          UserDefaults.standard.removeObject(forKey: "ringShortcut")
          GlobalFind.shared.configureRing(.space)
          if m.cacheSchedule.enabled { m.disableSchedule() }
          DesktopPresence.shared.select(.both)
          appearance = .initial
          ThemeSelection.shared.reset()
          m.keepSnapshots = true
          UserDefaults.standard.set(true, forKey: "keepScanSnapshots")
          m.clearSnapshots()
          autoMeasureStorage = false
          launchScope = .last
          autoScan = false
          operationSounds = false
          reduceMotion = false
          flat = false
          bars = false
          rectangles = false
          pauseCostly = false
          speed = 0
          previewMiB = 32
          watch = ""
        }
      }
    }
  }
}
struct Help: View {
  @Environment(\.dismiss) var dismiss
  @Local var query = ""
  let sections = [
    "Action Ring — Press Control Shift Space in any app while Floppy is running. Tab switches between Quick Actions and Desktop Utilities. Use the arrows and Return, or press a number from 1 to 8. Escape closes the ring. Change this shortcut in Settings → Desktop.",
    "Explore Floppy — Press Command Shift K to search features or browse by heading with VoiceOver. Return opens the first match. Escape closes the guide. Press Command Shift I to hear current status, including scan progress.",
    "Quick Scan — In Overview or Free Up Space, choose Quick Scan to check six personal folders. The estimate counts top-level items. In a large folder, file counts can change while the percentage stays still. When leaving, you can keep scanning in the background or abort.",
    "Cleanup review — In Free Up Space, choose a category or All Files. Review Trash shows the paths and protects a matching copy after comparison. Choose Try Sample to practice without affecting your files.",
    "Cache review — Open Caches & System Data. Conservative requires 30 days of inactivity and Standard needs seven days. Advanced allows recent caches for manual review. Inspect each path and close the tool first.",
    "Storage history — Choose the line chart on Overview. View hourly readings, enable a floating widget or choose an alert threshold. Turning history off clears saved readings.",
    "Getting started — Drop files on the window for Quick Actions, or choose Copy Files (⌘U). Choose where to save them, review the list, then select Copy & Verify. Floppy keeps the originals.",
    "Navigation — Use View to open any page or connected location. Press ⌃⌘S to show or hide the sidebar. In Edit, use ⌥⌘Z to undo the last file move. Use ⌘Z to undo typing.",
    "Find a file — Select Choose Folder in Overview (⌘O). Press ⌘F and enter a name, path, date or type. Add >100 for files larger than 100 MB. Press Space to preview a selected file.",
    "Cloud Drive — Choose Add Account to mount Google Drive or another provider in Finder. Save inside an account folder. Apps running as you can access mounted files. Edits and deletions affect your provider.",
    "Menu bar — Open the Floppy icon and choose This Mac for system readings. Use Pause to read at your own pace. Choose Menu Bar Settings to set the opening tab, gauges, refresh rate and optional reading beside the icon.",
    "Finder drive — Choose Cloud Drive → Rename to name the volume. Drag its name under Finder & Spotlight to Finder Favorites. Choose an account to open by default.",
    "Cloud saves — Check the upload queue in Overview or the menu bar. Refresh Drive checks for changes and retries failed uploads. Use Unsent copies → Save As to keep a complete cached edit. Wait for pending saves before ejecting.",
    "Video and Spotlight — In Cloud Drive, choose Play Movie to stream or Edit Movie to trim a new clip. Enable Spotlight for filename search and updates every three hours.",
    "Offline copies — Choose Keep Offline in Cloud Drive to save a read-only snapshot within your budget. Open it from Saved files after ejecting. To reduce local disk use while online, eject the drive and enable streaming under Local cache.",
    "Cleanup — In Free Up Space, select files and choose Move. Offloading to a cloud account verifies the upload, leaves a shortcut in the original folder and moves the original to Trash. Open the shortcut with Cloud Drive mounted. Use Recently Deleted to put the original back before emptying Trash.",
    "Organize — Choose Preview Changes or select files in a single local folder in Finder and choose Services → Organize with Floppy. Suggest Names reads selected PDFs, images and text on this Mac. Edit any name or folder and uncheck files to leave them in place.",
    "Downloads — In Automations, choose Watch Downloads. Review new files in the menu bar, edit the suggestion or choose Skip to keep a file in place. Pause or remove the job in Automations.",
    "Space — A copy keeps the original. Only an eligible verified copy on another disk offers Trash Original in Activity after confirmation. Floppy checks recovery and verifies both files before moving the original. Finder controls emptying Trash. Availability can change with snapshots and other apps.",
    "Permissions — Select only folders you want to check. If access fails, review Files and Folders under Privacy & Security. Hidden files, packages, aliases, links and protected library data may be skipped.",
    "Migration — In Free Up Space, use Plan a Migration or choose a folder directly. After a verified ordinary copy, create or repair a Finder alias in Activity. A shortcut needs the connected drive.",
    "Recovery — Expand a receipt under Activity to restore. Existing names are numbered. For a vault, open the folder and select its kit. Export to another disk. The standalone floppy-recover tool works without the app.",
    "Vault preview — Keep your originals. No independent security review yet. Files and names are encrypted. Sizes, timing and folder location may be visible. Exports, system history and caches can remain after locking. Use one writer and wait for sync to finish.",
    "Folder pins — In an ordinary connected folder choose Manage then Pin Folder Offline. Use Automations to pause, check or remove. Files must be unchanged across two checks. Future versions use separate names. Local edits are preserved.",
    "Rules — In Automations add a rule for an ordinary folder. Only loose files are eligible. Preview the matches first. Review mode is the default. Use Activity to undo each file move.",
    "Agents — Create a client grant only for a trusted local program. Use a separate grant for each program. Inspect each proposed action in Agents. Revoke grants to block future requests.",
    "Browser recovery — In Sharing, reveal the local HTML reader. Open it on a trusted device and select the complete vault folder and recovery kit. The reader is limited to 128 MiB per file.",
    "Applications — Quit first. Choose Uninstall & Review Data to inspect matched items before moving them to Trash. Shared groups and privileged services stay in place. Archive Copy keeps a verified signed bundle. Always retain separate backups. Layout backups use an unlocked vault and a limited set of approved display settings.",
    "Finder preview — Choose Finder beside an active vault file. Stop the temporary read-only mount when done. Local users and system caches may retain copies.",
    "Encrypted sharing — Open Sharing to send one file locally or through WebDAV, S3 or Google Cloud Storage. Give the recipient independent read access and send the key separately. No expiry or remote revocation.",
    "Activity — Ordinary receipts include paths, sizes and digests in Application Support. Resume rechecks the saved bytes of an ordinary copy. A cancelled copy can leave partial data at the destination. Forget moves a matching partial to Trash. Vault imports need a fresh review. No analytics are sent.",
  ] + FloppyGuides.all.map { $0.title + " — " + $0.text }
  @Local private var expanded: Set<String> = ["Getting started"]
  private var matches: [String] {
    sections.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Mascot(size: 42)
        Text("Floppy Help").font(.title.weight(.semibold))
      }
      PanelSearch(prompt: "Search help", query: $query)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(matches, id: \.self) { section in
            let parts = section.components(separatedBy: " — ")
            let title = parts[0]
            let open = Binding(
              get: { expanded.contains(title) },
              set: { value in
                if value { expanded.insert(title) } else { expanded.remove(title) }
              })
            DisclosureGroup(isExpanded: open) {
              MatchHighlight(parts.dropFirst().joined(separator: " — "), query: query)
                .foregroundStyle(FloppyStyle.muted).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            } label: {
              Button {
                open.wrappedValue.toggle()
              } label: {
                MatchHighlight(title, query: query).font(.headline)
                  .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
              }.buttonStyle(.plain)
            }.padding(.vertical, 12).padding(.horizontal, 14)
            if section != matches.last { Divider().padding(.leading, 34) }
          }
        }.card(12).padding(2)
      }.scrollWhenNeeded()
      .overlay {
        if matches.isEmpty {
          ContentUnavailableView(
            "No matching topics", systemImage: "magnifyingglass",
            description: Text("Try a shorter word, such as “copy” or “vault”."))
        }
      }
      .onChange(of: query) {
        expanded =
          query.isEmpty
          ? ["Getting started"] : Set(matches.map { $0.components(separatedBy: " — ")[0] })
      }
      HStack {
        Spacer()
        Button("Done") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 520, height: 510)
  }
}
