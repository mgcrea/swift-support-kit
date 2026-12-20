import SupportKit
import SwiftUI

/// `ProPurchaseState` moved to `SupportKit` in 1.21.0; apps that import only this module
/// still name it.
@_exported import enum SupportKit.ProPurchaseState

/// One thing Pro unlocks, as the Pro pane lists it.
///
/// Not called `ProFeature` because balise and cadence already have an enum by
/// that name, and it is the right name there: theirs decides what is gated. This
/// only describes a row. The intended shape is one `entry` property on the app's
/// own enum, so the gate, the paywall and this list are read from one place and
/// a feature cannot ship in one of them and be missing from the others.
public struct ProFeatureEntry: Identifiable, Sendable {
  public let id: String
  /// In the **app's** catalog: `LocalizedStringResource` defaults to
  /// `Bundle.main`, which is the host app when the value is built there.
  public let title: LocalizedStringResource
  public let summary: LocalizedStringResource?
  public let systemImage: String
  /// The app version this feature joined Pro in, three-part like
  /// `MARKETING_VERSION`. Nil for anything that has been there since Pro
  /// launched, which never draws as new.
  public let since: String?

  public init(
    id: String,
    title: LocalizedStringResource,
    summary: LocalizedStringResource? = nil,
    systemImage: String,
    since: String? = nil
  ) {
    self.id = id
    self.title = title
    self.summary = summary
    self.systemImage = systemImage
    self.since = since
  }

  /// Whether the row wears a "New" badge in the build that is running.
  ///
  /// New for the whole minor it arrived in, so a feature from 1.4.0 is still
  /// new in 1.4.2 and stops being new at 1.5.0. Tied to the version rather than
  /// to what this user has already looked at, which needs no defaults key: the
  /// badge answers "what did this release add", the same question for everyone,
  /// and it clears by itself on the next minor rather than waiting for a visit
  /// that may never happen.
  public func isNew(installedVersion: String = ReleaseNotes.bundleVersion) -> Bool {
    guard let since else { return false }
    return Self.minor(since) == Self.minor(installedVersion)
  }

  /// The list as the pane draws it: this minor's additions first, then the rest
  /// in the order the app gave. Stable, so the app's order still means something.
  public static func ordered(
    _ entries: [ProFeatureEntry], installedVersion: String = ReleaseNotes.bundleVersion
  ) -> [ProFeatureEntry] {
    entries.filter { $0.isNew(installedVersion: installedVersion) }
      + entries.filter { !$0.isNew(installedVersion: installedVersion) }
  }

  private static func minor(_ version: String) -> [Int] {
    let parts = version.split(separator: ".").map { Int($0) ?? 0 }
    return [parts.first ?? 0, parts.count > 1 ? parts[1] : 0]
  }
}

/// The features Pro covers, as a `Section` for a `Form` the app already has.
/// What `ProSettingsPane` draws, and what a licence-key pane (bastion,
/// cupertino) can embed without taking the StoreKit wording with it.
///
/// Drawn in both states on purpose. Before the purchase it is the pitch; after
/// it, it is the receipt, and the one place a buyer finds what a later release
/// added to what they already own. A pane that shrinks to "thank you" once
/// unlocked hides exactly the news its most loyal users would want.
public struct ProFeaturesSection: View {
  private let features: [ProFeatureEntry]
  private let isUnlocked: Bool
  private let footer: LocalizedStringKey?
  private let installedVersion: String

  /// - Parameter footer: a sentence under the list, in the **app's** catalog: a caveat on
  ///   the whole offer rather than on one feature (Balise's "the overlays cover France"),
  ///   which read as belonging to whichever row it was attached to.
  public init(
    features: [ProFeatureEntry],
    isUnlocked: Bool,
    footer: LocalizedStringKey? = nil,
    installedVersion: String = ReleaseNotes.bundleVersion
  ) {
    self.features = features
    self.isUnlocked = isUnlocked
    self.footer = footer
    self.installedVersion = installedVersion
  }

