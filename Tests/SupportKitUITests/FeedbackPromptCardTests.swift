#if os(macOS)
  import SupportKit
  import SupportKitUI
  import SwiftUI
  import Testing

  @MainActor
  @Test func feedbackCardFitsInSidebarMinimumHeight() {
    let name = UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let prompt = FeedbackPrompt(keyPrefix: "test", threshold: 1, defaults: defaults)
    prompt.recordMilestone(isPro: true)
    #expect(prompt.isPending)
    let app = SupportApp(
      slug: "sample", displayName: "Sample", siteURL: URL(string: "https://example.com")!)
    let host = NSHostingController(
      rootView: FeedbackPromptCard(app: app, prompt: prompt))
    let minimum = host.sizeThatFits(in: .zero)
    let sidebar = host.sizeThatFits(in: CGSize(width: 140, height: 0))
    #expect(sidebar.height > 0)
    #expect(minimum.height <= sidebar.height)
  }
#endif
