// swift-tools-version: 6.4
import PackageDescription

// Twelve products, deliberately split.
//
// `SupportKit` is Foundation-only, so it can be unit-tested without a host app
// and imported from a non-UI module. `SupportKitUI` is the SwiftUI surface. An
// app that only wants the URL builder does not pull SwiftUI in to get it.
//
// `SupportKitSettings` is the settings scaffold, and it is a third product for
// the same reason the first two are split rather than one. `SupportKitUI` is a
// hundred and thirty lines that nine shipping apps already link and that has no
// reason to change again; the scaffold is where twelve apps' disagreements about
// their settings pane will land, and it will churn. Keeping them apart means a
// minor bump for a sidebar metric does not re-review the Help menu.
//
// `SupportKitMenuBar` and `SupportKitToolbar` are macOS-only chrome that only
// some apps draw, and an app that links the Help menu should inherit neither.
//
// `SupportKitChrome` is the floating chrome over an app's content, on both
// platforms: buttons, toggles, bars, panels and a tool rail, in Liquid Glass. The
// fleet is all glass (the owner's call, 2026-12-11, replacing an older rule that
// the package draw none outside the toolbar), and these are the pieces the apps
// share so that they look and answer alike. Its own product because it is what an
// app draws over its canvas, which an app wanting only the Help menu has no use for.
//
// `SupportKitMemory` is the memory budget for apps that run on-device inference,
// and it depends on nothing — not even on MLX, which is what it was written for.
// Every app that links the Help menu would otherwise fetch mlx-swift to get it;
// the app hands the two numbers to MLX itself, in three lines. It is also the
// only product with no UI at all, which is why it is not folded into
// `SupportKit`: an app that wants the budget has no use for the support URLs.
//
// `SupportKitModels` downloads, verifies and installs on-demand models. It draws
// nothing either, and links Core ML and CryptoKit, which no app wanting a Help
// menu should pay for.
//
// `SupportKitDriving` lets an agent drive a Debug build without taking the Mac's focus:
// commands arrive through a file in the app's own temporary directory and are delivered to
// its windows as `NSEvent`s, so nothing is posted to the session the person is typing in.
// Its own product because it is an input channel that bypasses Accessibility permission,
// so it compiles to nothing outside DEBUG, and no app should link it by accident with the
// Help menu. macOS only; on iOS the module is empty.
//
// `SupportKitTestHost` keeps an app's hosted test run off the screen of the person working at
// the Mac: under a test host the app is never the active app, opens nothing at launch, and
// keeps every window it has off every display. Its own product because it is test machinery
// the app links, acting only in DEBUG and only when XCTest loaded it; every other product
// is something the app shows or does. macOS only; on iOS the module is empty.
//
// `SupportKitStore` is the Pro purchase: StoreKit's half of what `SupportKitSettings`
// draws. Its own product because it links StoreKit, which an app wanting the Help menu
// should not pay for, and because it draws nothing: the sheet and the pane take values and
// closures, never a store, so the two halves stay independent and an app can adopt either.
//
// `SupportKitSidebar` is what a grouped sidebar with drag and drop shares: the drop
// highlight that lights a whole section rather than the row under the pointer, the outlines
// it and a selected row draw, the switch that turns the sidebar table's own highlights off,
// the group colour palette and the New Group sheet. Cadence, Valise and Carbone each carried a
// copy, and the Mac sidebar's drag reporting (enter before leave, no drag session) was fixed in
// one copy at a time. Its own product because only apps with groups draw it; each keeps its
// group model, its sections and what a drop does, and hands these views values and closures.
//
// The platform floor follows the consuming apps, which are now all on macOS 26
// and iOS 26 — checked target by target, including Cupertino's bridge helper at
// macOS 14, which links no package product and so does not hold the floor down.
//
// It was macOS 15 / iOS 17 on the reasoning that nothing here needs more, which
// was true of SupportKit and SupportKitUI and stopped being true when
// SupportKitMenuBar arrived: `.buttonStyle(.glass)` is a macOS 26 API, and a
// declared floor of 15 meant CI built the package on a runner whose toolchain
// could not compile it. That job had been failing since 1.2.0 — three releases
// during which the package's own tests never ran on either runner.
//
// Raising the floor is the honest fix rather than availability-guarding the
// call: no consumer is below 26, so a guard would be dead code protecting
// nobody.
//
// `defaultLocalization` is what gives `Bundle.module` a localization table at
// all, and it names the language the source is written in. Each UI target
// owns a `Resources/Localizable.xcstrings`, because a bare `Text("…")`
// inside a package resolves against `Bundle.main` — the host app's bundle — finds
// no entry there, and draws the English key to a French user with no build error
// and no crash. Two apps in the fleet are bilingual, and that is the reason one
// of them rebuilt the Help menu and the support rows by hand rather than link
// them. Every string these targets draw goes through `localized(_:)`, which names
// `.module`, and `SupportKitLocalizationTests` holds the catalogs to the call
// sites. `SupportKitStore` draws nothing but owns a catalog too, for the purchase
// errors an app shows as they are.
//
// `SupportKit` has no catalog on purpose. Its English — the issue template, the
// clipboard summary, the mail body — is read by the maintainer, not shown in the
// app.
let package = Package(
  name: "swift-support-kit",
  defaultLocalization: "en",
  platforms: [.macOS("26.0"), .iOS("26.0")],
  products: [
    .library(name: "SupportKit", targets: ["SupportKit"]),
    .library(name: "SupportKitUI", targets: ["SupportKitUI"]),
    .library(name: "SupportKitSettings", targets: ["SupportKitSettings"]),
    .library(name: "SupportKitMenuBar", targets: ["SupportKitMenuBar"]),
    .library(name: "SupportKitToolbar", targets: ["SupportKitToolbar"]),
    .library(name: "SupportKitChrome", targets: ["SupportKitChrome"]),
    .library(name: "SupportKitSidebar", targets: ["SupportKitSidebar"]),
    .library(name: "SupportKitMemory", targets: ["SupportKitMemory"]),
    .library(name: "SupportKitModels", targets: ["SupportKitModels"]),
    .library(name: "SupportKitStore", targets: ["SupportKitStore"]),
    .library(name: "SupportKitDriving", targets: ["SupportKitDriving"]),
    .library(name: "SupportKitTestHost", targets: ["SupportKitTestHost"]),
  ],
  targets: [
    .target(name: "SupportKit"),
    .target(
      name: "SupportKitUI",
      dependencies: ["SupportKit"],
      resources: [.process("Resources")]
    ),
    .target(
      name: "SupportKitSettings",
      dependencies: ["SupportKit", "SupportKitUI"],
      resources: [.process("Resources")]
    ),
    .target(
      name: "SupportKitMenuBar",
      dependencies: ["SupportKit"],
      resources: [.process("Resources")]
    ),
    // No catalog: every word it draws is the app's, handed over as a key or as
    // data, so there is nothing for `SupportKitLocalizationTests` to hold.
    .target(name: "SupportKitToolbar"),
    // No catalog, as the toolbar's: every word it draws is the app's, handed over as a key
    // or as `Text`.
    .target(name: "SupportKitChrome"),
    // A catalog: the group sheet's labels and the palette's colour names.
    .target(
      name: "SupportKitSidebar",
      resources: [.process("Resources")]
    ),
    // No catalog: it draws nothing.
    .target(name: "SupportKitMemory"),
    // No catalog: its error messages are English an app rewords through `describe`.
    .target(name: "SupportKitModels"),
    // No catalog: it draws nothing, and its errors are read by the agent driving it.
    .target(name: "SupportKitDriving", dependencies: ["SupportKitDrivingCatch"]),
    // Not a product: the one thing the channel needs that Swift cannot do, stop an
    // `NSException` raised while a command is performed, so that the command answers an
    // error and the channel goes on (an exception out of its poll stopped it for good). An
    // `@try` is Objective-C. DEBUG and macOS only, as the channel is, so a Release build of
    // it is an empty object; `DEBUG` is defined here because the Swift targets' condition of
    // that name does not reach C.
    .target(
      name: "SupportKitDrivingCatch",
      cSettings: [.define("DEBUG", to: "1", .when(configuration: .debug))]
    ),
    // No catalog: it draws nothing.
    .target(name: "SupportKitTestHost"),
    // A catalog: its purchase errors are shown to the user as they are.
    .target(
      name: "SupportKitStore",
      dependencies: ["SupportKit"],
      resources: [.process("Resources")]
    ),
    .testTarget(name: "SupportKitTests", dependencies: ["SupportKit"]),
    .testTarget(name: "SupportKitUITests", dependencies: ["SupportKit", "SupportKitUI"]),
    .testTarget(name: "SupportKitSettingsTests", dependencies: ["SupportKitSettings"]),
    .testTarget(name: "SupportKitMenuBarTests", dependencies: ["SupportKitMenuBar"]),
    .testTarget(name: "SupportKitToolbarTests", dependencies: ["SupportKitToolbar"]),
    .testTarget(name: "SupportKitChromeTests", dependencies: ["SupportKitChrome"]),
    .testTarget(name: "SupportKitSidebarTests", dependencies: ["SupportKitSidebar"]),
    .testTarget(name: "SupportKitMemoryTests", dependencies: ["SupportKitMemory"]),
    .testTarget(name: "SupportKitModelsTests", dependencies: ["SupportKitModels"]),
    .testTarget(name: "SupportKitStoreTests", dependencies: ["SupportKitStore"]),
    // Not a product: what the test targets that make windows share, the main loop they need
    // under `swift test` (see `MainLoop`).
    .target(name: "SupportKitTestSupport", path: "Tests/SupportKitTestSupport"),
    // The test host's off-screen window, for the tests that send a drag through a real one.
    .testTarget(
      name: "SupportKitDrivingTests",
      dependencies: [
        "SupportKitDriving", "SupportKitTestHost", "SupportKit", "SupportKitTestSupport",
      ]),
    .testTarget(
      name: "SupportKitTestHostTests",
      dependencies: ["SupportKitTestHost", "SupportKitTestSupport"]),
    // Depends on no module: it reads the sources and the catalogs off disk, so a
    // lookup that happens to resolve at runtime for the wrong reason cannot fool it.
    .testTarget(name: "SupportKitLocalizationTests"),
  ]
)
