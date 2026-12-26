import Foundation
import Observation
import StoreKit
import SupportKit
import os

let storeLog = Logger(subsystem: "io.mgcrea.SupportKitStore", category: "pro")

/// The Pro unlock: one non-consumable, what the App Store says about it, and buying and
/// restoring it. Every app in the fleet sells exactly this, so the lifecycle lives here once;
/// what differs per app is in `Configuration`.
///
/// It owns the first entitlement read (a closing window cannot cancel it), retries a product
/// that did not load each time `start()` is called, grants straight from a verified purchase
/// (`currentEntitlements` lags behind one), and never lets a read that began before a grant
/// undo it. The paywall flag, the gate and partial grandfathering stay in each app, built on
/// `isPro`.
///
/// Under a test host (`XCTestConfigurationFilePath` set), the `.live` client starts nothing
/// and settles locked, so a hosted test never reaches StoreKit or reads the machine's
/// purchases. A suite that drives StoreKit through an `SKTestSession` passes
/// `.storeKitTesting`; any other injected client runs the live lifecycle against it.
@Observable
@MainActor
public final class ProStore {
  public enum Mode: Sendable, Equatable {
    case live
    /// No StoreKit, settled at once. Screenshots and demo mode pass a fixture price; an app
    /// not selling yet passes `.forced(isPro: true, price: nil)`.
    case forced(isPro: Bool, price: String?)
  }

  public enum UnlockReason: Sendable, Equatable {
    case purchased
    case upgradedFromPaid
    case forced
  }

  /// Built on the main actor, which is why it is not `Sendable`: it carries `UserDefaults`.
  public struct Configuration {
    public var productID: String
    /// Other product ids that grant Pro: a retired non-consumable, which its buyers own as
    /// they own `productID`, or a subscription that gives Pro while it runs, which they do
    /// not (`ownsPro`, told apart by `TransactionInfo.isSubscription`).
    public var alsoEntitling: Set<String>
    public var mode: Mode
    /// Buyers of the paid app before this version get Pro: compared, component by component,
    /// with `AppTransaction.originalAppVersion`, in the production environment only. That is
    /// the marketing version on macOS but the **build number** on iOS.
    public var upgradeFromPaid: String?
    /// Caches the answer for a correct first frame. A cached `true` shows Unlocked at once;
    /// a cached `false` shows unknown until StoreKit answers. `ownsPro` is cached beside it,
    /// under this key plus `.owns`; an unlock cached before that key existed reads as owned.
    public var cacheKey: String?
    /// Offers Reset Purchase where the purchase is not real money (an Xcode run, TestFlight),
    /// keeping the reset under this key so it outlives a relaunch. Nil offers no reset.
    public var resetKey: String?
    public var defaults: UserDefaults
    /// Called on every change of `isPro`, after the state is updated, never for the
    /// initial value.
    public var onChange: (@MainActor (Bool) -> Void)?

    public init(
      productID: String,
      alsoEntitling: Set<String> = [],
      mode: Mode = .live,
      upgradeFromPaid: String? = nil,
      cacheKey: String? = nil,
      resetKey: String? = nil,
      defaults: UserDefaults = SupportDefaults.store,
      onChange: (@MainActor (Bool) -> Void)? = nil
    ) {
      self.productID = productID
      self.alsoEntitling = alsoEntitling
      self.mode = mode
      self.upgradeFromPaid = upgradeFromPaid
      self.cacheKey = cacheKey
      self.resetKey = resetKey
      self.defaults = defaults
      self.onChange = onChange
    }
  }

