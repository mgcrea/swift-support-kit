import Foundation
import Testing

@testable import SupportKitStore

/// `accept(_:)`: a transaction a view was handed, which `updates` never carries.
@Suite("Pro store: a transaction from a view")
@MainActor
struct ProStoreAcceptTests {
  /// Started and settled locked, with a subscription, "sub", that gives Pro while it runs.
  func lockedStore(_ script: StoreScript) async -> ProStore {
    await script.setProducts([script.product(outcome: .cancelled)])
    let store = makeStore(script) { $0.alsoEntitling = ["sub"] }
    store.start()
    await store.settled()
    return store
  }

  @Test("A subscription opens Pro at once, unowned, before currentEntitlements lists it")
  func subscriptionGrants() async {
    let script = StoreScript()
    let store = await lockedStore(script)
    #expect(!store.isPro)
    await store.accept(
      .verified(script.transaction("sub", subscription: true)), expires: .now + 3600)
    #expect(store.isPro)
    #expect(!store.ownsPro)
    #expect(store.priceToOwn == "$5.99")
    #expect(await script.finished == ["sub"])
  }

  @Test("A first read that stalls neither holds it back for good nor undoes it")
  func stalledReadLoses() async {
    let script = StoreScript()
    let gate = await script.gateEntitlements()
    let store = makeStore(script) { $0.alsoEntitling = ["sub"] }
    store.recoveryTimeout = .milliseconds(20)
    store.start()
    #expect(await eventually { await script.entitlementRequests == 1 })
    await store.accept(
      .verified(script.transaction("sub", subscription: true)), expires: .now + 3600)
    #expect(store.isPro)
    gate.open()
    await store.settled()
    #expect(store.isPro)
  }

  @Test("The first read keeps its word on ownership")
  func firstReadSettlesOwnership() async {
    let script = StoreScript()
    let sub = script.transaction("sub", subscription: true)
    await script.setEntitlements([sub, script.transaction("pro")])
    let gate = await script.gateEntitlements()
    let store = makeStore(script) { $0.alsoEntitling = ["sub"] }
    store.start()
    #expect(await eventually { await script.entitlementRequests == 1 })
    let accepting = Task { await store.accept(.verified(sub), expires: .now + 3600) }
    await Task.yield()
    gate.open()
    await accepting.value
    #expect(store.isPro)
    #expect(store.ownsPro)
  }

  @Test("A view that closes meanwhile leaves the store settled")
  func cancelledView() async {
    let script = StoreScript()
    let sub = script.transaction("sub", subscription: true)
    await script.setEntitlements([sub])
    let gate = await script.gateEntitlements()
    let store = makeStore(script) { $0.alsoEntitling = ["sub"] }
    store.start()
    #expect(await eventually { await script.entitlementRequests == 1 })
    let view = Task { await store.accept(.verified(sub), expires: .now - 60) }
    await Task.yield()
    view.cancel()
    gate.open()
    await view.value
    #expect(store.isPro)
  }

  @Test("It leaves Pro bought for good owned")
  func ownershipStays() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction("pro")])
    let store = await lockedStore(script)
    #expect(store.ownsPro)
    await store.accept(
      .verified(script.transaction("sub", subscription: true)), expires: .now + 3600)
    #expect(store.ownsPro)
  }

  @Test("Another product, or an unverified transaction, grants nothing")
  func unrelated() async {
    let script = StoreScript()
    let store = await lockedStore(script)
    await store.accept(.verified(script.transaction("tip")), expires: nil)
    await store.accept(.unverified, expires: nil)
    #expect(!store.isPro)
    // Left for whoever sells it, which may not have delivered it yet.
    #expect(await script.finished.isEmpty)
  }

  @Test("Past its date, the App Store is asked: locked when over, open in a grace period")
  func expired() async {
    let script = StoreScript()
    let store = await lockedStore(script)
    let sub = script.transaction("sub", subscription: true)
    await store.accept(.verified(sub), expires: .now - 60)
    #expect(!store.isPro)
    await script.setEntitlements([sub])
    await store.accept(.verified(sub), expires: .now - 60)
    #expect(store.isPro)
  }

  @Test("A revoked one re-reads, and keeps the person's own purchase")
  func revoked() async {
    let script = StoreScript()
    let store = await lockedStore(script)
    await store.accept(
      .verified(script.transaction("sub", subscription: true)), expires: .now + 3600)
    await store.accept(
      .verified(script.transaction("sub", revoked: true, subscription: true)),
      expires: .now + 3600)
    #expect(!store.isPro)
    await script.setEntitlements([script.transaction("pro")])
    await store.accept(
      .verified(script.transaction("sub", revoked: true, subscription: true)),
      expires: .now + 3600)
    #expect(store.isPro)
  }

  @Test("A forced store ignores it")
  func forced() async {
    let script = StoreScript()
    let store = makeStore(script) {
      $0.alsoEntitling = ["sub"]
      $0.mode = .forced(isPro: false, price: nil)
    }
    await store.accept(
      .verified(script.transaction("sub", subscription: true)), expires: .now + 3600)
    #expect(!store.isPro)
    #expect(await script.finished.isEmpty)
  }
}
