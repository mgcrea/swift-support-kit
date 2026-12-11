import SwiftUI

/// The sizes every piece of floating chrome shares: how big a press target is, how far a
/// cluster stands from the edge of what it floats over, and how large its text may grow.
///
/// The fleet's canvases each worked these out for themselves and drifted. Calque gave a
/// finger 44 points, Filiation 36 and Maquette's rail 30, and only Calque held its capsules
/// to a text size they could still hold. One set of numbers is what makes the apps feel
/// like one family, and the place a correction lands once.
public enum ChromeMetrics {
  #if os(iOS)
    /// A press target's width: a fingertip's 44 points (HIG, Layout).
    public static let targetWidth: CGFloat = 44
    /// A press target's height.
    public static let targetHeight: CGFloat = 44
    /// What a rail tile's square is padded by, all round, to make a 44-point target.
    public static let tileInset: CGFloat = 7
    /// The gap between rail tiles; the inset already separates them.
    public static let railSpacing: CGFloat = 0
    /// The chrome's text: a size a finger-sized control carries.
    public static let font = Font.body
  #else
    /// A press target's width: a pointer's.
    public static let targetWidth: CGFloat = 30
    /// A press target's height.
    public static let targetHeight: CGFloat = 28
    /// What a rail tile's square is padded by; the tile is the target on the Mac.
    public static let tileInset: CGFloat = 0
    /// The gap between rail tiles.
    public static let railSpacing: CGFloat = 2
    /// The chrome's text, the size of the Mac's own toolbar labels.
    public static let font = Font.callout
  #endif

  /// The square a rail tile draws its glyph and its highlight in, on every platform.
  public static let tileSide: CGFloat = 30
  /// The corner of a tile's highlight.
  public static let tileCornerRadius: CGFloat = 7
  /// The gap between two pieces of glass in a cluster: wide enough that they stay apart.
  public static let spacing: CGFloat = 8
  /// A cluster's margin from the edge of what it floats over.
  public static let margin: CGFloat = 12
  /// The corner of a panel or of a bar too wide to be a capsule. Past a few hundred points
  /// a capsule reads as a lozenge, not as a bar.
  public static let panelCornerRadius: CGFloat = 18
  /// The largest text the chrome grows to. Past it a stepper's figures and a bar's line no
  /// longer fit their capsules; the Large Content Viewer shows the controls bigger instead.
  public static let largestText = DynamicTypeSize.xxxLarge
  /// The rail's glass. Public so an app that hit-tests the pointer against the rail can
  /// use the same shape (Maquette does).
  public static let railShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
  /// The rail's margin from the canvas's edge, outside its glass.
  public static let railMargin: CGFloat = 10
  /// The symbol in the corner of a rail tile whose tool has kinds to choose from.
  public static let kindsMark = "righttriangle.fill"
}