  public private(set) var isPro = false
  /// Whether Pro is the person's to keep, rather than on only while a subscription in
  /// `alsoEntitling` runs: an unrevoked purchase of `productID` or of a retired id, Pro that
  /// came with the paid app (`upgradeFromPaid`), or `.forced(isPro: true, …)`, which owns
  /// nothing bought but must never offer Buy in a capture. Never true while `isPro` is false.
  public private(set) var ownsPro = false
  public private(set) var displayPrice: String?
  public private(set) var isLoadingProduct = false
  public private(set) var unlockReason: UnlockReason?
  /// A purchase or restore is in flight.
  public private(set) var isWorking = false
  /// Ask to Buy, or a deferred payment: a note, never an error.
  public private(set) var isPurchasePending = false
  /// Worded and localized by the kit.
  public private(set) var lastError: String?
  /// Whether `resetPurchase()` is offered: a `resetKey` was given, and `AppTransaction` says
  /// this copy was not signed by the App Store for real money. False until it answers.
  public private(set) var canResetPurchase = false
  private(set) var isEntitlementResolved = false
  private(set) var isProductAnswered = false

  @ObservationIgnored let configuration: Configuration
  @ObservationIgnored let client: StoreClient
  @ObservationIgnored private let isIdle: Bool
  @ObservationIgnored var product: ProductInfo?
  @ObservationIgnored var productLoad: Task<Void, Never>?
  @ObservationIgnored private var firstRead: Task<Void, Never>?
  @ObservationIgnored private var environmentRead: Task<Void, Never>?
  @ObservationIgnored private var listener: Task<Void, Never>?
  @ObservationIgnored private var grants = 0
  @ObservationIgnored private var reads = 0
  /// How long a product lookup may take before it counts as unanswered.
  @ObservationIgnored var productTimeout: Duration = .seconds(30)
  /// The waits before each look for a purchase whose call failed: its transaction can come a
  /// moment after the failure.
  @ObservationIgnored var recoveryPauses: [Duration] = [.zero, .seconds(1), .seconds(1)]
  @ObservationIgnored var recoveryTimeout: Duration = .seconds(5)

  public convenience init(_ configuration: Configuration, client: StoreClient = .live) {
    self.init(
      configuration, client: client,
      isTestHost: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil)
  }

  init(_ configuration: Configuration, client: StoreClient, isTestHost: Bool) {
    self.configuration = configuration
    self.client = client
    isIdle = client.isLive && isTestHost
    switch configuration.mode {
    case .forced(let isPro, let price):
      self.isPro = isPro
      ownsPro = isPro
      unlockReason = isPro ? .forced : nil
      displayPrice = price
      isEntitlementResolved = true
      isProductAnswered = true
    case .live:
      if let key = configuration.cacheKey, configuration.defaults.bool(forKey: key) {
        isPro = true
        // Owned unless the cache says otherwise: a buyer must never be offered Pro again,
        // even for the frame before StoreKit answers.
        ownsPro = configuration.defaults.object(forKey: Self.ownsKey(key)) as? Bool ?? true
      }
      if isIdle {
        isEntitlementResolved = true
        isProductAnswered = true
      }
    }
  }

  /// `.unlocked` when Pro; `.unknown` until the entitlement and the product lookup have both
  /// answered; otherwise `.locked(price:)`, where nil means the product did not load.
  public var purchaseState: ProPurchaseState {
    if isPro { return .unlocked }
    guard isEntitlementResolved, isProductAnswered else { return .unknown }
    return .locked(price: displayPrice)
  }

  /// The price of keeping Pro, while it is on only through a subscription: buying makes it
  /// permanent. Nil when Pro is owned, when it is off (`purchaseState` has the price then),
  /// and when the product has not loaded. What `ProSettingsPane`'s `priceToOwn` takes.
  public var priceToOwn: String? {
    isPro && !ownsPro ? displayPrice : nil
  }

  /// The store answered and gave no product, and is not asking again right now. The views
  /// offer Try Again.
  public var isProductUnavailable: Bool {
    runsStoreKit && isProductAnswered && !isLoadingProduct && displayPrice == nil
  }

  /// Live, and not a test host running `.live`.
  var runsStoreKit: Bool {
    guard case .live = configuration.mode else { return false }
    return !isIdle
  }

