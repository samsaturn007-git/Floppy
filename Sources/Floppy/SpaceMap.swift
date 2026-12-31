import Core
import SwiftUI

private struct MapItem: Identifiable {
  let entry: DiskEntry
  var category: DiskGroup?
  var color: DiskGroup
  var more = false
  var id: String { category?.rawValue ?? entry.id }
  var icon: String {
    if more { return "ellipsis" }
    if let category { return category.icon }
    if entry.url == nil { return "internaldrive.fill" }
    if entry.url?.pathExtension == "photoslibrary" { return "photo.on.rectangle.angled" }
    if entry.isDirectory {
      return entry.url?.pathExtension == "app" ? "app.fill" : "folder.fill"
    }
    return "doc.fill"
  }

  func share(_ total: Int64) -> Double { Double(entry.size) / Double(max(1, total)) }
  func percent(_ total: Int64) -> String {
    let part = share(total)
    return part < 0.001 ? "<0.1%" : part.formatted(.percent.precision(.fractionLength(1)))
  }
  var exact: String { "\(entry.size.formatted()) bytes" }
  var detail: String {
    if more { return "Explore the remaining items" }
    return entry.url?.path ?? category?.caption ?? "APFS allocation"
  }
}

private struct MapFolder {
  let entry: DiskEntry
  let omitted: Int
  let changed: Bool
}

struct SpaceMap: View {
  @EnvironmentObject private var m: Model
  @ReducedMotion private var reduce: Bool
  @Local var group: DiskGroup?
  @Local private var folders = [MapFolder]()
  @AppStorage("pinSpaceMap") private var pinMap = false
  @Local private var coverage = false
  @Local private var comparing = false
  @Local private var inspecting: MapItem?
  @Local private var pending: DiskEntry?
  private var usage: DiskUsage { m.diskUsage }
  private var used: Int64 { max(0, m.capacity - m.free) }
  private var busy: Bool { usage.current != nil }
  private var diskName: String { fm.displayName(atPath: "/") }
  private var atRoot: Bool { group == nil }

  var body: some View {
    GeometryReader { g in
      let small = g.size.width < 710
      let inset: CGFloat = small || g.size.height < 600 ? 12 : 22
      VStack(spacing: small ? 10 : 15) {
        navigation(small)
        if m.capacity <= 0 || used == 0 {
          ContentUnavailableView("Storage unavailable", systemImage: "internaldrive")
        } else if usage.finished == nil && !busy && !usage.interrupted {
          StartPanel(
            title: "Map your storage",
            detail: "Measure local files and folders to see how they share your disk.",
            identity: .page(.spaceMap)
          ) {
            Button("Measure Storage") { m.measureStorage() }.glassAction(primary: true)
          }
        } else {
          content(small)
          status
        }
      }
      .padding(inset)
    }
    .searchScope("Search this level", available: usage.measured > 0)
    .sheet(isPresented: $coverage) { StorageCoverage().environmentObject(m) }
    .sheet(isPresented: $comparing) { StorageInsights(files: m.scan.files).sheetStyle() }
    .sheet(item: $inspecting) { MapInspector(item: $0) }
    .onChange(of: m.diskGeneration) { go(to: 0) }
    .task(id: pending?.id) {
      guard let request = pending, let url = request.url else { return }
      let home = m.home
      let exclusions = m.storageExclusions
      let task = Task.detached(priority: .userInitiated) {
        try DiskMeter.folder(url, home: home, excluding: exclusions)
      }
      do {
        let result = try await withTaskCancellationHandler {
          try await task.value
        } onCancel: {
          task.cancel()
        }
        guard !Task.isCancelled, pending?.id == request.id else { return }
        pending = nil
        m.query = ""
        folders.append(
          MapFolder(
            entry: result.entry, omitted: result.omitted,
            changed: result.entry.size != request.size))
      } catch {
        guard !Task.isCancelled, pending?.id == request.id else { return }
        pending = nil
        m.alert = error.localizedDescription
      }
    }
  }

