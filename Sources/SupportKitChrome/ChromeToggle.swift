import SwiftUI

/// A switch floating over a canvas or a map, on its own capsule of glass: a view option
/// turned on for a minute and off again, such as a pinned header, the ground in a 3D view
/// or a map's life path.
///
/// On, its glass takes the accent at part strength, and its glyph the accent and its filled
/// variant. The fleet had three looks for "on" (an accent glyph on plain glass, tinted glass,
/// an accent glyph on a material circle) and this keeps the parts of them that work: at full
/// strength the glass deepened an orange accent to a red that read as a warning, and the
/// filled symbol says "on" to someone who cannot tell the colours apart (Differentiate
/// Without Color).
public struct ChromeToggle: View {
  private let title: Text
  private let systemImage: String
  @Binding private var isOn: Bool
  private let showsTitle: Bool
  private let shortcut: KeyboardShortcut?
  private let help: Text?

  /// - Parameters:
  ///   - titleKey: what it switches, a key in the app's catalog: "Ground".
  ///   - systemImage: the glyph; drawn filled while on, where the symbol has a fill.
  ///   - showsTitle: the title beside the glyph, for an option a glyph cannot name alone.
  ///   - shortcut: the menu command's shortcut, named in the help.
  ///   - help: the tooltip, when it should say more than the title.
  public init(
    _ titleKey: LocalizedStringKey,
    systemImage: String,
    isOn: Binding<Bool>,
    showsTitle: Bool = false,
    shortcut: KeyboardShortcut? = nil,
    help: Text? = nil
  ) {
    self.init(
      Text(titleKey), systemImage: systemImage, isOn: isOn, showsTitle: showsTitle,
      shortcut: shortcut, help: help)
  }

  /// A toggle titled by a `Text` the app built: one with a translator's comment, or a
  /// table of its own.
  public init(
    _ title: Text,
    systemImage: String,
    isOn: Binding<Bool>,
    showsTitle: Bool = false,
    shortcut: KeyboardShortcut? = nil,
    help: Text? = nil
  ) {
    self.title = title
    self.systemImage = systemImage
    _isOn = isOn
    self.showsTitle = showsTitle
    self.shortcut = shortcut
    self.help = help
  }

  public var body: some View {
    Toggle(isOn: $isOn) {
      Group {
        if showsTitle {
          Label {
            title
          } icon: {
            icon
          }
          .labelStyle(.titleAndIcon)
          .padding(.horizontal, 10)
        } else {
          icon
        }
      }
      .frame(minWidth: ChromeMetrics.targetWidth, minHeight: ChromeMetrics.targetHeight)
      .contentShape(.capsule)
    }
    .toggleStyle(.button)
    .buttonStyle(.plain)
    .font(ChromeMetrics.font)
    .glassEffect(Self.glass(isOn: isOn), in: .capsule)
    .help(ChromeShortcut.help(help ?? title, shortcut: shortcut))
    .accessibilityLabel(title)
    .accessibilityShowsLargeContentViewer()
  }

  /// The glyph, filled and in the accent while on. The glass's tint alone is not enough: in
  /// a window that is not key the glass mutes it, and an "on" toggle beside an "off" one
  /// looked the same (Calque's 3D view, 2026-12-11).
  private var icon: some View {
    Image(systemName: systemImage)
      .symbolVariant(isOn ? .fill : .none)
      .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
  }

  /// The glass of a toggle that is on or off.
  public static func glass(isOn: Bool) -> Glass {
    isOn ? .regular.tint(.accentColor.opacity(0.4)).interactive() : .regular.interactive()
  }
}
