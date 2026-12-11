import SwiftUI

extension View {
  /// A strip of controls over a canvas, on a capsule of glass: a tool's options, a slider
  /// of generations, a year scrubber, a notice with a button in it.
  ///
  /// Not interactive: the press response is for a single control, and a bar holds several,
  /// sliders and fields among them, which a bouncing capsule would fight. Its padding is the
  /// one every such strip used; its margin from the canvas is the app's.
  public func chromeBar() -> some View {
    padding(.horizontal, 14)
      .padding(.vertical, 7)
      .glassEffect(.regular, in: .capsule)
  }

  /// A panel or a wide bar floating over the content, on a rounded rectangle of glass: a
  /// transport across a window, a find bar, a card, a dialog over a canvas.
  ///
  /// Glass only, with no padding or margin: those differ with what the panel holds (a
  /// transport wants more room than a find bar), and an app that wants two panels to read as
  /// a pair gives them the same corner, which is what this fixes. `.regular`, never
  /// `.clear`: text moves behind it and what is on it has to stay readable.
  public func chromePanel(
    cornerRadius: CGFloat = ChromeMetrics.panelCornerRadius
  ) -> some View {
    chromePanel(in: .rect(cornerRadius: cornerRadius, style: .continuous))
  }

  /// A panel on glass of any shape: a capsule for a one-line label with padding of its own,
  /// or a `ConcentricRectangle` for an iPhone bar that follows the screen's corners.
  public func chromePanel(in shape: some Shape) -> some View {
    glassEffect(.regular, in: shape)
  }
}
