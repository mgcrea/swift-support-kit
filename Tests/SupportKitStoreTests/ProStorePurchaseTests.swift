import Testing

@testable import SupportKitStore

@Suite("Pro store: purchase and restore")
@MainActor
struct ProStorePurchaseTests {
  /// A store whose first read and product load have settled, selling `product`.
  func readyStore(_ script: StoreScript, _ product: ProductInfo) async -> ProStore {
    await script.setProducts([product])
    let store = makeStore(script)
    store.recoveryPauses = [.zero, .milliseconds(20)]
    store.start()
    await store.settled()
    return store
  }

  @Test("A verified purchase unlocks at once and is finished")
  func verifiedPurchaseUnlocks() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .verified(script.transaction())))
    await store.purchase()
    #expect(store.isPro)
    #expect(store.unlockReason == .purchased)
    #expect(await script.finished == ["pro"])
    #expect(!store.isWorking)
  }

  @Test("An unverified purchase is an error and is not finished")
  func unverifiedIsAnError() async {
    let script = StoreScript()
    let store = await readyStore(
      script, script.product(outcome: .unverified(reason: "Bad receipt")))
    await store.purchase()
    #expect(!store.isPro)
    #expect(store.lastError?.contains("Bad receipt") == true)
    #expect(await script.finished.isEmpty)
  }

  @Test("Pending is a note, not an error")
  func pendingIsANote() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .pending))
    await store.purchase()
    #expect(store.isPurchasePending)
    #expect(store.lastError == nil)
    #expect(!store.isPro)
  }

  @Test("An approved Ask to Buy clears the pending note")
  func approvalClearsPending() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .pending))
    await store.purchase()
    script.updatesContinuation.yield(.verified(script.transaction()))
    #expect(await eventually { store.isPro })
    #expect(!store.isPurchasePending)
  }

  @Test("Cancelling changes nothing")
  func cancellingChangesNothing() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .cancelled))
    await store.purchase()
    #expect(!store.isPro)
    #expect(store.lastError == nil)
    #expect(!store.isPurchasePending)
  }

  @Test("A thrown error is shown")
  func thrownErrorIsShown() async {
    let script = StoreScript()
    let store = await readyStore(script, script.failingProduct())
    await store.purchase()
    #expect(store.lastError != nil)
  }

  @Test("Buying with no product asks the store again before explaining")
  func buyingWithoutAProductRetriesFirst() async {
    let script = StoreScript()
    await script.failProducts()
    let store = makeStore(script)
    store.start()
    await store.settled()
    await store.purchase()
    #expect(await script.productRequests == 2)
    #expect(store.lastError != nil)
  }

  @Test("A second purchase while working is ignored")
  func aSecondPurchaseWhileWorkingIsIgnored() async {
    let script = StoreScript()
    let gate = Gate()
    let store = await readyStore(
      script, script.product(outcome: .verified(script.transaction()), gate: gate))
    let first = Task { await store.purchase() }
    #expect(await eventually { store.isWorking })
    await store.purchase()
    gate.open()
    await first.value
    #expect(await script.purchases == 1)
    #expect(store.isPro)
  }

  @Test("Restore unlocks from what the sync brings back")
  func restoreUnlocks() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .cancelled))
    await script.setEntitlements([script.transaction()])
    await store.restore()
    #expect(store.isPro)
    #expect(await script.syncs == 1)
    #expect(store.lastError == nil)
  }

  @Test("Restore finishes unfinished transactions")
  func restoreFinishesUnfinished() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .cancelled))
    await script.setUnfinished([.verified(script.transaction())])
    await script.setEntitlements([script.transaction()])
    await store.restore()
    #expect(await script.finished == ["pro"])
  }

  @Test("Restore finding nothing says so")
  func restoreFindingNothingSaysSo() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .cancelled))
    await store.restore()
    #expect(!store.isPro)
    #expect(store.lastError != nil)
  }

  @Test("A failed sync is shown")
  func failedSyncIsShown() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .cancelled))
    await script.failSync()
    await store.restore()
    #expect(store.lastError != nil)
  }

  @Test("Dismissing the sign-in prompt on Restore is not an error")
  func cancelledRestoreIsNotAnError() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .cancelled))
    await script.cancelSync()
    await store.restore()
    #expect(store.lastError == nil)
    #expect(!store.isWorking)
  }

  @Test("A purchase cancelled by a throw is not an error")
  func cancelledPurchaseThrowIsNotAnError() async {
    let script = StoreScript()
    let store = await readyStore(script, script.failingProduct(CancellationError()))
    await store.purchase()
    #expect(store.lastError == nil)
  }

  @Test("clearError clears")
  func clearErrorClears() async {
    let script = StoreScript()
    let store = await readyStore(script, script.failingProduct())
    await store.purchase()
    store.clearError()
    #expect(store.lastError == nil)
  }

  @Test("Forced mode neither buys nor restores")
  func forcedNeitherBuysNorRestores() async {
    let script = StoreScript()
    let store = makeStore(script) { $0.mode = .forced(isPro: false, price: "$9.99") }
    await store.purchase()
    await store.restore()
    #expect(await script.purchases == 0)
    #expect(await script.syncs == 0)
  }

  // MARK: A call that fails for a payment that went through

  /// Buys while `updates` delivers the purchase, and only then lets the call end with `end`.
  func buyWithGrantFirst(
    _ end: @escaping @Sendable () throws -> PurchaseOutcome
  ) async -> ProStore {
    let script = StoreScript()
    let gate = Gate()
    let store = await readyStore(
      script,
      ProductInfo(id: "pro", displayPrice: "$5.99") {
        await gate.wait()
        return try end()
      })
    let buying = Task { await store.purchase() }
    script.updatesContinuation.yield(.verified(script.transaction()))
    for _ in 0..<2000 where !store.isPro { try? await Task.sleep(for: .milliseconds(1)) }
    gate.open()
    await buying.value
    return store
  }

  @Test("A failure after the purchase was granted shows no error")
  func failureAfterGrantIsSilent() async {
    let thrown = await buyWithGrantFirst { throw StoreScript.Unreachable() }
    #expect(thrown.isPro)
    #expect(thrown.lastError == nil)
    let unverified = await buyWithGrantFirst { .unverified(reason: "Bad receipt") }
    #expect(unverified.isPro)
    #expect(unverified.lastError == nil)
  }

  @Test("Pending after the purchase was granted leaves no note")
  func pendingAfterGrantIsSilent() async {
    let store = await buyWithGrantFirst { .pending }
    #expect(store.isPro)
    #expect(!store.isPurchasePending)
  }

  @Test("A failed call whose transaction is waiting unfinished unlocks, without an error")
  func failureWithUnfinishedTransactionUnlocks() async {
    let script = StoreScript()
    let store = await readyStore(script, script.failingProduct())
    await script.setUnfinished([.verified(script.transaction())])
    await store.purchase()
    #expect(store.isPro)
    #expect(store.lastError == nil)
    #expect(await script.finished == ["pro"])
  }

  @Test("A failed call whose purchase is already an entitlement unlocks, without an error")
  func failureWithEntitlementUnlocks() async {
    let script = StoreScript()
    let store = await readyStore(script, script.product(outcome: .unverified(reason: "Bad")))
    await script.setEntitlements([script.transaction()])
    await store.purchase()
    #expect(store.isPro)
    #expect(store.lastError == nil)
  }

  @Test("A transaction that comes just after the failure unlocks, without an error")
  func failureBeforeTheTransactionUnlocks() async {
    let script = StoreScript()
    let store = await readyStore(script, script.failingProduct())
    store.recoveryPauses = [.zero, .milliseconds(300)]
    let buying = Task { await store.purchase() }
    for _ in 0..<2000 where await script.purchases == 0 {
      try? await Task.sleep(for: .milliseconds(1))
    }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(!store.isPro)
    #expect(store.lastError == nil)
    script.updatesContinuation.yield(.verified(script.transaction()))
    await buying.value
    #expect(store.isPro)
    #expect(store.lastError == nil)
  }

  @Test("A revoked transaction beside the new one does not lock what was just bought")
  func revokedBesideTheNewOneKeepsPro() async {
    let script = StoreScript()
    let store = await readyStore(script, script.failingProduct())
    await script.setUnfinished([
      .verified(script.transaction()), .verified(script.transaction(revoked: true)),
    ])
    await store.purchase()
    #expect(store.isPro)
    #expect(store.lastError == nil)
  }

  @Test("A look that never answers does not hold the error back")
  func stalledRecoveryStillFails() async {
    let script = StoreScript()
    let store = await readyStore(script, script.failingProduct())
    store.recoveryPauses = [.zero]
    store.recoveryTimeout = .milliseconds(50)
    let gate = await script.gateEntitlements()
    await store.purchase()
    #expect(store.lastError != nil)
    #expect(!store.isWorking)
    gate.open()
  }

  @Test("A failed purchase with nothing bought still says so, and stays locked")
  func realFailureIsShown() async {
    let script = StoreScript()
    let store = await readyStore(script, script.failingProduct())
    await store.purchase()
    #expect(!store.isPro)
    #expect(store.lastError != nil)
    #expect(!store.isWorking)
  }

  @Test("A subscriber whose purchase to keep Pro fails still sees the error")
  func subscriberSeesTheFailure() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction(subscription: true)])
    let store = await readyStore(script, script.failingProduct())
    await store.purchase()
    #expect(store.isPro)
    #expect(!store.ownsPro)
    #expect(store.lastError != nil)
  }

  @Test("A failed purchase never takes a subscriber's Pro away when the read finds nothing")
  func failureKeepsTheSubscribersPro() async {
    let script = StoreScript()
    await script.setEntitlements([script.transaction(subscription: true)])
    let store = await readyStore(script, script.failingProduct())
    await script.setEntitlements([])
    await store.purchase()
    #expect(store.isPro)
    #expect(store.lastError != nil)
  }
}
