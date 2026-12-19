#if os(macOS)
  import CoreFoundation

  /// A main loop for the test process that outlives a stop, as an app's `NSApp.run()` does.
  ///
  /// `swift test` has no app loop. Its main thread sits in the async main's `CFRunLoopRun`,
  /// which returns on the first `CFRunLoopStop`, and the process then exits 0, wherever the run
  /// had got to. HIToolbox stops the main loop whenever the window server sends the process
  /// something, to wake whoever waits for an event (`SignalMainThread`, from
  /// `CGSDatagramReadStream::mainQueueWakeup`), and a window ordered in or out goes on hearing
  /// from it after the test that ordered it has returned; AppKit stops it too when an event is
  /// posted. Measured under lldb, 2026-12-19, macOS 27.2, one process for every target
  /// (`--build-system native`): about one run in two ended in the delivery tests, or after the
  /// last of them and before swift-testing's summary, on that stop, with exit 0.
  ///
  /// `keep()` puts the main thread in a loop of its own for the rest of the process, run again
  /// after each stop. The main queue, and so every main-actor test, is drained there as the
  /// async main's loop drained it; a test that runs the app's events itself does it inside,
  /// as before. The run still ends as swift-testing ends it, with `exit`.
  ///
  /// Every suite that makes a window awaits it first, in whatever test target: SwiftPM 6.4 runs
  /// each target in a process of its own. A window never ordered in has not been seen to end a
  /// run (30 runs of `SupportKitTestHostTests` alone, 2026-12-19), but nothing promises the
  /// window server stays silent about it.
  package enum MainLoop {
    /// Set by the first caller, so that every later one waits for the same entry.
    @MainActor private static var entered: Task<Void, Never>?

    /// Returns once the main thread is in the loop. Call it before a test makes a window.
    ///
    /// From a timer rather than a performed block: a block that never returns holds every
    /// block queued behind it in the same pass, and a timer holds no other.
    @MainActor package static func keep() async {
      let entering =
        entered
        ?? Task { @MainActor in
          await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            let timer = CFRunLoopTimerCreateWithHandler(
              nil, CFAbsoluteTimeGetCurrent(), 0, 0, 0
            ) { _ in
              entered.resume()
              while true {
                _ = CFRunLoopRunInMode(.defaultMode, .greatestFiniteMagnitude, false)
              }
            }
            CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
          }
        }
      entered = entering
      await entering.value
    }
  }
#endif