  // MARK: - Lifecycle

  /// Idempotent. The app calls it at launch, and every view that wants a price calls it as
  /// it appears.
  public func start() {
    guard runsStoreKit else { return }
    if listener == nil {
      let updates = client.updates()
      listener = Task { [weak self] in
        for await update in updates { await self?.handle(update) }
      }
      firstRead = Task { [weak self] in await self?.readFirst() }
      if configuration.resetKey != nil {
        environmentRead = Task { [weak self] in await self?.resolveEnvironment() }
      }
    }
    // The retry: a lookup that failed once (offline at launch, a storefront the product is
    // not sold in) would otherwise leave Unlock dead until the next launch.
    if product == nil, productLoad == nil { loadProduct() }
  }

  /// Waits for the work `start()` began. For tests.
  func settled() async {
    await firstRead?.value
    await productLoad?.value
    await environmentRead?.value
  }

  private func readFirst() async {
    await drainThenRefresh()
  }

  /// Grants what `unfinished` holds, then re-reads. The read counts grants from before the
  /// drain: `currentEntitlements` can lag behind a transaction that is still unfinished, and a
  /// read that only guarded against later grants would take this one back and cache the lock.
  private func drainThenRefresh() async {
    let generation = grants
    for update in await client.unfinished() { await handle(update) }
    await refresh(since: generation)
  }

  /// Re-reads what the App Store says. Discarded when a grant landed meanwhile (since
  /// `generation`, by default since this read began), when a later read started meanwhile
  /// (the newest question gets the last word: a first read that stalled must not undo a
  /// restore, nor an old read that saw a purchase undo the refund after it), and when the
  /// task was cancelled.
  func refresh(since generation: Int? = nil) async {
    reads += 1
    let read = reads
    let generation = generation ?? grants
    let entitlements = await client.currentEntitlements().filter {
      entitles($0.productID) && !$0.isRevoked
    }
    let purchased = !entitlements.isEmpty
    let owned = entitlements.contains { !$0.isSubscription }
    var upgraded: Bool? = false
    // Asked of a subscriber too: Pro that came with the paid app outlasts the subscription.
    if !owned, let cutoff = configuration.upgradeFromPaid {
      switch await client.originalPurchase() {
      case .production(let original): upgraded = Self.version(original, isAtMost: cutoff)
      case .notProduction: upgraded = false
      case .inconclusive: upgraded = nil
      }
    }
    guard !Task.isCancelled, read == reads, grants == generation else { return }
    isEntitlementResolved = true
    // Read now, not before the await: a reset made while the read was out holds.
    if purchased, !isReset {
      // Through a subscription alone, an inconclusive upgrade check (nil) keeps what was
      // known of ownership.
      apply(true, reason: .purchased, owns: owned || upgraded == true ? true : upgraded)
    } else if upgraded == true {
      apply(true, reason: .upgradedFromPaid, owns: true)
    } else if upgraded == false {
      apply(false, reason: nil)
    }
    // nil: inconclusive, so whatever was known stands.
  }

  private func handle(_ update: TransactionUpdate) async {
    guard case .verified(let transaction) = update else { return }
    if entitles(transaction.productID) {
      if transaction.isRevoked {
        // A revoked Family Sharing grant must not remove the person's own purchase.
        await refresh()
      } else if !isReset {
        // A reset holds here too: `updates` can hand the original purchase back at any time.
        grant(transaction)
      }
    }
    await transaction.finish()
  }

