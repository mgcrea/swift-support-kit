import SwiftUI
import Testing

@testable import SupportKitChrome

/// The tooltips' shortcut glyphs. What the chrome is for — targets, glass, the Large Content
/// Viewer — is layout and is checked in a running app; what a test can hold is that every
/// app names a shortcut the way the menu bar does.
@Suite struct ChromeShortcutTests {
  @Test func modifiersComeInTheMenuBarsOrder() {
    let all = KeyboardShortcut("k", modifiers: [.command, .shift, .option, .control])
    #expect(ChromeShortcut.text(all) == "⌃⌥⇧⌘K")
  }

  @Test func theDefaultModifierIsCommand() {
    #expect(ChromeShortcut.text(KeyboardShortcut("0")) == "⌘0")
  }

  /// The key is a hyphen; the menu bar draws a minus sign.
  @Test func aHyphenIsDrawnAsAMinus() {
    #expect(ChromeShortcut.text(KeyboardShortcut("-")) == "⌘−")
    #expect(ChromeShortcut.text(KeyboardShortcut("+")) == "⌘+")
  }

  @Test func specialKeysHaveTheirGlyphs() {
    #expect(ChromeShortcut.text(KeyboardShortcut(.upArrow)) == "⌘↑")
    #expect(ChromeShortcut.text(KeyboardShortcut(.escape, modifiers: [])) == "⎋")
    #expect(ChromeShortcut.text(KeyboardShortcut(.return, modifiers: .shift)) == "⇧↩")
  }

  @Test func theHighlightFollowsSelectionThenHover() {
    #expect(ChromeRailTile<EmptyView>.highlight(isSelected: false, isHovered: false) == .clear)
    #expect(
      ChromeRailTile<EmptyView>.highlight(isSelected: true, isHovered: true)
        != ChromeRailTile<EmptyView>.highlight(isSelected: true, isHovered: false))
  }
}
