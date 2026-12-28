#if os(macOS) && DEBUG
  import AppKit
  import SupportKitTestHost
  import SupportKitTestSupport
  import Testing

  @testable import SupportKitDriving

  /// A driven copy's windows open where the person's were, and save no layout over theirs.
  ///
  /// Refusing names changes AppKit for the whole process, so each test puts it back, and none
  /// waits in between: the main actor runs nothing else meanwhile. Each one first shows AppKit
  /// saving, without which a key that stays absent would prove nothing.
  @Suite("Driven frames") @MainActor
  struct DrivenFramesTests {
    init() async { await MainLoop.keep() }

    @Test func aWindowTakesTheSavedFrameAndSavesNone() {
      let (saved, unsaved) = ("driving-\(UUID())", "driving-\(UUID())")
      defer {
        for name in [saved, unsaved] { UserDefaults.standard.removeObject(forKey: frameKey(name)) }
      }
      let person = window()
      defer { person.close() }
      person.setFrameAutosaveName(saved)
      person.setFrame(NSRect(x: 40, y: 60, width: 300, height: 200), display: false)
      let theirs = UserDefaults.standard.string(forKey: frameKey(saved))
      #expect(theirs != nil)
      person.setFrameAutosaveName("")

      DrivenFrames.refuseNames()
      defer { DrivenFrames.allowNames() }
      DrivenFrames.refuseNames()  // A second exchange would undo the first.
      let driven = window()
      defer { driven.close() }
      #expect(driven.setFrameAutosaveName(saved))
      #expect(driven.frame.size == NSSize(width: 300, height: 200))
      #expect(driven.frameAutosaveName.isEmpty)

      let moved = NSRect(x: 90, y: 90, width: 260, height: 240)
      driven.setFrame(moved, display: false)
      // As a view does that names its window whenever the name it reads differs.
      #expect(driven.setFrameAutosaveName(saved))
      #expect(driven.frame.size == moved.size)
      driven.saveFrame(usingName: saved)
      driven.saveFrame(usingName: unsaved)
      #expect(UserDefaults.standard.string(forKey: frameKey(saved)) == theirs)
      #expect(UserDefaults.standard.string(forKey: frameKey(unsaved)) == nil)

      // Beside it, a second window of the same name is refused it, as AppKit does.
      let second = window()
      defer { second.close() }
      #expect(!second.setFrameAutosaveName(saved))
      #expect(second.frame.size != NSSize(width: 300, height: 200))
      driven.setFrameAutosaveName("")
      #expect(second.setFrameAutosaveName(saved))
    }

    @Test func aNameGivenBeforeIsTakenAway() {
      let name = "driving-\(UUID())"
      defer { UserDefaults.standard.removeObject(forKey: frameKey(name)) }
      let window = window()
      defer { window.close() }
      let toolbar = NSToolbar(identifier: "driving-\(UUID())")
      toolbar.autosavesConfiguration = true
      window.toolbar = toolbar
      window.setFrameAutosaveName(name)
      #expect(window.frameAutosaveName == name)

      DrivenFrames.refuseNames()
      defer { DrivenFrames.allowNames() }
      DrivenFrames.forget([window])
      #expect(window.frameAutosaveName.isEmpty)
      #expect(!toolbar.autosavesConfiguration)
      UserDefaults.standard.removeObject(forKey: frameKey(name))
      window.setFrame(NSRect(x: 90, y: 90, width: 260, height: 240), display: false)
      #expect(UserDefaults.standard.string(forKey: frameKey(name)) == nil)
    }

    @Test func aToolbarNeverSavesItsItems() {
      let (saved, unsaved) = ("driving-\(UUID())", "driving-\(UUID())")
      defer {
        for name in [saved, unsaved] {
          UserDefaults.standard.removeObject(forKey: toolbarKey(name))
        }
      }
      func open(_ name: String) {
        let window = window()
        defer { window.close() }
        let toolbar = NSToolbar(identifier: name)
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        toolbar.insertItem(withItemIdentifier: .flexibleSpace, at: 0)
        toolbar.displayMode = .labelOnly
      }
      open(saved)
      #expect(UserDefaults.standard.object(forKey: toolbarKey(saved)) != nil)

      DrivenFrames.refuseNames()
      defer { DrivenFrames.allowNames() }
      open(unsaved)
      #expect(UserDefaults.standard.object(forKey: toolbarKey(unsaved)) == nil)
    }

    @Test func aSplitViewTakesTheSavedLayoutAndSavesNone() {
      let (saved, unsaved) = ("driving-\(UUID())", "driving-\(UUID())")
      defer {
        for name in [saved, unsaved] { UserDefaults.standard.removeObject(forKey: splitKey(name)) }
      }
      let person = splitView()
      person.autosaveName = saved
      person.setPosition(60, ofDividerAt: 0)
      let theirs = UserDefaults.standard.stringArray(forKey: splitKey(saved))
      #expect(theirs != nil)
      person.autosaveName = nil

      DrivenFrames.refuseNames()
      defer { DrivenFrames.allowNames() }
      let driven = splitView()
      driven.autosaveName = saved
      #expect(driven.arrangedSubviews[0].frame.width == 60)
      #expect(driven.autosaveName == nil)
      driven.setPosition(120, ofDividerAt: 0)
      driven.autosaveName = saved
      driven.adjustSubviews()
      #expect(driven.arrangedSubviews[0].frame.width == 120)
      #expect(UserDefaults.standard.stringArray(forKey: splitKey(saved)) == theirs)

      let new = splitView()
      new.autosaveName = unsaved
      new.adjustSubviews()
      new.setPosition(60, ofDividerAt: 0)
      #expect(UserDefaults.standard.object(forKey: splitKey(unsaved)) == nil)
    }

    private func window() -> NSWindow {
      let window = HostedWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100))
      window.styleMask = [.titled, .resizable]
      return window
    }

    private func splitView() -> NSSplitView {
      let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
      split.isVertical = true
      split.addArrangedSubview(NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100)))
      split.addArrangedSubview(NSView(frame: NSRect(x: 101, y: 0, width: 99, height: 100)))
      return split
    }

    private func frameKey(_ name: String) -> String { "NSWindow Frame \(name)" }
    private func toolbarKey(_ name: String) -> String { "NSToolbar Configuration \(name)" }
    private func splitKey(_ name: String) -> String { "NSSplitView Subview Frames \(name)" }
  }
#endif