  /// Takes a transaction StoreKit handed to a view rather than to `Transaction.updates`: a
  /// product in `alsoEntitling` sold by a `SubscriptionStoreView` or a `StoreView`. A sheet that
  /// sets `onInAppPurchaseCompletion` keeps its transaction to itself, so without this the
  /// purchase opens Pro only at the next launch. Pass what that action or
  /// `currentEntitlementTask(for:)` gives; the same transaction twice does nothing more.
  ///
  /// An entitling one grants, a revoked one re-reads, and either is finished; another product's
  /// is left alone, unfinished, for whoever sells it. There is no nil to pass, on purpose:
  /// `currentEntitlements` lags behind a purchase, so a view that has nothing yet is no reason
  /// to lock what was just bought. A subscription that lapses is seen at the next launch.
  public func accept(_ result: VerificationResult<Transaction>) async {
    var expires: Date?
    if case .verified(let transaction) = result { expires = transaction.expirationDate }
    await accept(TransactionUpdate(result), expires: expires)
  }

  func accept(_ update: TransactionUpdate, expires: Date?) async {
    guard runsStoreKit, case .verified(let transaction) = update, entitles(transaction.productID)
    else { return }
    // A task of its own: closing the view cancels the view's, and a cancelled read drops its
    // answer after it has already overtaken the one before it.
    await Task { await take(transaction, expires: expires) }.value
  }

  private func take(_ transaction: TransactionInfo, expires: Date?) async {
    // The launch's read has the first word, for a while: a grant discards a read still out, and
    // with it what that one was about to say of ownership.
    if let firstRead {
      _ = try? await Self.answer(within: recoveryTimeout) { await firstRead.value }
    }
    if let expires, expires <= .now {
      // Past its date it may still run, in a billing grace period: only the App Store knows.
      await refresh()
    } else if isPro, !transaction.isRevoked {
      // Every view that shows the offer hands over a running subscription as it appears. Pro is
      // on already, and granting again would discard a read for nothing.
      await transaction.finish()
    } else {
      await handle(.verified(transaction))
    }
  }

  /// A subscription's renewal leaves ownership as it was: it neither gives Pro for good nor
  /// takes away the Pro somebody bought.
  func grant(_ transaction: TransactionInfo) {
    grants += 1
    apply(true, reason: .purchased, owns: transaction.isSubscription ? nil : true)
  }

  /// `owns` nil keeps what was known of ownership; turning Pro off always drops it.
  private func apply(_ value: Bool, reason: UnlockReason?, owns: Bool? = nil) {
    let changed = value != isPro
    isEntitlementResolved = true
    isPro = value
    ownsPro = value && (owns ?? ownsPro)
    unlockReason = value ? reason : nil
    if value {
      isPurchasePending = false
      lastError = nil
    }
    if let key = configuration.cacheKey {
      configuration.defaults.set(value, forKey: key)
      configuration.defaults.set(ownsPro, forKey: Self.ownsKey(key))
    }
    if changed { configuration.onChange?(value) }
  }

  nonisolated static func ownsKey(_ cacheKey: String) -> String { cacheKey + ".owns" }

  private var entitlingIDs: Set<String> {
    configuration.alsoEntitling.union([configuration.productID])
  }

  func entitles(_ productID: String) -> Bool { entitlingIDs.contains(productID) }

  // MARK: - Product

  /// Returns at once when the product is loaded; waits for a load already in flight; otherwise
  /// starts one and waits for it.
  public func ensureProduct() async {
    guard runsStoreKit, product == nil else { return }
    if productLoad == nil { loadProduct() }
    await productLoad?.value
  }

