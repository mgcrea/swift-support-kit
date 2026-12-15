import Foundation
import SupportKitSidebar
import Testing

struct LibraryRowsTests {
  @Test func foldersKeepFirstSpellingAndCountExactComponents() {
    var index = LibraryFolderIndex()
    for folder in ["Day 10", "", "Day 2", "DAY 2", "Café", "CAFE\u{301}", "Cafe"] {
      index.add(folder)
    }
    #expect(index.names.filter { $0.hasPrefix("Day") } == ["Day 2", "Day 10"])
    #expect(index.names.contains("Café"))
    #expect(index.names.count == 4)
    #expect(index["day 2"] == 2)
    #expect(index["café"] == 2)
    #expect(index["Cafe"] == 1)
    #expect(index["Day"] == 0)
  }

  @Test func customKeyMatchesTheAppsSelectionRules() {
    var index = LibraryFolderIndex(key: { $0.folding(options: .caseInsensitive, locale: nil) })
    index.add("Straße")
    index.add("STRASSE")
    #expect(index.names == ["Straße"])
    #expect(index["strasse"] == 2)
  }

  #if os(macOS)
    @MainActor @Test func disclosureIsIndependentPerLibrary() {
      let state = LibraryDisclosureState()
      let first = UUID()
      let second = UUID()
      state.expanded(first).wrappedValue = true
      #expect(state.expanded(first).wrappedValue)
      #expect(!state.expanded(second).wrappedValue)
      state.expanded(first).wrappedValue = false
      #expect(!state.expanded(first).wrappedValue)
    }
  #endif
}
