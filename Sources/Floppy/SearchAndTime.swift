// macOS adaptations of SwiftPieces MatchHighlight and RelativeTime by Saivion Hayes.
// https://swiftpieces.com/r/MatchHighlight.json and https://swiftpieces.com/r/RelativeTime.json
// Copyright (c) 2026 Saivion Hayes. MIT + Commons Clause, see Resources/Notices.txt.
import SwiftUI

struct MatchHighlight: View {
  let text: String
  let query: String
  @Environment(\.locale) private var locale

  init(_ text: String, query: String) {
    self.text = text
    self.query = query
  }

  var body: some View {
    if query.isEmpty {
      Text(verbatim: text)
    } else {
      Text(attributed).accessibilityLabel(text)
    }
  }

  private var attributed: AttributedString {
    var out = AttributedString(text)
    let words = Self.queryWords(query, locale: locale).sorted { $0.count > $1.count }
    guard !words.isEmpty else { return out }
    // Match anywhere in filenames. Skip characters we've already marked.
    var start = text.startIndex
    while start < text.endIndex {
      let match = words.lazy.compactMap {
        Self.prefixEnd(of: text[start...], folded: $0, locale: locale)
      }.first
      if let end = match,
        let lower = AttributedString.Index(start, within: out),
        let upper = AttributedString.Index(end, within: out)
      {
        out[lower..<upper].backgroundColor = Color(light: 0xFFDE87, dark: 0x85E699)
        out[lower..<upper].foregroundColor = .black
        start = end
      } else {
        start = text.index(after: start)
      }
    }
    return out
  }
  private static func fold(_ s: some StringProtocol, _ locale: Locale) -> String {
    s.folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
  }

  private static func queryWords(_ query: String, locale: Locale) -> [String] {
    query.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }).map { fold($0, locale) }
      .filter { !$0.isEmpty }
  }

  /// The span of `text` whose folded form starts with `folded`, measured in the original characters, so a
  /// folded "pate" marks all four letters of "Pâté".
  private static func prefixEnd(of text: Substring, folded: String, locale: Locale) -> String.Index?
  {
    var end = text.startIndex
    while end < text.endIndex {
      end = text.index(after: end)
      let head = fold(text[text.startIndex..<end], locale)
      if head == folded { return end }
      if !folded.hasPrefix(head) { return nil }
    }
    return nil
  }

}

struct RelativeTime: View {
  let date: Date
  @Environment(\.locale) private var locale
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Local private var now = Date()

  var body: some View {
    Text(relative(.short))
      .monospacedDigit().lineLimit(1)
      .contentTransition(.opacity)
      .task(id: date) {
        while !Task.isCancelled {
          withAnimation(reduceMotion ? nil : FloppyStyle.response) { now = Date() }
          try? await Task.sleep(for: .seconds(Self.nextChange(since: date, at: now)))
        }
      }
      .help(date.formatted())
      .accessibilityLabel(relative(.full))
  }
  private func relative(_ units: RelativeDateTimeFormatter.UnitsStyle) -> String {
    let seconds = now.timeIntervalSince(date)
    if abs(seconds) < 60 { return String(localized: "just now") }
    let formatter = RelativeDateTimeFormatter()
    formatter.locale = locale
    formatter.dateTimeStyle = .named
    formatter.unitsStyle = units
    formatter.formattingContext = .beginningOfSentence
    return formatter.localizedString(for: date, relativeTo: now)
  }

  /// Seconds until the relative wording next changes: the next whole minute, hour or day since `date`.
  private static func nextChange(since date: Date, at now: Date) -> Double {
    let elapsed = abs(now.timeIntervalSince(date))
    let step: Double = elapsed < 3_600 ? 60 : elapsed < 86_400 ? 3_600 : 86_400
    let remaining = step - elapsed.truncatingRemainder(dividingBy: step)
    return max(remaining + 0.05, 1)
  }
}
