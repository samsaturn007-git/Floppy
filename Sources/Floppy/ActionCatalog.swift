import Core
import SwiftUI

enum ToolCommand: String, CaseIterable, Identifiable {
  case utilities = "Desktop tools"
  case studio = "Media tools", redact = "Redact", docs = "PDF tools", recipes = "QR & invoice"
  case choose = "Choose files", find = "Find files", shelf = "Open shelf", add = "Add to shelf"
  case scan = "Scan folder", compare = "Compare", organize = "Organize", backup = "Review copy"
  case uninstall = "App removal", look = "Quick Look", reveal = "Finder", details = "Details"
  case name = "Copy name", path = "Copy path", terminal = "Terminal", fit = "Fit image"
  case duplicate = "Duplicate", copy = "Copy to", move = "Move to", rename = "Rename", zip = "ZIP"
  case share = "AirDrop", encrypt = "Encrypt", verify = "Verify", pin = "Pin offline", cloud = "Offload"
  case restore = "Restore", sample = "Try sample", agents = "Agents", rules = "Automations", help = "Help"
  var id: Self { self }
  var symbol: String {
    switch self {
    case .utilities: "switch.2"
    case .studio: "slider.horizontal.3"
    case .redact: "eye.slash"
    case .docs: "doc.richtext"
    case .recipes: "qrcode"
    case .choose: "doc.badge.plus"
    case .find: "magnifyingglass"
    case .shelf: "tray.full"
    case .add: "tray.and.arrow.down"
    case .scan: "doc.text.magnifyingglass"
    case .compare: "rectangle.on.rectangle"
    case .organize: "folder.badge.gearshape"
    case .backup: "externaldrive"
    case .uninstall: "trash"
    case .look: "eye"
    case .reveal: "folder"
    case .details: "info.circle"
    case .name: "character.cursor.ibeam"
    case .path: "link"
    case .terminal: "terminal"
    case .fit: "photo"
    case .duplicate: "plus.square.on.square"
    case .copy: "doc.on.doc"
    case .move: "arrow.right.doc.on.clipboard"
    case .rename: "pencil"
    case .zip: "doc.zipper"
    case .share: "airplayaudio"
    case .encrypt: "lock.shield"
    case .verify: "checkmark.shield"
    case .pin: "pin"
    case .cloud: "icloud.and.arrow.up"
    case .restore: "arrow.uturn.backward"
    case .sample: "play.rectangle"
    case .agents: "point.3.connected.trianglepath"
    case .rules: "bolt"
    case .help: "questionmark.circle"
    }
  }
  var effect: String {
    switch self {
    case .utilities: "Desktop Utilities clipboard paste queue screenshot region window display color focus awake cleaning theme emoji lock mute Music playback Mail browser tabs privacy security ClamAV"
    case .studio: "Convert edit crop rotate resize collage WebP watermark OCR QR form portrait passport signature ID print sheet video audio GIF split speed mute proxy remux transcode clip join"
    case .redact: "Share a redacted copy with opaque masks, detect faces and private text"
    case .docs: "Merge split reorder compress number print sign protect unlock Office HTML text editable RTF OCR pages"
    case .recipes: "Create QR Wi-Fi link text UPI and GST invoice"
    case .terminal: "Open folder in Terminal"
    case .share: "Send readable files to a nearby recipient"
    case .encrypt: "Prepare an encrypted copy"
    case .cloud: "Review account and upload"
    case .pin: "Save a verified offline snapshot"
    case .verify: "Read locally and check SHA-256"
    case .add: "Remember references only"
    case .move: "Review a same-volume move"
    case .zip: "Review a new archive"
    case .rename: "Preview numbered names"
    case .copy, .duplicate: "Review verified local copies"
    case .uninstall: "Review app and support data"
    default: rawValue
    }
  }
}

struct ToolSelection {
  enum Context: String, CaseIterable {
    case empty = "Launcher", image = "Image", pdf = "PDF", video = "Video", audio = "Audio"
    case general = "File", batch = "Files", mixed = "Mixed", folder = "Folder", app = "Application"
  }
  var context = Context.empty
  var urls = [URL]()
  var files = [Item]()
  var warning = ""
  var title: String {
    urls.isEmpty ? "Choose a file or drop it here" : urls.count == 1 ? urls[0].name : "\(urls.count) items"
  }

