import SwiftUI

/// A column of tools down the leading edge of a canvas, on a rounded rectangle of glass,
/// that scrolls when the canvas is shorter than it is.
///
/// Calque's rail first, Maquette's from it. The rail is the frame; what is in it is the
/// app's: `ChromeRailTile`s, and `ChromeRailRule`s between groups of them.
///
/// ```swift
/// ChromeRail(Text("Tools")) {
///   ForEach(tools) { tool in
///     ChromeRailTile(
///       Text(tool.name), isSelected: tool == current, help: Text(tool.help)
///     ) { choose(tool) } icon: {
///       ToolGlyph(tool)
///     }
///   }
/// }
/// .padding(ChromeMetrics.railMargin)
/// ```
///
/// The text inside is held at the default size, as the system's tab bars are: the tiles are
/// fixed squares, and larger glyphs ran over the rail and each other. Each tile shows itself
/// in the Large Content Viewer instead.
public struct ChromeRail<Content: View>: View {
  private let label: Text
  private let content: Content

  /// - Parameters:
  ///   - label: what the rail is, for VoiceOver: "Tools".
  public init(_ label: Text, @ViewBuilder content: () -> Content) {
    self.label = label
    self.content = content()
  }

  public var body: some View {
    ViewThatFits(in: .vertical) {
      tiles
      ScrollView(.vertical) { tiles }
        .scrollIndicators(.never)
    }
    .padding(4)
    .glassEffect(.regular, in: ChromeMetrics.railShape)
    .dynamicTypeSize(...DynamicTypeSize.large)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(label)
  }

  private var tiles: some View {
    VStack(spacing: ChromeMetrics.railSpacing) { content }
  }
}

/// A rule between two groups of a rail's tiles, as wide as a tile: a bare `Divider` takes
/// all the width it is offered and would stretch the rail across the canvas.
public struct ChromeRailRule: View {
  public init() {}

  public var body: some View {
    Divider().frame(width: ChromeMetrics.tileSide)
  }
}

/// One tool of a `ChromeRail`. The selected tile is tinted with the accent; the one under
/// the pointer gets a faint wash, so the rail answers before the click.
///
/// A tile whose tool has kinds to choose from (an arc's three, a piece of furniture) says so
/// with a small mark in its corner, and takes a long press as well as a click. Without the
/// mark, Calque's rule that a second click opens the picker was found by nobody.
///
/// The glyph is the app's, and it may tint itself: the tile sets the foreground (the accent
/// while selected) and a glyph drawn in two tones reads `isSelected` itself.
public struct ChromeRailTile<Icon: View>: View {
  /// The mark in the corner of a tile with kinds.
  public static var kindsMark: String { "righttriangle.fill" }

  private let title: Text
  private let isSelected: Bool
  private let hasKinds: Bool
  private let help: Text
  private let action: () -> Void
  private let onLongPress: (() -> Void)?
  private let icon: Icon

  @State private var isHovered = false
  /// A plain button does not always grey its glyph when disabled, so the tile does.
  @Environment(\.isEnabled) private var isEnabled

  /// - Parameters:
  ///   - title: the tool's name, for VoiceOver and the Large Content Viewer.
  ///   - isSelected: whether it is the tool in use; VoiceOver hears it as selected.
  ///   - hasKinds: draws the corner mark.
  ///   - help: the tooltip: the tool's name and its key, or what a click on it will do.
  ///   - onLongPress: a long press, alongside the click, whose action still fires on release.
  public init(
    _ title: Text,
    isSelected: Bool,
    hasKinds: Bool = false,
    help: Text,
    action: @escaping () -> Void,
    onLongPress: (() -> Void)? = nil,
    @ViewBuilder icon: () -> Icon
  ) {
    self.title = title
    self.isSelected = isSelected
    self.hasKinds = hasKinds
    self.help = help
    self.action = action
    self.onLongPress = onLongPress
    self.icon = icon()
  }

  public var body: some View {
    let button = Button(action: action) {
      icon
        .frame(width: ChromeMetrics.tileSide, height: ChromeMetrics.tileSide)
        .overlay(alignment: .bottomTrailing) {
          if hasKinds {
            Image(systemName: Self.kindsMark)
              .font(.system(size: 6))
              .opacity(0.5)
              .padding(2)
          }
        }
        // The button is named for its tool; hidden, so VoiceOver reads neither the
        // symbols' own names nor the corner mark.
        .accessibilityHidden(true)
        // On iOS the square is padded to a finger's target; on the Mac it is the tile.
        .padding(ChromeMetrics.tileInset)
        .contentShape(.rect(cornerRadius: ChromeMetrics.tileCornerRadius))
    }
    .buttonStyle(.plain)

    Group {
      if let onLongPress {
        button.simultaneousGesture(LongPressGesture().onEnded { _ in onLongPress() })
      } else {
        button
      }
    }
    // The highlight stays the tile's square, whatever the target around it.
    .background {
      RoundedRectangle(cornerRadius: ChromeMetrics.tileCornerRadius)
        .fill(background)
        .frame(width: ChromeMetrics.tileSide, height: ChromeMetrics.tileSide)
    }
    .foregroundStyle(isSelected ? Color.accentColor : .primary)
    .opacity(isEnabled ? 1 : 0.35)
    .accessibilityLabel(title)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityShowsLargeContentViewer {
      Label {
        title
      } icon: {
        icon
      }
    }
    .onHover { isHovered = $0 }
    .animation(.easeOut(duration: 0.12), value: isHovered)
    .help(help)
  }

  private var background: Color {
    Self.highlight(isSelected: isSelected, isHovered: isHovered)
  }

  /// The tile's wash: the accent while selected, a little stronger under the pointer.
  nonisolated static func highlight(isSelected: Bool, isHovered: Bool) -> Color {
    if isSelected { return Color.accentColor.opacity(isHovered ? 0.24 : 0.18) }
    return isHovered ? Color.primary.opacity(0.08) : .clear
  }
}
