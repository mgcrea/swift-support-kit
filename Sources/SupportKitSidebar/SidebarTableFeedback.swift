#if os(macOS)
  import AppKit
  import SwiftUI

  /// Turns off the two highlights the sidebar's table draws on its own, so the rows can draw
  /// their own instead. Put it behind the `List`: `.background(SidebarTableFeedback())`.
  ///
  /// Its selection is a solid accent slab with white text, which outweighed everything else in
  /// the sidebar: a selected row draws `sidebarSelection` instead. Its drop feedback draws the
  /// row under a drag exactly like a selection, which says something false when the outline of
  /// a whole section (`sectionDropTarget`) or of one row (`sidebarDropOutline`) already says
  /// where the drag will land.
  ///
  /// SwiftUI has no say in either, so this finds the `NSTableView` behind the `List` it is put
  /// behind and sets them there.
  ///
  /// A list whose rows reorder by drag (`.onMove`) keeps the table's drop feedback with
  /// `dropFeedback: .native`: the line between two rows that shows where a dragged row will land
  /// is that same feedback, and nothing in this module draws it instead. Only the selection is
  /// then turned off. Silhouette's collections reorder this way (1.33.0).
  public struct SidebarTableFeedback: NSViewRepresentable {
    /// What happens to the table's own drop feedback.
    public enum DropFeedback: Sendable {
      /// Turned off: the rows' or sections' outlines say where a drag will land. The default.
      case off
      /// Left as the table draws it, for a list that reorders its rows by drag.
      case native
    }

    let dropFeedback: DropFeedback

    public init(dropFeedback: DropFeedback = .off) {
      self.dropFeedback = dropFeedback
    }

    public func makeNSView(context: Context) -> NSView {
      let view = NSView(frame: .zero)
      // Not yet in the hierarchy; one runloop hop later it is.
      DispatchQueue.main.async { [dropFeedback] in
        Self.apply(from: view, dropFeedback: dropFeedback)
      }
      return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
      Self.apply(from: nsView, dropFeedback: dropFeedback)
    }

    /// The nearest table: up from this view, one level at a time, so another table elsewhere in
    /// the window is never the one found.
    private static func apply(from view: NSView, dropFeedback: DropFeedback) {
      var ancestor = view.superview
      while let current = ancestor {
        if let table = firstTable(in: current) {
          configure(table, dropFeedback: dropFeedback)
          return
        }
        ancestor = current.superview
      }
    }

    /// Sets only what differs: `updateNSView` runs on every redraw, and a table re-lays itself
    /// out on each assignment, equal or not. `.native` leaves the drop style alone rather than
    /// restoring one, so the table keeps whichever its own style gave it.
    static func configure(_ table: NSTableView, dropFeedback: DropFeedback) {
      if dropFeedback == .off, table.draggingDestinationFeedbackStyle != .none {
        table.draggingDestinationFeedbackStyle = .none
      }
      if table.selectionHighlightStyle != .none {
        table.selectionHighlightStyle = .none
      }
    }

    private static func firstTable(in view: NSView) -> NSTableView? {
      if let table = view as? NSTableView { return table }
      for subview in view.subviews {
        if let table = firstTable(in: subview) { return table }
      }
      return nil
    }
  }
#endif