  init(_ urls: [URL] = [], excluded: Set<String> = []) {
    self.urls = urls
    guard !urls.isEmpty else { return }
    if urls.count == 1, let url = urls.first, (try? Stamp(url, directory: true)) != nil {
      context = url.pathExtension.lowercased() == "app" ? .app : .folder
      return
    }
    files = urls.compactMap { url in
      guard (try? LocalSelection.checkURL(url, excluded: excluded)) != nil else { return nil }
      return try? Item(url)
    }
    if files.count != urls.count || Set(files.map(\.stamp.key)).count != files.count {
      context = .mixed
      warning = "Choose ordinary local files together. Folders, links, protected or repeated items need a separate selection."
      files = []
    } else if urls.count > 1 {
      context = Set(files.map { SearchHit.kind($0.name) }).count > 1 ? .mixed : .batch
      if context == .mixed { warning = "Only compatible tools are shown. Select like formats for more options." }
    } else {
      switch SearchHit.kind(urls[0].name) {
      case "Image", "Screenshot": context = .image
      case "PDF": context = .pdf
      case "Audio": context = .audio
      case "Video": context = .video
      default: context = .general
      }
    }
  }

  var conversions: [ToolCommand] {
    if context == .empty { return [.recipes] }
    guard !files.isEmpty else { return [] }
    let recipes = Recipe.available(files)
    var tools = [ToolCommand]()
    if recipes.contains(where: { !$0.document }) { tools.append(.studio) }
    if recipes.contains(.redact) { tools.append(.redact) }
    if recipes.contains(.pdf) { tools.append(.docs) }
    return tools
  }
  var defaults: [ToolCommand] {
    let tool = conversions.first ?? .details
    switch context {
    case .empty: return [.choose, .find, .shelf, .scan, .recipes, .utilities]
    case .app: return [.uninstall, .reveal, .path, .name, .terminal, .help]
    case .folder: return [.scan, .organize, .compare, .pin, .backup, .reveal]
    case .batch, .mixed:
      return files.isEmpty ? [.reveal, .path, .name, .choose, .find, .help] : [.add, .copy, .move, .rename, .zip, conversions.first ?? .share]
    case .image: return [.look, .reveal, .add, tool, files.first.map(FittedJPEG.supports) == true ? .fit : .name, .backup]
    case .pdf: return [.look, .reveal, .add, tool, .encrypt, .rename]
    case .video: return [.look, .reveal, .add, tool, .cloud, .backup]
    case .audio: return [.look, .reveal, .add, tool, .share, .verify]
    case .general: return [.look, .reveal, .add, tool, .path, .backup]
    }
  }
  var available: [ToolCommand] {
    var list = defaults + conversions
    if !urls.isEmpty { list += [.name, .path, .reveal] }
    if urls.count == 1 && (!files.isEmpty || context == .folder || context == .app) { list.append(.terminal) }
    if !files.isEmpty {
      list += [.add, .copy, .move, .duplicate, .rename, .zip, .verify, .share, .backup, .cloud]
      if Set(files.map(\.url.parent)).count == 1 { list.append(.organize) }
      if files.count == 1 { list += [.details, .look, .encrypt, .pin] }
    }
    list += [.utilities, .find, .shelf, .choose, .restore, .sample, .agents, .rules, .help]
    var seen = Set<ToolCommand>()
    return list.filter { seen.insert($0).inserted }
  }
  func preferred(_ preferences: [String: [String]]) -> [ToolCommand] {
    let valid = available
    let pinned = preferences[context.rawValue]?.compactMap(ToolCommand.init(rawValue:)).filter(valid.contains) ?? []
    var seen = Set<ToolCommand>()
    let ordered = (pinned + defaults).filter { seen.insert($0).inserted }
    return Array(ordered.prefix(min(8, max(6, pinned.count))))
  }
}

struct CommandWheel: View {
  let commands: [ToolCommand]
  let label: String
  let run: (ToolCommand) -> Void
  let cancel: () -> Void
  var body: some View {
    ZStack {
      Circle().stroke(FloppyStyle.jade.opacity(0.23), lineWidth: 2).frame(width: 218, height: 218)
      Button(action: cancel) {
        VStack(spacing: 5) {
          Image(systemName: "xmark").font(.headline)
          Text(label).lineLimit(2).font(.callout.weight(.semibold)).multilineTextAlignment(.center)
        }.padding(6).frame(width: 102, height: 102)
          .glassDisc(tint: FloppyStyle.selected, interactive: true).foregroundStyle(FloppyStyle.link)
      }.buttonStyle(.plain).accessibilityLabel("Cancel Quick Actions")
      ForEach(Array(commands.enumerated()), id: \.element) { index, action in
        let angle = Double(index) * 2 * .pi / Double(commands.count)
        Button { run(action) } label: {
          VStack(spacing: 5) {
            Image(systemName: action.symbol).font(.title3.weight(.medium)).foregroundStyle(FloppyStyle.link)
            Text(action.rawValue).lineLimit(1).minimumScaleFactor(0.85).font(.caption.weight(.medium))
          }.frame(width: 88, height: 54)
        }.buttonStyle(RowButton(radius: 14)).glassPlate(14, interactive: true).help(action.effect)
          .offset(x: 130 * sin(angle), y: -119 * cos(angle))
      }
    }.frame(width: 352, height: 302)
  }
}
