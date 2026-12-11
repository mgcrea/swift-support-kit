import SwiftUI

/// A control floating over a canvas, a map or a transcript: a glyph or a short value in a
/// press target of `ChromeMetrics`' size, the whole target answering the pointer.
///
/// It draws no glass of its own. Put it in a `ChromeGroup`, alone or beside the buttons it
/// belongs with, and the group draws the capsule.
///
/// ```swift
/// ChromeCluster {
///   ChromeGroup {
///     ChromeButton("Zoom to Fit", systemImage: "viewfinder", shortcut: .init("0")) { fit() }
///   }
///   ChromeGroup {
///     ChromeButton("Zoom Out", systemImage: "minus", shortcut: .init("-")) { zoomOut() }
///     ChromeButton(Text("Scale \(title)"), help: Text("Show at 1:100"), action: reset) {
///       Text(title).monospacedDigit()
///     }
///     ChromeButton("Zoom In", systemImage: "plus", shortcut: .init("+")) { zoomIn() }
///   }
/// }
/// ```
///
/// What the four details are for, each of which an app once got wrong:
/// - **The whole target answers.** A plain button hits only its label's own frame, which
///   for a minus is a line a point and a half tall: a click beside it fell through to the
///   glass, which bounced as though pressed and did nothing.
/// - **The shortcut is named, not bound** (`ChromeShortcut`): bind it on the menu command.
/// - **The label is the accessibility label**, so VoiceOver and Voice Control say "Zoom Out"
///   rather than "minus".
/// - **The Large Content Viewer** shows the control bigger, since the chrome stops growing
///   with the text at `ChromeMetrics.largestText`.
public struct ChromeButton<Label: View>: View {
  private let title: Text
  private let shortcut: KeyboardShortcut?
  private let help: Text?
  private let hint: Text?
  private let minWidth: CGFloat?
  private let isPadded: Bool
  private let action: () -> Void
  private let label: Label

  /// A button showing `label`, a value such as "1:100" or "150%".
  ///
  /// - Parameters:
  ///   - title: what it does, for VoiceOver and Voice Control: "Scale 1:100".
  ///   - shortcut: the menu command's shortcut, named in the help.
  ///   - help: the tooltip, when it should say more than `title`.
  ///   - hint: what pressing it does, when the title says what it shows.
  ///   - minWidth: the label's own least width, inside the button's margins, so a figure
  ///     that changes width ("1:100", "1:1000") does not move its neighbours.
  public init(
    _ title: Text,
    shortcut: KeyboardShortcut? = nil,
    help: Text? = nil,
    hint: Text? = nil,
    minWidth: CGFloat? = nil,
    action: @escaping () -> Void,
    @ViewBuilder label: () -> Label
  ) {
    self.title = title
    self.shortcut = shortcut
    self.help = help
    self.hint = hint
    self.minWidth = minWidth
    isPadded = true
    self.action = action
    self.label = label()
  }

  public var body: some View {
    Button(action: action) {
      label
        .frame(minWidth: minWidth)
        .padding(.horizontal, isPadded ? 6 : 0)
        .frame(minWidth: ChromeMetrics.targetWidth, minHeight: ChromeMetrics.targetHeight)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .font(ChromeMetrics.font)
    .help(ChromeShortcut.help(help ?? title, shortcut: shortcut))
    .accessibilityLabel(title)
    .accessibilityHint(hint ?? Text(verbatim: ""))
    .accessibilityShowsLargeContentViewer()
  }
}

extension ChromeButton where Label == Image {
  /// A button showing an SF Symbol, named `titleKey`, a key in the app's catalog.
  public init(
    _ titleKey: LocalizedStringKey,
    systemImage: String,
    shortcut: KeyboardShortcut? = nil,
    help: Text? = nil,
    action: @escaping () -> Void
  ) {
    title = Text(titleKey)
    self.shortcut = shortcut
    self.help = help
    hint = nil
    minWidth = nil
    isPadded = false
    self.action = action
    label = Image(systemName: systemImage)
  }
}

/// Buttons that belong together on one capsule of glass: − 100% +, or a button alone.
///
/// Interactive glass, so the capsule answers a press as a button does. Every child is a
/// control, which is what that response is for; a bar holding a slider or a field is a
/// `chromeBar()`, whose glass does not bounce.
public struct ChromeGroup<Content: View>: View {
  private let content: Content

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public var body: some View {
    HStack(spacing: 0) { content }
      .glassEffect(.regular.interactive(), in: .capsule)
      .accessibilityElement(children: .contain)
  }
}

/// Groups, toggles and bars floating together in one corner: one `GlassEffectContainer`,
/// so they sample what is under them as one surface and morph as they come and go, set
/// `ChromeMetrics.spacing` apart so that none merges into its neighbour.
///
/// It caps the text size at `ChromeMetrics.largestText`, and adds no margin: the app
/// places the cluster, usually `.padding(ChromeMetrics.margin)` from its corner.
public struct ChromeCluster<Content: View>: View {
  private let axis: Axis
  private let alignment: Alignment
  private let content: Content

  public init(
    _ axis: Axis = .horizontal,
    alignment: Alignment = .center,
    @ViewBuilder content: () -> Content
  ) {
    self.axis = axis
    self.alignment = alignment
    self.content = content()
  }

  public var body: some View {
    GlassEffectContainer(spacing: ChromeMetrics.spacing) {
      switch axis {
      case .horizontal:
        HStack(alignment: alignment.vertical, spacing: ChromeMetrics.spacing) { content }
      case .vertical:
        VStack(alignment: alignment.horizontal, spacing: ChromeMetrics.spacing) { content }
      }
    }
    .dynamicTypeSize(...ChromeMetrics.largestText)
  }
}
