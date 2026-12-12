#if os(macOS)
  import AppKit
  import Testing

  @testable import SupportKitSidebar

  @MainActor
  struct SidebarTableFeedbackTests {
    private func sidebarTable() -> NSTableView {
      let table = NSTableView()
      table.style = .sourceList
      table.draggingDestinationFeedbackStyle = .sourceList
      return table
    }

    @Test func offTurnsOffBothHighlights() {
      let table = sidebarTable()
      SidebarTableFeedback.configure(table, dropFeedback: .off)
      #expect(table.draggingDestinationFeedbackStyle == .none)
      #expect(table.selectionHighlightStyle == .none)
    }

    /// A list that reorders by drag needs the table's insertion line, which is its drop feedback.
    @Test func nativeKeepsTheDropFeedbackAndTurnsOffTheSelection() {
      let table = sidebarTable()
      SidebarTableFeedback.configure(table, dropFeedback: .native)
      #expect(table.draggingDestinationFeedbackStyle == .sourceList)
      #expect(table.selectionHighlightStyle == .none)
    }

    @Test func theDefaultIsOff() {
      #expect(SidebarTableFeedback().dropFeedback == .off)
    }
  }
#endif
