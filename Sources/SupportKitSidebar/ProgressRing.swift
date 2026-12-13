import SwiftUI

/// A run's progress where a row's count or status sits: a ring filling in `tint`, over a faint
/// track. Spins, as a small `ProgressView`, while `fraction` is nil and how far it has got is
/// not known yet.
///
/// Drawn rather than a circular `ProgressView(value:)`: the Mac draws that one grey in a window
/// that is not in front, so a run in a window behind another lost its colour. A ring stroked in
/// the accent keeps it, as the selection outline does. Carbone's `QueueRing` first, in its
/// sidebar and document list; Silhouette's sidebar shows a batch with it.
///
/// ```swift
/// if let fraction = run.fraction {
///   HStack { label; Spacer(minLength: 0); ProgressRing(fraction: fraction, size: 13) }
/// } else {
///   label.badge(count)
/// }
/// ```
public struct ProgressRing: View {
  private let fraction: Double?
  private let size: CGFloat
  private let tint: Color

  /// - Parameters:
  ///   - fraction: 0 to 1, or nil while it is not known; values outside are clamped.
  ///   - size: the ring's width and height. 13 sits in a sidebar row's badge, 14 in a list row.
  ///   - tint: the filled part's colour.
  public init(fraction: Double?, size: CGFloat = 14, tint: Color = .accentColor) {
    self.fraction = fraction
    self.size = size
    self.tint = tint
  }

  public var body: some View {
    if let fraction {
      let clamped = min(max(fraction, 0), 1)
      ZStack {
        Circle().stroke(.quaternary, lineWidth: 2.5)
        Circle()
          // A sliver from the start, so a run at 0 % still reads as started.
          .trim(from: 0, to: max(0.03, clamped))
          .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .rotationEffect(.degrees(-90))
          .animation(.easeOut(duration: 0.3), value: clamped)
      }
      .frame(width: size, height: size)
      .accessibilityElement()
      .accessibilityValue(Text(clamped, format: .percent.precision(.fractionLength(0))))
    } else {
      ProgressView().controlSize(.small).frame(width: size, height: size)
    }
  }
}
