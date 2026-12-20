import SwiftUI
import Testing

@testable import SupportKitSettings

@Suite("Pro pane: Try Again")
struct ProSettingsPaneRetryTests {
  @Test("Try Again when the product did not load and the app can ask again")
  func tryAgainWithRetry() {
    #expect(ProSettingsPane<EmptyView>.showsTryAgain(state: .locked(price: nil), hasRetry: true))
  }

  @Test("The old Unavailable without a retry")
  func unavailableWithoutRetry() {
    #expect(!ProSettingsPane<EmptyView>.showsTryAgain(state: .locked(price: nil), hasRetry: false))
  }

  @Test("Never with a price, unknown or unlocked")
  func neverOtherwise() {
    for state in [ProPurchaseState.locked(price: "$9.99"), .unknown, .unlocked] {
      #expect(!ProSettingsPane<EmptyView>.showsTryAgain(state: state, hasRetry: true))
    }
  }

  /// Asking again for the product is not a purchase or a restore: it must not take Restore
  /// away, so it has its own parameter rather than riding on `isWorking`.
  @Test("Asking again shows progress at the action and leaves Restore alone")
  func loadingProductIsNotWorking() {
    #expect(
      ProSettingsPane<EmptyView>.actionShowsProgress(isWorking: false, isLoadingProduct: true))
    #expect(!ProSettingsPane<EmptyView>.restoreIsDisabled(isWorking: false))
    #expect(
      ProUpgradeSheet.action(
        state: .locked(price: nil), isWorking: false, isLoadingProduct: true, canRetry: true)
        == .working)
  }
}

@Suite("Pro pane: buying Pro that a subscription includes")
struct ProSettingsPaneOwnOfferTests {
  @Test("Unlocked with a price to own offers Buy for it")
  func unlockedWithAPrice() {
    #expect(
      ProSettingsPane<EmptyView>.unlockedOffer(state: .unlocked, priceToOwn: "$9.99") == "$9.99")
  }

  @Test("Unlocked without one is Purchased, as before")
  func unlockedWithoutAPrice() {
    #expect(ProSettingsPane<EmptyView>.unlockedOffer(state: .unlocked, priceToOwn: nil) == nil)
  }

  @Test("Never offered while locked or unknown: the locked price is the state's")
  func neverWhileLocked() {
    for state in [ProPurchaseState.locked(price: "$9.99"), .locked(price: nil), .unknown] {
      #expect(ProSettingsPane<EmptyView>.unlockedOffer(state: state, priceToOwn: "$9.99") == nil)
    }
  }
}
