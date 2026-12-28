#if os(macOS)
  import AppKit
  import Testing

  @testable import SupportKitUI

  /// The clipboard is the person's, whichever copy of the app a Copy button is pressed in.
  @Suite("Clipboard") @MainActor
  struct SupportClipboardTests {
    @Test func onlyADrivenCopyHasAPasteboardOfItsOwn() {
      let id = "io.mgcrea.tests"
      let driven = SupportClipboard.pasteboard(isDriven: true, bundleIdentifier: id)
      #expect(driven.name.rawValue == "io.mgcrea.tests.driven")
      #expect(SupportClipboard.pasteboard(isDriven: false, bundleIdentifier: id).name == .general)
      #expect(SupportClipboard.pasteboard().name == .general)
    }
  }
#endif