  private func navigation(_ small: Bool) -> some View {
    let names = [diskName] + (group.map { [$0.rawValue] } ?? []) + folders.map { $0.entry.name }
    return HStack(spacing: 9) {
      if atRoot {
        Button("Back", systemImage: "chevron.backward") {
          if m.canGoBack { m.goBack() } else { m.route = .page(.clean) }
        }.keyboardShortcut("[", modifiers: .command).labelStyle(.iconOnly).help("Back")
        Button(pinMap ? "Unpin Space Map" : "Pin Space Map", systemImage: pinMap ? "pin.fill" : "pin") {
          pinMap.toggle()
        }.labelStyle(.iconOnly).help(pinMap ? "Remove from sidebar" : "Pin to sidebar")
      } else {
        Button {
          go(to: names.count - 2)
        } label: {
          Image(systemName: "chevron.left").fontWeight(.semibold).frame(width: 26, height: 26)
        }.keyboardShortcut("[", modifiers: .command).glassAction().help("Back").accessibilityLabel(
          "Back")
        Menu {
          ForEach(names.indices.dropLast().reversed(), id: \.self) { i in
            Button(names[i]) { go(to: i) }
          }
        } label: {
          Image(systemName: "ellipsis.circle").font(.title3)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Go to ancestor")
          .accessibilityLabel("Parent folders")
        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
      }
      Text(names.last ?? diskName).font(.system(size: small ? 16 : 19, weight: .semibold))
        .lineLimit(1).truncationMode(.middle).help(names.joined(separator: " › "))
      if let url = folders.last?.entry.url {
        Button {
          reveal(url)
        } label: {
          Image(systemName: "magnifyingglass")
        }.buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show in Finder")
      }
      Spacer(minLength: 0)
      if atRoot, !m.scan.files.isEmpty, let root = m.selectionRoot {
        Button("Compare folder", systemImage: "rectangle.split.2x1") { comparing = true }
          .labelStyle(CompactLabel(iconOnly: small)).help("Compare file types and folders in " + root.name)
      }
      Button {
        coverage = true
      } label: {
        Label(small ? "Coverage" : "Scan coverage", systemImage: "chart.pie")
          .frame(height: 30).padding(.horizontal, 6)
      }.buttonStyle(RowButton()).foregroundStyle(Page.spaceMap.scenery.palette.accent).fixedSize()
      if busy {
        Button("Stop", systemImage: "stop.fill") { m.stopStorage() }.glassAction()
      } else if usage.finished != nil || usage.interrupted {
        Button("Rescan", systemImage: "arrow.clockwise") { m.measureStorage() }
          .buttonStyle(WorkspaceAction(primary: false))
          .help("Return to the disk and measure again")
      }
    }.frame(height: 34)
  }

  private func go(to depth: Int) {
    pending = nil
    m.query = ""
    if depth == 0 { group = nil }
    folders = Array(folders.prefix(max(0, depth - 1)))
  }

  private func open(_ item: MapItem) {
    if item.category == .remainder {
      coverage = true
    } else if let category = item.category {
      m.query = ""
      group = category
    } else if item.entry.canExplore {
      pending = item.entry
    } else {
      inspecting = item
    }
  }

  private func content(_ small: Bool) -> some View {
    let slices = usage.slices(used: used).sorted { $0.size > $1.size }
    let category = slices.first { $0.id == group }
    let entries = folders.last?.entry.children ?? category?.entries ?? []
    let total = folders.last?.entry.size ?? category?.size ?? slices.reduce(0) { $0 + $1.size }
    let title = atRoot ? (total > used ? "estimated" : "used") : "on disk"
    let path = folders.last?.entry.id ?? group?.rawValue ?? "/"
    let count = entries.count == 1 ? "1 item" : "\(entries.count.formatted()) items"
    let parent =
      folders.dropLast().last?.entry.name
      ?? (folders.isEmpty ? diskName : group?.rawValue ?? diskName)
    return MapBreakdown(
      slices: atRoot ? slices : [], entries: entries, total: total,
      subtitle: atRoot ? "\(bytes(m.free)) free of \(bytes(m.capacity))" : count + " · " + parent,
      title: title, query: m.query, busy: busy, small: small, open: open
    )
    .disabled(pending != nil)
    .id(path)
    .transition(reduce ? .opacity : .opacity.combined(with: .scale(scale: 0.975)))
    .animation(reduce ? nil : FloppyStyle.response, value: path)
    .overlay {
      if let pending {
        ZStack {
          RoundedRectangle(cornerRadius: 18).fill(.black.opacity(0.32))
          VStack(spacing: 14) {
            ProgressView().controlSize(.small)
            Text("Measuring " + pending.name + "…").font(.headline).lineLimit(1).truncationMode(
              .middle)
            Button("Cancel") { self.pending = nil }.keyboardShortcut(.cancelAction).glassAction()
          }.padding(24).frame(maxWidth: 310).card()
        }
      }
    }
  }

  private var status: some View {
    HStack(spacing: 7) {
      if let current = usage.current {
        ScanIndicator()
        Text("Measuring " + current + "…").truncationMode(.middle)
      } else if usage.interrupted {
        Label("Partial scan", systemImage: "pause.circle")
      } else if let folder = folders.last, folder.omitted > 0 || folder.changed {
        Label(
          folder.omitted > 0
            ? "\(folder.omitted.formatted()) skipped or unreadable"
            : "Folder total changed since the previous scan", systemImage: "info.circle"
        )
        .help("Each folder is measured again. Files may change and hard links count once per scan.")
      } else {
        Label("Allocated space · APFS may share blocks", systemImage: "info.circle")
          .help(
            "Shared blocks can cause estimates to exceed disk usage. File sizes are not a promise of recoverable space."
          )
      }
      Spacer()
      if let date = usage.finished {
        Text("Updated " + date.formatted(date: .omitted, time: .shortened))
      }
    }.lineLimit(1).font(.callout).foregroundStyle(FloppyStyle.muted).frame(height: 18)
  }
}

private struct MapInspector: View {
  @Environment(\.dismiss) var dismiss
  let item: MapItem
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Tile(icon: item.icon, color: item.color.tint)
        Text(item.entry.name).font(.title2.bold()).lineLimit(2).truncationMode(.middle)
      }
      Text(item.detail).textSelection(.enabled).foregroundStyle(.secondary)
        .lineLimit(4).truncationMode(.middle)
      Divider()
      Text(bytes(item.entry.size) + " on disk").font(.title.bold())
      Text(item.exact).monospacedDigit().textSelection(.enabled)
      HStack {
        if let url = item.entry.url {
          Button("Show in Finder", systemImage: "magnifyingglass") { reveal(url) }.glassAction()
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).glassAction(primary: true)
      }
    }.padding(24).frame(width: 440).sheetStyle()
  }
}

