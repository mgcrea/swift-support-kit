import Foundation
import Testing

@testable import SupportKitStore

@Suite("Pro store: Reset Purchase")
@MainActor
struct ProStoreResetTests {
  /// A store owning a purchase, with a reset key, settled in `environment`.
  func ownedStore(
    _ script: StoreScript, environment: OriginalPurchase = .notProduction,
    defaults: UserDefaults = scratchDefaults()
  ) async -> ProStore {
    await script.setEntitlements([script.transaction()])
    await script.setProducts([script.product(outcome: .verified(script.transaction()))])
    await script.setOriginal(environment)
    let store = makeStore(script) {
      $0.resetKey = "reset"
      $0.defaults = defaults
    }
    store.start()
    await store.settled()
    return store
  }

  @Test("Offered outside production, and only with a reset key")
  func offeredOutsideProduction() async {
    let script = StoreScript()
    #expect(await ownedStore(script).canResetPurchase)
    #expect(
      await !ownedStore(StoreScript(), environment: .production(originalAppVersion: "1.0"))
        .canResetPurchase)

    let keyless = makeStore(script)
    keyless.start()
    await keyless.settled()
    #expect(!keyless.canResetPurchase)
    keyless.resetPurchase()
    #expect(keyless.isPro)
  }

  @Test("A reset locks, and holds across a re-read and a redelivered transaction")
  func resetHolds() async {
    let script = StoreScript()
    let store = await ownedStore(script)
    #expect(store.isPro)
    store.resetPurchase()
    #expect(!store.isPro)
    #expect(store.purchaseState == .locked(price: "$5.99"))
    await store.refresh()
    #expect(!store.isPro)
    script.updatesContinuation.yield(.verified(script.transaction()))
    // The update is finished without granting.
    #expect(await eventually { await script.finished.count == 1 })
    #expect(!store.isPro)
  }

  @Test("A reset outlives a relaunch")
  func resetOutlivesRelaunch() async {
    let defaults = scratchDefaults()
    let first = await ownedStore(StoreScript(), defaults: defaults)
    first.resetPurchase()
    let second = await ownedStore(StoreScript(), defaults: defaults)
    #expect(!second.isPro)
  }

  @Test("Buying again ends the reset")
  func buyingEndsReset() async {
    let script = StoreScript()
    let store = await ownedStore(script)
    store.resetPurchase()
    await store.purchase()
    #expect(store.isPro)
    await store.refresh()
    #expect(store.isPro)
  }

  @Test("Restoring ends the reset")
  func restoringEndsReset() async {
    let script = StoreScript()
    let store = await ownedStore(script)
    store.resetPurchase()
    await store.restore()
    #expect(store.isPro)
    #expect(store.lastError == nil)
  }

  @Test("A production copy drops a reset left from the sandbox")
  func productionDropsReset() async {
    let defaults = scratchDefaults()
    defaults.set(true, forKey: "reset")
    let store = await ownedStore(
      StoreScript(), environment: .production(originalAppVersion: "1.0"), defaults: defaults)
    #expect(store.isPro)
    #expect(defaults.object(forKey: "reset") == nil)
  }
}
