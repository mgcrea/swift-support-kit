import Foundation
import Testing

@testable import SupportKit

@Suite("SupportDefaults")
struct SupportDefaultsTests {
  @Test("a driven launch is -DrivingChannel followed by a yes")
  func drivenArguments() {
    for yes in ["YES", "yes", "true", "1"] {
      #expect(SupportDefaults.isDriven(["/App", "-DrivingChannel", yes]))
    }
    #expect(!SupportDefaults.isDriven(["/App"]))
    #expect(!SupportDefaults.isDriven(["/App", "-DrivingChannel"]))
    #expect(!SupportDefaults.isDriven(["/App", "-DrivingChannel", "NO"]))
    #expect(!SupportDefaults.isDriven(["/App", "-ScreenshotMode", "YES"]))
  }

  @Test("a launch that is not driven keeps the standard defaults")
  func notDriven() {
    let store = SupportDefaults.resolve(arguments: ["/App"], bundleIdentifier: "io.example.App")
    #expect(store === UserDefaults.standard)
  }

  @Test("a driven launch with no bundle id keeps the standard defaults")
  func drivenWithoutBundle() {
    let store = SupportDefaults.resolve(
      arguments: ["/App", "-DrivingChannel", "YES"], bundleIdentifier: nil)
    #expect(store === UserDefaults.standard)
  }

  @Test("a driven launch writes into its own suite, never the standard domain")
  func drivenWritesApart() {
    let bundle = "io.mgcrea.supportkit.tests.\(UUID().uuidString)"
    let suite = SupportDefaults.drivenSuiteName(for: bundle)
    #expect(suite == bundle + ".driven")
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

    let store = SupportDefaults.resolve(
      arguments: ["/App", "-DrivingChannel", "YES"], bundleIdentifier: bundle)
    #expect(store !== UserDefaults.standard)
    let key = "supportkit.tests.\(UUID().uuidString)"
    store.set("driven", forKey: key)
    #expect(store.string(forKey: key) == "driven")
    #expect(UserDefaults.standard.object(forKey: key) == nil)
  }

  @Test("the test process is not driven, so its store is the standard one")
  func testProcessIsStandard() {
    #expect(SupportDefaults.store === UserDefaults.standard)
    #expect(!SupportDefaults.isSeparate)
  }
}