private struct MapBreakdown: View {
  let slices: [DiskSlice]
  let entries: [DiskEntry]
  let total: Int64
  let subtitle: String
  let title: String
  let query: String
  let busy: Bool
  let small: Bool
  let open: (MapItem) -> Void
  @Local private var offset = 0

  var body: some View {
    let root = !slices.isEmpty
    let categories = Dictionary(uniqueKeysWithValues: slices.map { ($0.label(busy), $0.id) })
    let source = root ? slices.map { DiskEntry(name: $0.label(busy), size: $0.size) } : entries
    let filtered =
      query.isEmpty ? source : source.filter { $0.name.localizedStandardContains(query) }
    let start = offset < filtered.count ? offset : 0
    let items = filtered.dropFirst(start)
    let subset = start > 0 || !query.isEmpty
    let amount = subset ? items.reduce(Int64(0)) { $0 + $1.size } : total
    return Group {
      if items.isEmpty {
        ContentUnavailableView(
          query.isEmpty ? "No measured items" : "No matches",
          systemImage: query.isEmpty ? "internaldrive" : "magnifyingglass")
      } else {
        MapDisplay(
          entries: items, categories: categories, total: amount, title: subset ? "shown" : title,
          subtitle: subset ? "of " + bytes(total) : subtitle, small: small,
          reset: { offset = 0 },
          open: { item in
            if item.more { offset += MapDisplay.limit } else { open(item) }
          }
        )
        .id(start)
      }
    }.id(query).onChange(of: query) { offset = 0 }
  }
}