  private func loadProduct() {
    isLoadingProduct = true
    let client = client
    let id = configuration.productID
    let timeout = productTimeout
    productLoad = Task { [weak self] in
      var answer: ProductInfo?
      do {
        answer = try await Self.answer(within: timeout) { try await client.products([id]) }.first
        if answer == nil {
          storeLog.error("The App Store returned no product \(id, privacy: .public)")
        }
      } catch {
        storeLog.error(
          "Loading \(id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
      }
      self?.finishLoading(answer)
    }
  }

  struct TimedOut: Error {}

  /// Races `operation` against `timeout`. Not a task group, which would wait at its end for an
  /// operation that ignores cancellation: a lookup that never answers is the case this is for.
  nonisolated static func answer<T: Sendable>(
    within timeout: Duration, _ operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    let pending = OSAllocatedUnfairLock<CheckedContinuation<T, any Error>?>(initialState: nil)
    return try await withCheckedThrowingContinuation { continuation in
      pending.withLock { $0 = continuation }
      let timer = Task {
        try? await Task.sleep(for: timeout)
        pending.withLock { $0.take() }?.resume(throwing: TimedOut())
      }
      Task {
        let result: Result<T, any Error>
        do { result = .success(try await operation()) } catch { result = .failure(error) }
        timer.cancel()
        pending.withLock { $0.take() }?.resume(with: result)
      }
    }
  }

  /// `isProductAnswered` is never reset, so a retry that fails keeps `.locked(price: nil)`
  /// rather than going back to `.unknown`, which would take every PRO badge away while it runs.
  private func finishLoading(_ answer: ProductInfo?) {
    product = answer
    displayPrice = answer?.displayPrice
    isProductAnswered = true
    isLoadingProduct = false
    productLoad = nil
  }

  // MARK: - Purchase

  /// Buys. Asks the store for the product again first when it has none. Ignored while a
  /// purchase or restore is in flight. Works while Pro is on too: somebody with Pro through a
  /// subscription buys it to keep it (`priceToOwn`).
  public func purchase() async {
    guard runsStoreKit, !isWorking else { return }
    isWorking = true
    lastError = nil
    isPurchasePending = false
    defer { isWorking = false }
    await ensureProduct()
    guard let product else {
      if !ownsPro {
        lastError = localized("The App Store did not return the purchase. Try again in a moment.")
      }
      return
    }
    do {
      switch try await product.purchase() {
      case .verified(let transaction):
        // Buying again is what ends a reset: StoreKit hands the original transaction back
        // without charging.
        isReset = false
        // Granted here, not re-read: `currentEntitlements` lags behind a purchase. Bought
        // while a subscription already gives Pro, this is what makes it owned.
        if !transaction.isRevoked, entitles(transaction.productID) { grant(transaction) }
        await transaction.finish()
      case .unverified(let reason):
        storeLog.error("The purchase came back unverified: \(reason, privacy: .public)")
        await failPurchase(localized("The purchase could not be verified: \(reason)"))
      case .pending:
        // Not over a purchase `updates` delivered while this call was out.
        isPurchasePending = !ownsPro
      case .cancelled:
        break
      }
    } catch is CancellationError {
      // Dismissed, by the person or by the task: nothing to say.
    } catch {
      storeLog.error("The purchase failed: \(String(reflecting: error), privacy: .public)")
      await failPurchase(error.localizedDescription)
    }
  }

  /// Shows `message` only when the purchase really did not go through. StoreKit can fail the
  /// call for a payment that succeeded: the transaction then arrives through `updates`, maybe
  /// before the call returns, or waits in `unfinished`. An error over an unlocked Pro got an
  /// app rejected (guideline 2.1(b), 2026-12-22).
  private func failPurchase(_ message: String) async {
    for pause in recoveryPauses where !ownsPro {
      try? await Task.sleep(for: pause)
      await recoverPurchase()
    }
    if !ownsPro { lastError = message }
  }

  /// Grants a purchase whose call failed, and never locks: finding nothing says nothing about
  /// the Pro somebody already has, so this is not `refresh()`, which can turn Pro off.
  private func recoverPurchase() async {
    let client = client
    // Bounded: Buy and Restore both wait while this runs.
    let unfinished = try? await Self.answer(within: recoveryTimeout) { await client.unfinished() }
    for case .verified(let transaction) in unfinished ?? [] where isPurchase(transaction) {
      // A purchase ends a reset, as a verified one does.
      isReset = false
      grant(transaction)
      await transaction.finish()
    }
    // An old entitlement alone does not end a reset.
    guard !ownsPro, !isReset else { return }
    let entitlements = try? await Self.answer(within: recoveryTimeout) {
      await client.currentEntitlements()
    }
    if let transaction = entitlements?.first(where: isPurchase) { grant(transaction) }
  }

  private func isPurchase(_ transaction: TransactionInfo) -> Bool {
    entitles(transaction.productID) && !transaction.isRevoked && !transaction.isSubscription
  }

  /// `AppStore.sync()`, then what it brought back. Says so when there is still nothing.
  public func restore() async {
    guard runsStoreKit, !isWorking else { return }
    isWorking = true
    lastError = nil
    defer { isWorking = false }
    do {
      try await client.sync()
      // Restoring is the other way out of a reset.
      isReset = false
    } catch is CancellationError {
      // The person dismissed the sign-in prompt: they chose not to restore.
      return
    } catch {
      lastError = error.localizedDescription
    }
    await drainThenRefresh()
    if !isPro, lastError == nil {
      lastError = localized("No previous purchase was found on this Apple Account.")
    }
  }

  // MARK: - Reset

  /// Puts this copy back on Free, so the gate and the purchase behind it can be tried again.
  /// A flag kept under `resetKey`, not an erasure: nothing in an app can delete a transaction.
  /// Xcode's Transaction Manager does that for a local run, and Clear Purchase History on the
  /// sandbox account for TestFlight. Buy or Restore ends it. Ignored unless
  /// `canResetPurchase`.
  public func resetPurchase() {
    guard canResetPurchase else { return }
    isReset = true
    lastError = nil
    isPurchasePending = false
    apply(false, reason: nil)
  }

  /// Offers the reset anywhere the purchase is not real money. A `DEBUG` check alone would
  /// miss TestFlight, a Release build buying in the sandbox; `AppTransaction` says which store
  /// signed this copy. A copy that has left the sandbox drops a reset set while it was there.
  private func resolveEnvironment() async {
    switch await client.originalPurchase() {
    case .notProduction:
      canResetPurchase = true
    case .production:
      canResetPurchase = false
      if isReset {
        isReset = false
        await refresh()
      }
    case .inconclusive:
      // An Xcode run with no StoreKit configuration has no verified `AppTransaction`; a
      // Debug build is never real money, so it may reset. A Release copy that cannot tell
      // keeps what it had.
      #if DEBUG
        canResetPurchase = true
      #endif
    }
  }

  private var isReset: Bool {
    get { configuration.resetKey.map { configuration.defaults.bool(forKey: $0) } ?? false }
    set {
      guard let key = configuration.resetKey else { return }
      if newValue {
        configuration.defaults.set(true, forKey: key)
      } else {
        configuration.defaults.removeObject(forKey: key)
      }
    }
  }

  /// For an app whose paywall opens on a stale error from an earlier attempt.
  public func clearError() {
    lastError = nil
  }

  // MARK: - Without a store

  /// For App Intents and share extensions: a verified, unrevoked purchase of any of
  /// `productIDs`.
  public nonisolated static func hasEntitlement(_ productIDs: Set<String>) async -> Bool {
    await hasEntitlement(productIDs, client: .live)
  }

  nonisolated static func hasEntitlement(_ productIDs: Set<String>, client: StoreClient) async
    -> Bool
  {
    await client.isEntitled(to: productIDs)
  }

  /// Component by component; a missing component is 0, a non-numeric one is 0.
  nonisolated static func version(_ version: String, isAtMost cutoff: String) -> Bool {
    let lhs = version.split(separator: ".").map { Int($0) ?? 0 }
    let rhs = cutoff.split(separator: ".").map { Int($0) ?? 0 }
    for index in 0..<max(lhs.count, rhs.count) {
      let left = index < lhs.count ? lhs[index] : 0
      let right = index < rhs.count ? rhs[index] : 0
      if left != right { return left < right }
    }
    return true
  }
}
