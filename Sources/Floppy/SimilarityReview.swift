import Core
import SwiftUI

struct SimilarityReview: View {
  @EnvironmentObject private var model: Model
  @Environment(\.dismiss) private var dismiss
  @Local private var kind = Similarity.Kind.images
  @Local private var report: Similarity.Report?
  @Local private var operation: Task<Void, Never>?
  @Local private var generation = UUID()
  @Local private var message = ""
  @Local private var fraction: Double = 0
  @Local private var focused: Item?

  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        Label("Similar media", systemImage: "square.on.square").font(.title2.weight(.semibold))
        Spacer()
        Picker("Compare", selection: $kind) {
          ForEach(Similarity.Kind.allCases) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).fixedSize().disabled(operation != nil)
      }
      Text(kind.evidence + ". Sampling can miss differences. Check each original before making changes.")
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if let report, !report.pairs.isEmpty {
        List(report.pairs) { pair in
          VStack(spacing: 8) {
            HStack {
              Text("Possible match").font(.callout.weight(.semibold))
              Spacer()
              if let seconds = pair.duration { Text(String(format: "≈ %.1f s", seconds)) }
            }.foregroundStyle(FloppyStyle.link)
            row(pair.first)
            row(pair.second)
          }.padding(.vertical, 7)
        }.listSurface()
      } else if operation != nil {
        VStack(spacing: 10) {
          ScanArtwork(fraction: fraction).frame(width: 222, height: 222).scaleEffect(0.68).frame(height: 158)
          ProgressView(value: fraction).frame(width: 190)
          Text(message + " · \(Int(fraction * 100))%").monospacedDigit()
          Button("Stop") { stop(); message = "Comparison stopped." }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ContentUnavailableView(report == nil ? "Compare local files" : "No likely matches",
          systemImage: "square.on.square", description: Text(message.isEmpty
            ? "Only files in this scan are read. Cloud placeholders and known exact pairs are skipped."
            : message)).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      if let report {
        Text("\(report.compared) sampled · \(report.skipped) skipped · \(report.pairs.count) possible pairs"
          + (report.limited ? " · Compared up to 128 prior samples per group." : ""))
          .font(.callout).foregroundStyle(.secondary)
      }
      Divider()
      HStack {
        Text("Review only. These results never select files for removal.")
          .foregroundStyle(.secondary).font(.callout)
        Spacer()
        Button("Done") {
          if operation == nil || confirm("Abort comparison?", "Unfinished results will be discarded.", "Abort and Close", destructive: true) {
            stop()
            dismiss()
          }
        }.keyboardShortcut(.cancelAction)
        Button("Compare") { compare() }.buttonStyle(WorkspaceAction())
          .disabled(operation != nil || model.folderLoading || model.selectionRoot == nil)
      }
    }.padding(22).frame(width: 650, height: 476)
      .onChange(of: kind) { reset() }
      .onChange(of: model.scanRevision) { reset() }
      .onChange(of: model.duplicates) { reset() }
      .onChange(of: model.storageExclusions) { reset() }
      .interactiveDismissDisabled(operation != nil)
      .onDisappear { stop() }
      .sheet(item: $focused) { file in Inspector(f: file).sheetStyle() }
  }

  private func row(_ item: Item) -> some View {
    HStack {
      FileGlyph(category: item.category)
      VStack(alignment: .leading) {
        Text(item.name).font(.headline)
        Text(item.url.parent.path).font(.callout).foregroundStyle(.secondary)
      }.lineLimit(1).truncationMode(.middle)
      Spacer()
      Text(bytes(item.size)).monospacedDigit()
      Button("Inspect") { focused = item }
      Button("Quick Look", systemImage: "eye") {
        if item.stamp.matches(item.url) { Preview.shared.show(item.url) }
        else { reset(); message = "A file changed. Scan the folder again." }
      }.help("Quick Look").labelStyle(.iconOnly).accessibilityLabel("Preview " + item.name)
    }.buttonStyle(.borderless)
  }

  private func reset() {
    stop()
    report = nil
    message = ""
    fraction = 0
  }

  private func stop() {
    generation = UUID()
    operation?.cancel()
    operation = nil
  }

  private func compare() {
    guard let root = model.selectionRoot else { return }
    reset()
    let token = generation, files = model.scan.files, excluded = model.storageExclusions
    let matches = model.duplicates, type = kind
    message = "Checking local files…"
    operation = Task {
      let job = Task.detached(priority: .utility) {
        try await Similarity.compare(files, kind: type, root: root, excluded: excluded, exact: matches) { n, total in
          DispatchQueue.main.async {
            guard generation == token else { return }
            fraction = Double(n) / Double(max(1, total))
            message = "Comparing local media…"
          }
        }
      }
      let result = await withTaskCancellationHandler { await job.result } onCancel: { job.cancel() }
      guard !Task.isCancelled, token == generation else { return }
      operation = nil
      switch result {
      case .success(let value): report = value; message = "Try another media type or scan a different folder."
      case .failure(let error): message = error.localizedDescription
      }
    }
  }
}