private struct MapDisplay: View {
  static let limit = 16
  private static let palette: [DiskGroup] = [
    .developer, .system, .support, .home, .apps, .caches, .containers, .media, .trash,
  ]
  let entries: ArraySlice<DiskEntry>
  let categories: [String: DiskGroup]
  let total: Int64
  let title: String
  let subtitle: String
  let small: Bool
  let reset: () -> Void
  let open: (MapItem) -> Void
  @AppStorage("spaceMapRectangles") private var rectangles = true
  @Local private var byName = false
  @Local private var hover: MapItem?
  @ReducedMotion private var reduce: Bool

  private func item(_ index: Int) -> MapItem {
    let entry = entries[index]
    let group = categories[entry.name]
    return MapItem(
      entry: entry, category: group, color: group ?? Self.palette[index % Self.palette.count])
  }

  private var bubbles: [MapItem] {
    var result = entries.indices.prefix(Self.limit).map(item)
    if entries.count > Self.limit {
      let rest = total - result.reduce(0) { $0 + $1.entry.size }
      result.append(
        MapItem(
          entry: DiskEntry(
            name: "\((entries.count - Self.limit).formatted()) more",
            size: rest), color: .remainder, more: true))
    }
    return result
  }

  var body: some View {
    GeometryReader { frame in
      let width = min(350, max(small ? 207 : 268, frame.size.width * (small ? 0.42 : 0.36)))
      let data = bubbles
      HStack(spacing: small ? 10 : 16) {
        VStack(spacing: 0) {
          headline
          GeometryReader { box in
            let weights = data.map { $0.entry.size }
            let layout = rectangles ? Treemap.frames(weights, in: box.size)
                                    : SpacePacking.frames(weights, in: box.size)
            ZStack(alignment: .topLeading) {
              ForEach(layout.indices, id: \.self) { i in
                let bubble = data[i]
                let rect = layout[i]
                let focused =
                  hover?.id == bubble.id
                  || (bubble.more && hover != nil && !data.contains { $0.id == hover?.id })
                Button {
                  open(bubble)
                } label: {
                  if rectangles {
                    MapTile(node: bubble, size: rect.size, focused: focused)
                  } else {
                    SpaceBubble(item: bubble, diameter: rect.width, focused: focused)
                  }
                }
                .buttonStyle(.plain).contentShape(rectangles ? AnyShape(Rectangle()) : AnyShape(Circle()))
                .accessibilityHidden(rect.isEmpty)
                .opacity(hover == nil || focused ? 1 : 0.59)
                .onHover { highlight($0, bubble) }
                .help(bubble.entry.name + " · " + bubble.exact)
                .accessibilityLabel(bubble.entry.name).accessibilityValue(bubble.exact)
                .position(x: rect.midX, y: rect.midY)
              }
            }
            .frame(width: box.size.width, height: box.size.height)
            .animation(reduce ? nil : FloppyStyle.response, value: hover?.id)
          }.padding(small ? 12 : 20)
          readout
        }
        .foregroundStyle(.white).background(MapBackground())
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.12)))
        ranking(height: frame.size.height).frame(width: width)
      }
    }
    .onChange(of: entries.first?.id) { hover = nil }
    .onChange(of: total) { hover = nil }
  }

  private var headline: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(bytes(total)).font(.system(size: small ? 26 : 34, weight: .semibold, design: .rounded))
          .tracking(-0.9)
        Text(title).font(.headline).foregroundStyle(.white.opacity(0.76))
        Spacer(minLength: 0)
      }.lineLimit(1).minimumScaleFactor(0.68)
      Text(subtitle).font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.74))
        .lineLimit(1).truncationMode(.middle)
    }
    .padding(.horizontal, small ? 16 : 22).padding(.top, small ? 14 : 20)
    .help("\(total.formatted()) bytes")
  }

  private var readout: some View {
    Group {
      if let hover {
        VStack(spacing: 3) {
          Text(hover.entry.name).font(.headline).truncationMode(.middle)
          Text(hover.exact + " · " + hover.percent(total)).monospacedDigit()
        }
      } else {
        Label(rectangles ? "Select a tile to explore" : "Select a bubble to explore", systemImage: "cursorarrow.click")
      }
    }
    .font(.callout).lineLimit(1).minimumScaleFactor(0.8)
    .foregroundStyle(.white.opacity(0.88)).padding(.horizontal, 10)
    .frame(maxWidth: .infinity).frame(height: small ? 47 : 56)
    .background(.black.opacity(0.18)).overlay(alignment: .top) {
      Divider().overlay(.white.opacity(0.08))
    }
  }

  private func ranking(height: CGFloat) -> some View {
    let rowHeight = max(40, min(66, (height - 60) / CGFloat(max(1, entries.count))))
    return VStack(spacing: 0) {
      HStack {
        if entries.startIndex > 0 {
          Button("All items", systemImage: "arrow.uturn.backward") { reset() }
            .buttonStyle(.plain).foregroundStyle(FloppyStyle.link)
        } else {
          Text(categories.isEmpty ? "Contents" : "Categories").font(.headline)
        }
        Spacer()
        Menu {
          Picker("Sort", selection: $byName) {
            Text("Largest first").tag(false)
            Text("Name").tag(true)
          }
        } label: {
          Label(byName ? "Name" : "Size", systemImage: "arrow.up.arrow.down")
        }.fixedSize().menuStyle(.borderlessButton).font(.callout)
        Button(rectangles ? "Show bubbles" : "Show treemap",
               systemImage: rectangles ? "circle.hexagongrid" : "rectangle.split.2x2") {
          rectangles.toggle()
        }.labelStyle(.iconOnly).help(rectangles ? "Show bubbles" : "Show treemap")
      }.padding(.horizontal, small ? 12 : 17).frame(height: 44)
        .background(Page.spaceMap.scenery.palette.accent.opacity(0.07))
      Divider()
      ScrollView {
        LazyVStack(spacing: 0) {
          let indices = byName ? entries.indices.sorted {
            entries[$0].name.localizedStandardCompare(entries[$1].name) == .orderedAscending
          } : Array(entries.indices)
          ForEach(indices, id: \.self) { index in
            row(item(index), height: rowHeight)
          }
        }.padding(small ? 4 : 7)
      }.scrollBounceBehavior(.basedOnSize)
    }.card(18)
  }

  private func row(_ node: MapItem, height: CGFloat) -> some View {
    let focused = node.id == hover?.id
    let tint = node.color.tint
    return Button {
      open(node)
    } label: {
      HStack(spacing: small ? 6 : 10) {
        Tile(icon: node.icon, color: tint, size: small ? 23 : 29)
        VStack(spacing: 4) {
          HStack(spacing: 4) {
            Text(node.entry.name).fontWeight(.medium).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(bytes(node.entry.size)).fontWeight(.semibold).monospacedDigit().fixedSize()
          }.font(small ? .callout : .body).lineLimit(1)
          HStack(spacing: 8) {
            GeometryReader { bar in
              Capsule().fill(FloppyStyle.ink.opacity(0.09))
                .overlay(alignment: .leading) {
                  Capsule().fill(tint).frame(width: node.share(total) * bar.size.width)
                }
            }.frame(height: 4)
            Text(node.percent(total)).font(.caption.monospacedDigit()).foregroundStyle(
              FloppyStyle.muted
            )
            .frame(width: 43, alignment: .trailing)
          }
        }
      }.padding(.horizontal, small ? 5 : 9).frame(height: height)
        .background(focused ? tint.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { highlight($0, node) }
    .help(node.detail + "\n" + node.exact)
    .accessibilityValue(node.exact)
    .contextMenu {
      if let url = node.entry.url {
        Button("Show in Finder", systemImage: "magnifyingglass") { reveal(url) }
      }
    }
  }

  private func highlight(_ inside: Bool, _ node: MapItem) {
    if inside { hover = node } else if hover?.id == node.id { hover = nil }
  }
}

private struct MapBackground: View {
  var body: some View {
    ZStack {
      Color(red: 0.036, green: 0.061, blue: 0.116)
      EllipticalGradient(
        colors: [.teal.opacity(0.22), .clear], center: .topLeading, endRadiusFraction: 0.85)
      EllipticalGradient(
        colors: [.indigo.opacity(0.32), .clear], center: .bottomTrailing, endRadiusFraction: 0.84)
      Canvas { context, size in
        // Keep the orbital guides faint so only the measured bubbles read as data.
        for index in 1...6 {
          let scale = CGFloat(index) * 0.24
          let w = size.width * scale
          let h = size.height * scale * 0.68
          let track = Path(ellipseIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
          let transform = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .rotated(by: -.pi / 7)
          context.stroke(track.applying(transform), with: .color(.white.opacity(0.08)),
                         lineWidth: 0.7)
        }
        CanvasArtwork.drawStars(context, size: size, opacity: 0.24)
      }
    }
  }
}

private struct SpaceBubble: View {
  let item: MapItem
  let diameter: CGFloat
  let focused: Bool
  @ReducedMotion private var reduce: Bool
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let color = item.color.tint
    let large = diameter >= 112
    let medium = diameter >= 76
    let iconSize = min(35, diameter * 0.19)
    ZStack {
      Circle().fill(color)
        .overlay {
          Circle().fill(
            RadialGradient(
              stops: [
                .init(color: .white.opacity(0.4), location: 0),
                .init(color: .white.opacity(0.02), location: 0.19),
                .init(color: .black.opacity(0.44), location: 0.51),
                .init(color: .black.opacity(0.51), location: 0.72),
                .init(color: .white.opacity(0.1), location: 1),
              ], center: UnitPoint(x: 0.29, y: 0.09), startRadius: 0, endRadius: diameter))
        }
        .overlay {
          Circle().strokeBorder(
            LinearGradient(
              colors: [.white.opacity(0.8), color.opacity(0.2), .white.opacity(0.45)],
              startPoint: .topLeading, endPoint: .bottomTrailing),
            lineWidth: min(1.3, diameter / 12))
        }
        .saturation(1.34)
        .shadow(color: color.opacity(focused ? 0.52 : 0.24), radius: min(18, diameter * 0.1), y: 3)
      if diameter > 26 {
        VStack(spacing: large ? 5 : 2) {
          Image(systemName: item.icon).font(
            .system(
              size: medium ? iconSize : diameter * 0.36,
              weight: .semibold))
          if large {
            Text(item.entry.name).font(.system(size: min(16, diameter * 0.091), weight: .semibold))
              .truncationMode(.middle)
          }
          if medium {
            Text(bytes(item.entry.size))
              .font(.system(size: min(24, diameter * 0.125), weight: .bold, design: .rounded))
              .tracking(-0.35)
          }
        }.lineLimit(1).minimumScaleFactor(0.78).frame(width: diameter * 0.84)
          .foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 3, y: 1)
          .background(contrast == .increased ? Color.black.opacity(0.7) : .clear, in: Capsule())
      }
    }
    .frame(width: diameter, height: diameter)
    .overlay { if focused { Circle().stroke(.white, lineWidth: 2) } }
    .scaleEffect(focused && !reduce ? 1.035 : 1)
    .contentShape(Circle())
    .environment(\.colorScheme, .dark)
  }
}

private struct MapTile: View {
  let node: MapItem
  let size: CGSize
  let focused: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: min(10, min(size.width, size.height) / 7))
    ZStack(alignment: .bottomLeading) {
      shape.fill(node.color.tint.gradient)
        .overlay(shape.fill(.black.opacity(focused ? 0.20 : 0.39)))
      if size.width > 58 && size.height > 30 {
        VStack(alignment: .leading, spacing: 3) {
          if size.height > 76 || size.width <= 86 { Image(systemName: node.icon).font(.title3) }
          if size.width > 86 {
            Text(node.entry.name).font(.headline).lineLimit(1).truncationMode(.middle)
          }
          if size.height > 50 {
            Text(bytes(node.entry.size)).font(.callout).monospacedDigit().lineLimit(1)
          }
        }.foregroundStyle(.white).padding(.horizontal, 9).padding(.bottom, 8)
      }
    }.overlay(shape.strokeBorder(.white.opacity(focused ? 1 : 0.16), lineWidth: focused ? 2 : 1))
      .frame(width: max(0, size.width - 3), height: max(0, size.height - 3)).clipped()
  }
}