  public var body: some View {
    Section {
      ForEach(ProFeatureEntry.ordered(features, installedVersion: installedVersion)) { feature in
        ProFeatureRow(
          feature: feature,
          isNew: feature.isNew(installedVersion: installedVersion),
          isUnlocked: isUnlocked)
      }
    } header: {
      Text(isUnlocked ? localized("Included with your purchase") : localized("What Pro unlocks"))
    } footer: {
      if let footer {
        Text(footer)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

/// Settings ▸ Pro for an app sold through StoreKit: where the purchase stands,
/// what it covers, and Buy / Restore. What a pane enum's `.pro` case returns.
///
/// Not a paywall. The paywall interrupts at a locked feature and names it; this
/// is where somebody comes to check what they own, or to restore, with nothing
/// blocking them. It takes values and closures rather than a store, because
/// every app's store was different (`ProStore`, `PurchaseManager`,
/// `EntitlementStore`), and an app moving to `SupportKitStore`'s `ProStore` can
/// adopt the pane before the store or the other way round.
public struct ProSettingsPane<Notes: View>: View {
  private let app: SupportApp
  private let productName: LocalizedStringKey
  private let state: ProPurchaseState
  private let features: [ProFeatureEntry]
  private let alwaysFree: LocalizedStringKey?
  private let isWorking: Bool
  private let isLoadingProduct: Bool
  private let errorMessage: String?
  private let isPending: Bool
  private let unlockedDetail: LocalizedStringKey?
  private let priceToOwn: String?
  private let featuresFooter: LocalizedStringKey?
  private let notes: Notes
  private let installedVersion: String
  private let purchase: () -> Void
  private let retry: (() -> Void)?
  private let restore: () -> Void
  private let resetPurchase: (() -> Void)?

  /// - Parameters:
  ///   - productName: "Contour Pro", in the app's catalog.
  ///   - alwaysFree: a sentence on what stays free, drawn under the list. Worth
  ///     passing: a pitch that says only what is locked reads as if everything is.
  ///   - isWorking: a purchase or restore is in flight; both buttons disable.
  ///   - isLoadingProduct: the product is being asked for again. The action shows progress
  ///     and Restore stays enabled: it does not need the product, and a slow lookup must not
  ///     take it away.
  ///   - errorMessage: the store's last error, already worded by the app.
  ///   - isPending: a purchase waiting for Ask to Buy or a deferred payment; draws the
  ///     kit's note, so an app need not word its own in `notes`.
  ///   - featuresFooter: a caveat under the feature list, in the app's catalog. See
  ///     `ProFeaturesSection`'s `footer`.
  ///   - notes: drawn in the first section, under the status line and beside the actions:
  ///     the store states the package cannot know. A purchase waiting for Ask to Buy or a
  ///     deferred card payment is neither success nor failure, and saying nothing reads as a
  ///     button that did nothing; an app with a consequence of unlocking that needs a
  ///     relaunch says so here. Each app words its own, in its own catalog.
  ///   - unlockedDetail: the sentence under the product name once unlocked, in the
  ///     **app's** catalog. Nil draws the package's thank-you. For an app that
  ///     gives Pro to people who paid for it before Pro existed (D1Explorer,
  ///     R2Explorer and DevPulse were paid downloads first), which is the one
  ///     unlocked state a plain "thank you" does not explain. With `priceToOwn`, it
  ///     replaces the kit's "included with your subscription" sentence instead.
  ///   - priceToOwn: the price of keeping Pro, for somebody who has it only while a
  ///     subscription runs (`ProStore.priceToOwn`). While the state is `.unlocked`, the
  ///     pane then says Pro is included rather than thanking them for a purchase, and
  ///     offers Buy for it in place of Purchased: they already have every feature, and
  ///     buying keeps them when the subscription ends. Nil, the default, is the pane as it
  ///     was. Never pass a price to somebody who owns Pro.
  ///   - purchase: buy, or open the app's upgrade sheet. The pane never calls
  ///     StoreKit itself.
  ///   - retry: asks the store again, `{ pro.start() }`. With it, a product that did not
  ///     load gets Try Again in place of Unavailable and is asked for once as the pane
  ///     appears.
  public init(
    app: SupportApp,
    productName: LocalizedStringKey,
    state: ProPurchaseState,
    features: [ProFeatureEntry],
    alwaysFree: LocalizedStringKey? = nil,
    isWorking: Bool = false,
    isLoadingProduct: Bool = false,
    errorMessage: String? = nil,
    isPending: Bool = false,
    unlockedDetail: LocalizedStringKey? = nil,
    priceToOwn: String? = nil,
    featuresFooter: LocalizedStringKey? = nil,
    installedVersion: String = ReleaseNotes.bundleVersion,
    purchase: @escaping () -> Void,
    retry: (() -> Void)? = nil,
    restore: @escaping () -> Void,
    resetPurchase: (() -> Void)? = nil,
    @ViewBuilder notes: () -> Notes
  ) {
    self.app = app
    self.productName = productName
    self.state = state
    self.features = features
    self.alwaysFree = alwaysFree
    self.isWorking = isWorking
    self.isLoadingProduct = isLoadingProduct
    self.errorMessage = errorMessage
    self.isPending = isPending
    self.unlockedDetail = unlockedDetail
    self.priceToOwn = priceToOwn
    self.featuresFooter = featuresFooter
    self.notes = notes()
    self.installedVersion = installedVersion
    self.purchase = purchase
    self.retry = retry
    self.restore = restore
    self.resetPurchase = resetPurchase
  }

  private var isUnlocked: Bool { state == .unlocked }

  /// Whether the action is Try Again: no product, and the app passed a way to ask again.
  nonisolated static func showsTryAgain(state: ProPurchaseState, hasRetry: Bool) -> Bool {
    hasRetry && state == .locked(price: nil)
  }

  /// Whether the action shows progress: a purchase or restore, or asking for the product again.
  nonisolated static func actionShowsProgress(isWorking: Bool, isLoadingProduct: Bool) -> Bool {
    isWorking || isLoadingProduct
  }

  /// The price Buy shows while Pro is unlocked: `priceToOwn`, and only while unlocked. Nil
  /// draws Purchased. Locked, the price comes from the state, never from here.
  nonisolated static func unlockedOffer(state: ProPurchaseState, priceToOwn: String?) -> String? {
    state == .unlocked ? priceToOwn : nil
  }

  private var unlockedOffer: String? {
    Self.unlockedOffer(state: state, priceToOwn: priceToOwn)
  }

  /// Only a purchase or restore in flight disables Restore, never a product lookup.
  nonisolated static func restoreIsDisabled(isWorking: Bool) -> Bool { isWorking }

  public var body: some View {
    Form {
      // The actions sit in the first section, beside the status they change,
      // rather than under the list. Under it they fell below the window in the
      // first app that adopted the pane (KVExplorer's settings window, at 450
      // points, hid Buy and Restore until you scrolled), and a height that
      // shows them depends on how many features and how long an "Always free"
      // each app passes. At the top they are visible at any window height and
      // are the first thing in an iPhone sheet.
      Section {
        HStack(alignment: .center, spacing: 12) {
          Label {
            VStack(alignment: .leading, spacing: 2) {
              Text(productName).font(.body.weight(.semibold))
              statusText
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
          } icon: {
            Image(systemName: isUnlocked ? "checkmark.seal.fill" : "sparkles")
              .foregroundStyle(isUnlocked ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
          }
          Spacer(minLength: 0)
          if Self.actionShowsProgress(isWorking: isWorking, isLoadingProduct: isLoadingProduct) {
            ProgressView().controlSize(.small)
          }
          actionButton
        }
        notes
        if isPending {
          Text(localized("Waiting for approval. The purchase completes as soon as it is approved."))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        if let errorMessage {
          Text(errorMessage)
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
        }
        // Restore is drawn in every state. App Review requires it for a
        // non-consumable, and hiding it once unlocked hides it from the one
        // person who needs it: somebody whose entitlement failed to load.
        Button(localized("Restore Purchase"), action: restore)
          .disabled(Self.restoreIsDisabled(isWorking: isWorking))
        // Passed only where the purchase is not real money (`ProStore.canResetPurchase`), so
        // no copy from the App Store ever draws it.
        if isUnlocked, let resetPurchase {
          Button(localized("Reset Purchase"), role: .destructive, action: resetPurchase)
            .disabled(isWorking)
            .help(
              localized(
                "Back to Free on this copy, to try the purchase again. Buy or Restore undoes it."))
        }
      }

      ProFeaturesSection(
        features: features, isUnlocked: isUnlocked, footer: featuresFooter,
        installedVersion: installedVersion)

      if let alwaysFree {
        Section(localized("Always free")) {
          Text(alwaysFree)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .formStyle(.grouped)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("settings.pro.content")
    // Once, as it appears: whoever opened the pane came to see the price.
    .onAppear { if Self.showsTryAgain(state: state, hasRetry: retry != nil) { retry?() } }
  }

  @ViewBuilder private var actionButton: some View {
    switch state {
    case .unknown:
      EmptyView()
    case .unlocked:
      if let price = unlockedOffer {
        // Bordered, not prominent: nothing is locked, and this is an offer, not a gate.
        Button(localized("Buy for \(price)"), action: purchase)
          .buttonStyle(.bordered)
          .disabled(isWorking)
          .help(localized("Keeps Pro for good, after the subscription ends."))
      } else {
        Label(localized("Purchased"), systemImage: "checkmark")
          .foregroundStyle(.secondary)
          .font(.callout)
      }
    case .locked(let price?):
      Button(localized("Buy for \(price)"), action: purchase)
        .buttonStyle(.borderedProminent)
        .disabled(isWorking)
    case .locked(nil):
      if let retry {
        Button(localized("Try Again"), action: retry)
          .disabled(isWorking || isLoadingProduct)
          .help(localized("The App Store could not be reached."))
      } else {
        Button(localized("Unavailable")) {}
          .disabled(true)
          .help(localized("The App Store could not be reached."))
      }
    }
  }

  /// The app's `unlockedDetail` when it passed one and Pro is unlocked, otherwise the
  /// package's sentence for the state: while Pro is unlocked and offered to own, that it is
  /// included, not a thank-you for a purchase that was never made.
  private var statusText: Text {
    if state == .unlocked, let unlockedDetail { return Text(unlockedDetail) }
    return Text(statusDetail)
  }

  private var statusDetail: String {
    switch state {
    case .unknown: localized("Checking your purchase…")
    case .unlocked where unlockedOffer != nil:
      localized("Included with your subscription. Buy it once to keep it for good.")
    case .unlocked:
      localized("Everything is unlocked. Thank you for supporting \(app.displayName).")
    case .locked(nil) where retry != nil: localized("The App Store could not be reached.")
    case .locked: localized("A one-time purchase. No subscription.")
    }
  }
}

/// One feature, as the pane and the upgrade sheet both list it.
struct ProFeatureRow: View {
  let feature: ProFeatureEntry
  let isNew: Bool
  let isUnlocked: Bool

  /// One column for every symbol. At their natural widths a car or a stack of squares is
  /// wider than a pen, and the titles beside them stopped lining up.
  @ScaledMetric(relativeTo: .body) private var iconWidth = 20

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(feature.title)
          if isNew {
            Text(localized("New"))
              .font(.caption2)
              .padding(.horizontal, 6).padding(.vertical, 1)
              .background(Color.accentColor.opacity(0.15), in: Capsule())
              .foregroundStyle(Color.accentColor)
          }
        }
        if let summary = feature.summary {
          Text(summary)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    } icon: {
      Image(systemName: feature.systemImage)
        .foregroundStyle(.tint)
        .frame(width: iconWidth)
    }
    // Unlocked, the row says it is yours without a second column of ticks.
    .accessibilityValue(isUnlocked ? Text(localized("Included")) : Text(verbatim: ""))
  }
}

extension ProSettingsPane where Notes == EmptyView {
  /// The pane with no notes of the app's own, which is every pane written before 1.15.0.
  public init(
    app: SupportApp,
    productName: LocalizedStringKey,
    state: ProPurchaseState,
    features: [ProFeatureEntry],
    alwaysFree: LocalizedStringKey? = nil,
    isWorking: Bool = false,
    isLoadingProduct: Bool = false,
    errorMessage: String? = nil,
    isPending: Bool = false,
    unlockedDetail: LocalizedStringKey? = nil,
    priceToOwn: String? = nil,
    featuresFooter: LocalizedStringKey? = nil,
    installedVersion: String = ReleaseNotes.bundleVersion,
    purchase: @escaping () -> Void,
    retry: (() -> Void)? = nil,
    restore: @escaping () -> Void,
    resetPurchase: (() -> Void)? = nil
  ) {
    self.init(
      app: app, productName: productName, state: state, features: features,
      alwaysFree: alwaysFree, isWorking: isWorking, isLoadingProduct: isLoadingProduct,
      errorMessage: errorMessage,
      isPending: isPending, unlockedDetail: unlockedDetail, priceToOwn: priceToOwn,
      featuresFooter: featuresFooter,
      installedVersion: installedVersion, purchase: purchase, retry: retry, restore: restore,
      resetPurchase: resetPurchase
    ) { EmptyView() }
  }
}
