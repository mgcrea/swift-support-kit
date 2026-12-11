import SwiftUI

/// A keyboard shortcut as a tooltip names it: "⌘−", "⇧⌘D", "⌘↑".
///
/// Chrome buttons name their shortcut in their help rather than carry it. A shortcut
/// belongs to a menu command, where the menu bar lists it, Help finds it, and it answers
/// whether or not the floating control is on screen. Bound on the button instead, it
/// vanished with the button (Calque's zoom, 2026-12) and appeared nowhere a person could
/// learn it.
public enum ChromeShortcut {
  /// The glyphs for `shortcut`, its modifiers in the order the menu bar draws them.
  public nonisolated static func text(_ shortcut: KeyboardShortcut) -> String {
    var text = ""
    let modifiers = shortcut.modifiers
    if modifiers.contains(.control) { text += "⌃" }
    if modifiers.contains(.option) { text += "⌥" }
    if modifiers.contains(.shift) { text += "⇧" }
    if modifiers.contains(.command) { text += "⌘" }
    return text + key(shortcut.key)
  }

  /// "Zoom Out (⌘−)", or the title alone when there is no shortcut.
  public static func help(_ title: Text, shortcut: KeyboardShortcut?) -> Text {
    guard let shortcut else { return title }
    return Text("\(title) (\(text(shortcut)))")
  }

  nonisolated static func key(_ key: KeyEquivalent) -> String {
    switch key {
    case .upArrow: "↑"
    case .downArrow: "↓"
    case .leftArrow: "←"
    case .rightArrow: "→"
    case .return: "↩"
    case .escape: "⎋"
    case .delete: "⌫"
    case .deleteForward: "⌦"
    case .tab: "⇥"
    case .space: "Space"
    case .home: "↖"
    case .end: "↘"
    case .pageUp: "⇞"
    case .pageDown: "⇟"
    default:
      // The menu bar's own minus is the typographic one; the key is a hyphen.
      key.character == "-" ? "−" : String(key.character).uppercased()
    }
  }
}
