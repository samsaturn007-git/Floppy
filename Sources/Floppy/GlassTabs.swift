// Native macOS adaptation of Liquid Glass UI's GlassTabs / GlassLens.
// https://liquidglass.onemorethink.dev/r/liquid-glass.json — see Resources/Notices.txt.
import SwiftUI

/// A two-way switch. The selected capsule stretches slightly in transit and settles on its label.
struct GlassTabs: View {
  let title: String
  @Binding var first: Bool
  let leading: (String, String)
  let trailing: (String, String)
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.layoutDirection) private var direction
  @Environment(\.isEnabled) private var enabled
  @FocusState private var focused: Bool?

  var body: some View {
    HStack(spacing: 4) {
      option(true, leading)
      option(false, trailing)
    }
    .background {
      GeometryReader { frame in
        let width = (frame.size.width - 4) / 2
        GlassLens(
          position: (first == (direction == .leftToRight)) ? 0 : 1,
          width: width, solid: opaque || contrast == .increased || reduceMotion
        )
        .animation(reduceMotion ? nil : FloppyStyle.response, value: first)
      }.allowsHitTesting(false)
    }
    .padding(4)
    .background(FloppyStyle.ink.opacity(0.07), in: Capsule())
    .opacity(enabled ? 1 : 0.55)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(title)
    .onMoveCommand { move in
      guard enabled, move == .left || move == .right else { return }
      first = (move == .left) == (direction == .leftToRight)
      focused = first
    }
  }

  private func option(_ value: Bool, _ item: (String, String)) -> some View {
    Button {
      first = value
    } label: {
      Label(item.0, systemImage: item.1)
        .font(.body.weight(.medium))
        .foregroundStyle(first == value ? FloppyStyle.link : FloppyStyle.muted)
        .frame(maxWidth: .infinity, minHeight: 30).contentShape(Capsule())
    }.buttonStyle(RowButton(radius: 16, selected: first == value))
      .focused($focused, equals: value)
      .accessibilityAddTraits(first == value ? .isSelected : [])
  }
}

private struct GlassLens: View, Animatable {
  var position: CGFloat
  let width: CGFloat
  let solid: Bool
  var animatableData: CGFloat {
    get { position }
    set { position = newValue }
  }
  var body: some View {
    let travel = solid ? 0 : sin(position * .pi)
    Group {
      if solid {
        Capsule().fill(FloppyStyle.surface)
          .overlay(Capsule().strokeBorder(FloppyStyle.link))
      } else {
        Capsule().fill(FloppyStyle.surface.opacity(0.65))
          .glassEffect(.regular, in: Capsule())
      }
    }
    .frame(width: max(0, width), height: 30)
    .scaleEffect(x: 1 + 0.12 * travel, y: 1 + 0.20 * travel)
    .offset(x: (width + 4) * position)
  }
}
