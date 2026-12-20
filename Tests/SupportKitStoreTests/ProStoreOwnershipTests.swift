import Foundation
import SupportKit
import Testing

@testable import SupportKitStore

/// `ownsPro`: Pro kept for good, told apart from Pro on only while a subscription in
/// `alsoEntitling` runs, through every path that keeps `isPro`.
@Suite("Pro store: owning Pro")
@MainActor
struct ProStoreOwnershipTests {
  /// "pro" is the non-consumable, "sub" a subscription that gives Pro while it runs.
  func store(
    _ script: StoreScript, _ configure: (inout ProStore.Configuration) -> Void = { _ in }
  ) async -> ProStore {
    await script.setProducts([script.product(outcome: .verified(script.transaction()))])
    return makeStore(script) {
      $0.alsoEntitling = ["sub"]
      configure(&$0)
    }
  }

  func started(_ store: ProStore) async -> ProStore {
    store.start()
    await store.settled()
    return store
  }

  @Test("A subscription alone gives Pro without owning it, and offers the price")
  func subscriptionOnly() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("sub", subscription: true)])
    let store = await started(await store(script))
    #expect(store.isPro)
    #expect(store.purchaseState == .unlocked)
    #expect(!store.ownsPro)
    #expect(store.priceToOwn == "$5.99")
  }

  @Test("The product alone is owned, and offers nothing")
  func productOnly() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("pro")])
    let store = await started(await store(script))
    #expect(store.isPro)
    #expect(store.ownsPro)
    #expect(store.priceToOwn == nil)
    #expect(store.displayPrice == "$5.99")
  }

  @Test("The product and a subscription: owned")
  func both() async {
    let script = StoreScript()
    await script.setEntitlements([
      script.transaction("sub", subscription: true), script.transaction("pro"),
    ])
    let store = await started(await store(script))
    #expect(store.ownsPro)
    #expect(store.priceToOwn == nil)
  }

  @Test("Locked owns nothing and offers nothing beyond the locked price")
  func locked() async {
    let store = await started(await store(StoreScript()))
    #expect(!store.isPro)
    #expect(!store.ownsPro)
    #expect(store.priceToOwn == nil)
    #expect(store.purchaseState == .locked(price: "$5.99"))
  }

  @Test("A retired non-consumable is owned")
  func retiredProductIsOwned() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("old")])
    let store = await started(await store(script) { $0.alsoEntitling = ["old", "sub"] })
    #expect(store.ownsPro)
  }

  @Test("The subscription ending leaves the owned product, read again or revoked")
  func subscriptionEndsWhileProductOwned() async {
    let script = StoreScript()
    await script.setEntitlements([
      script.transaction("sub", subscription: true), script.transaction("pro"),
    ])
    let store = await started(await store(script))
    await script.setEntitlements([script.transaction("pro")])
    script.updatesContinuation.yield(
      .verified(script.transaction("sub", revoked: true, subscription: true)))
    #expect(await eventually { await script.finished == ["sub"] })
    await store.refresh()
    #expect(store.isPro)
    #expect(store.ownsPro)
    #expect(store.priceToOwn == nil)
  }

  @Test("The product refunded while the subscription runs: Pro stays, owned no more")
  func productRefundedWhileSubscribed() async {
    let script = StoreScript()
    await script.setEntitlements([
      script.transaction("sub", subscription: true), script.transaction("pro"),
    ])
    let store = await started(await store(script))
    #expect(store.ownsPro)
    await script.setEntitlements([script.transaction("sub", subscription: true)])
    script.updatesContinuation.yield(.verified(script.transaction("pro", revoked: true)))
    #expect(await eventually { !store.ownsPro })
    #expect(store.isPro)
    #expect(store.priceToOwn == "$5.99")
  }

  @Test("Everything ending turns Pro off and drops ownership")
  func everythingEnds() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("pro")])
    let store = await started(await store(script))
    await script.setEntitlements([])
    script.updatesContinuation.yield(.verified(script.transaction("pro", revoked: true)))
    #expect(await eventually { !store.isPro })
    #expect(!store.ownsPro)
  }

  @Test("A subscription renewal in updates keeps Pro owned")
  func renewalKeepsOwnership() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("pro")])
    let store = await started(await store(script))
    script.updatesContinuation.yield(.verified(script.transaction("sub", subscription: true)))
    #expect(await eventually { await script.finished == ["sub"] })
    #expect(store.ownsPro)
  }

  @Test("A subscription bought elsewhere arrives in updates: Pro, not owned")
  func subscriptionThroughUpdates() async {
    let script = StoreScript()
    let store = await started(await store(script))
    script.updatesContinuation.yield(.verified(script.transaction("sub", subscription: true)))
    #expect(await eventually { store.isPro })
    #expect(!store.ownsPro)
    #expect(store.priceToOwn == "$5.99")
  }

  @Test("The product arriving in updates while subscribed makes it owned")
  func productThroughUpdates() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("sub", subscription: true)])
    let store = await started(await store(script))
    script.updatesContinuation.yield(.verified(script.transaction("pro")))
    #expect(await eventually { store.ownsPro })
    #expect(store.priceToOwn == nil)
  }

  /// `currentEntitlements` lags behind an unfinished purchase: the read after the drain shows
  /// the subscription alone, and must not take the ownership back.
  @Test("An unfinished purchase drained at launch is owned despite a read that lags")
  func unfinishedPurchaseIsOwned() async {
    let script = StoreScript()
    await script.setUnfinished([.verified(script.transaction("pro"))])
    await script.setEntitlements([script.transaction("sub", subscription: true)])
    let store = await started(await store(script))
    #expect(store.isPro)
    #expect(store.ownsPro)
  }

  @Test("Buying while the subscription gives Pro: the purchase goes through and is owned")
  func purchaseWhileSubscribed() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("sub", subscription: true)])
    let store = await started(await store(script))
    #expect(store.priceToOwn == "$5.99")
    await store.purchase()
    #expect(await script.purchases == 1)
    #expect(store.isPro)
    #expect(store.ownsPro)
    #expect(store.priceToOwn == nil)
    #expect(store.lastError == nil)
    #expect(!store.isWorking)
  }

  @Test("Restore brings ownership back")
  func restoreBringsOwnership() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("sub", subscription: true)])
    let store = await started(await store(script))
    await script.setEntitlements([
      script.transaction("sub", subscription: true), script.transaction("pro"),
    ])
    await store.restore()
    #expect(store.ownsPro)
    #expect(store.lastError == nil)
  }

  @Test("Pro that came with the paid app is owned, even beside a subscription")
  func upgradeFromPaidIsOwned() async {
    let script = StoreScript()
    await script.setOriginal(.production(originalAppVersion: "1.0.0"))
    await script.setEntitlements([script.transaction("sub", subscription: true)])
    let store = await started(await store(script) { $0.upgradeFromPaid = "1.2.0" })
    #expect(store.isPro)
    #expect(store.ownsPro)
    #expect(store.unlockReason == .purchased)
  }

  @Test("Forced Pro reports owned, so a capture never offers Buy")
  func forcedProIsOwned() async {
    let store = makeStore(StoreScript()) { $0.mode = .forced(isPro: true, price: "$9.99") }
    #expect(store.ownsPro)
    #expect(store.priceToOwn == nil)
  }

  @Test("Forced locked owns nothing")
  func forcedLockedOwnsNothing() {
    let store = makeStore(StoreScript()) { $0.mode = .forced(isPro: false, price: "$9.99") }
    #expect(!store.ownsPro)
    #expect(store.priceToOwn == nil)
  }

  @Test("A cached unlock from before ownership was cached reads as owned")
  func oldCachedUnlockIsOwned() {
    let defaults = scratchDefaults()
    defaults.set(true, forKey: "pro.cache")
    let store = ProStore(
      .init(productID: "pro", cacheKey: "pro.cache", defaults: defaults),
      client: StoreScript().client, isTestHost: false)
    #expect(store.ownsPro)
  }

  @Test("Ownership is cached beside the unlock, and read back on the first frame")
  func ownershipIsCached() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("sub", subscription: true)])
    let defaults = scratchDefaults()
    _ = await started(
      await store(script) {
        $0.cacheKey = "pro.cache"
        $0.defaults = defaults
      })
    #expect(defaults.bool(forKey: "pro.cache"))
    #expect(defaults.object(forKey: "pro.cache.owns") as? Bool == false)
    let relaunched = ProStore(
      .init(
        productID: "pro", alsoEntitling: ["sub"], cacheKey: "pro.cache", defaults: defaults),
      client: StoreScript().client, isTestHost: false)
    #expect(relaunched.isPro)
    #expect(!relaunched.ownsPro)
  }

  @Test("A reset drops ownership")
  func resetDropsOwnership() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("pro")])
    let store = await started(await store(script) { $0.resetKey = "pro.reset" })
    #expect(await eventually { store.canResetPurchase })
    store.resetPurchase()
    #expect(!store.isPro)
    #expect(!store.ownsPro)
  }
}
