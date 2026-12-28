# swift-support-kit

[![swift](https://img.shields.io/badge/swift-6.0-orange.svg)](https://swift.org)
[![platforms](https://img.shields.io/badge/platforms-macOS%2026%20%7C%20iOS%2026-lightgrey.svg)](#requirements)
[![license](https://img.shields.io/github/license/mgcrea/swift-support-kit.svg)](./LICENSE)

Feedback, support links and App Store rating prompts for Mac and iOS apps — **without the app
ever opening a network connection**.

The app builds a URL and hands it to the system. The website does the sending. That single
constraint is what lets a sandboxed, no-network, "Data Not Collected" app offer a real feedback
form without giving any of that up.

```swift
import SupportKit

extension SupportApp {
    static let silhouette = SupportApp(
        slug: "silhouette",
        displayName: "Silhouette",
        siteURL: URL(string: "https://silhouette.mgcrea.io")!,
        trackerURL: URL(string: "https://github.com/mgcrea/support/tree/main/silhouette")!
    )
}

// https://silhouette.mgcrea.io/feedback/?v=1&app=silhouette&kind=bug
//   &av=1.4%20(168)&os=macOS%2026.4&hw=Mac16,10&lang=en
openURL(SupportApp.silhouette.feedbackURL(kind: .bug))
```

## Why not just POST it

Because for a lot of apps you cannot, and for the rest you should not want to.

- **Entitlements.** An app that ships without `com.apple.security.network.client` cannot make
  the request at all. If its privacy page invites users to verify that with
  `codesign -d --entitlements -`, adding the entitlement to power a feedback form breaks a
  published, checkable promise.
- **Privacy labels.** An in-app POST of user-typed text makes the App Store label *User
  Content*, plus *Contact Info → Email* if the address is collected in-app. Handing off a URL
  keeps every listing at **Data Not Collected**, because the app genuinely collects nothing.
- **It is inspectable.** A POST can only be described to the user. A URL is sitting in the
  address bar, in full, before they press anything. That is a property you can actually prove.

The corollary is a rule for the receiving page: **render the diagnostics as visible, editable,
deletable fields.** Never hidden inputs. The moment they are hidden, "you can see everything it
sends" stops being true and the whole argument collapses.

## What it sends

Four facts, and it is worth reading the list for what is *not* there:

| param | example | |
| --- | --- | --- |
| `v` | `1` | contract version — the receiving page rejects what it does not know |
| `app` | `silhouette` | slug: tracker label, query key and database key, one string |
| `kind` | `bug` | `bug` \| `idea` \| `question` |
| `av` | `1.4 (168)` | short version and build |
| `os` | `macOS 26.4` | composed, never `operatingSystemVersionString` |
| `hw` | `Mac16,10` | model identifier |
| `lang` | `en` | language only, never the region |
| `s` | optional | subject seed, ≤ 120 chars, truncated on a grapheme boundary |

No username, no hostname, no file or folder paths, no document names, no serial number, **no
persistent identifier of any kind**. Two reports from the same machine are not linkable by
anything in this list. A test asserts it.

## Install

```swift
.package(url: "https://github.com/mgcrea/swift-support-kit.git", .upToNextMinor(from: "1.40.0"))
```

Twelve products; the main ones are below, and `SupportKitMemory`, `SupportKitModels`,
`SupportKitStore`, `SupportKitDriving`, `SupportKitTestHost` and `SupportKitSidebar` have their
own sections. `SupportKit` is Foundation-only, so it unit-tests without a host app and imports
from non-UI modules. `SupportKitUI` adds the SwiftUI surface. `SupportKitSettings` adds the
settings scaffold, kept separate because it is the part that will churn. `SupportKitMenuBar`
adds the menu bar panel, which is macOS-only. `SupportKitToolbar` adds the two-line toolbar
controls, also macOS-only. `SupportKitChrome` adds the floating chrome over an app's content, on
both platforms — see [Floating chrome](#floating-chrome). `SupportKitStore` is StoreKit's half of Settings ▸ Pro — see
[The Pro store](#the-pro-store).

## The Help menu

```swift
import SupportKitUI

.commands {
    SupportCommands(app: .silhouette, preferIssueTracker: false) { showHelp = true }
}
```

`preferIssueTracker` orders the two links. Set it **true** for developer-facing apps, where a
public, searchable, subscribable GitHub issue is a feature. Set it **false** where a GitHub
account is a wall — nobody posts a client's unreleased artwork to a public tracker to report a
bug in it.

The ⌘/ help action stays a closure. Every app already routes it its own way, and replacing that
plumbing is not this package's job.

## Settings

The sidebar, the persisted pane, the accessibility identifiers and the deep-linking, once. The
app supplies only its pane bodies.

```swift
import SupportKitSettings

enum SettingsPane: String, SupportKitSettings.SettingsPane {
    case general, activity, about, licence

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .activity: "Activity"
        case .about: "About"
        case .licence: "Licence"
        }
    }
    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .activity: "list.bullet.rectangle"
        case .about: "info.circle"
        case .licence: "key"
        }
    }
    var group: SettingsPaneGroup { self == .licence ? .entitlement : .configuration }
    static var defaultPane: Self { .general }
}

enum Support {
    static let app = SupportApp(slug: "cupertino", displayName: "Cupertino", siteURL: …)
    static let settings = SettingsSelection<SettingsPane>(app: app, legacyKeys: ["settingsPane"])
}

SettingsScaffold(selection: Support.settings, staged: DemoSeed.stagedPane) { pane in
    switch pane {
    case .general: GeneralPane()
    case .activity: ActivityPane()
    case .about: AboutSettingsPane(app: Support.app)
    case .licence: LicencePane()
    }
}
.settingsWindowSize(CGSize(width: 720, height: 520))
```

### Deep-linking

Two lines, in this order, and the order is the whole mechanism:

```swift
Support.settings.select(.licence)
openSettings()                       // or the app's own window controller
```

The write moves the sidebar; opening is a separate act. The scaffold binds through
`@AppStorage`, so the write lands whether the window is being built for the first time or has
been open behind Xcode for an hour. Mirroring the value into `@State` is exactly how a deep link
into an *already-open* window stops working — and only for that case, which is the one nobody
tests.

`openSettings` is deliberately not wrapped: it does not exist on iOS, and the two `LSUIElement`
apps open a hand-built `NSWindow` that knows about their dock presence, tabbing mode and
activation policy. The contract stops at the write.

### `legacyKeys` is not optional for three apps

`SettingsSelection(app:)` derives `"<slug>.settingsPane"`. Any app that shipped a bare
`"settingsPane"` must pass `legacyKeys: ["settingsPane"]` or every user's pane silently resets.
The migration runs once, only when the canonical key is empty, and removes the old key.

### Launch at login

macOS only. One `LoginItem` per app beside its `SupportApp`, one call at launch, and the section
as the **first** thing in the General pane:

```swift
enum Support {
    static let loginItem = LoginItem(app: app)       // cupertino: legacyDesiredKeys: ["launchAtLoginDesired"]
}

// applicationDidFinishLaunching, after any screenshot-mode early return
Support.loginItem.healIfNeeded()

Form {
    LaunchAtLoginSection(Support.loginItem, detail: "Starts on demand anyway; this removes the wait.")
    // …the rest of General
}
```

It keeps two facts apart: what the user **asked for** (`<slug>.launchAtLogin`) and what
`SMAppService` **reports**. A registration is a bundle at a path, and a Sparkle update replaces
the bundle — with only the service's answer, the box is quietly unticked after an update and the
app has stopped launching at login. `healIfNeeded()` re-registers once when the two disagree. An
item that was already enabled before the app adopted this is taken as asked for, so existing users
are covered from their next update.

The section draws what the service reports, never the last request. It says when macOS is waiting
on the user's approval, and it refuses to register a translocated copy or one outside an
Applications folder, which would leave a login item pointing at a path that is about to vanish.
Under a screenshot capture pass `service: PinnedLoginItemService()` and an `/Applications`
`bundleURL`, so the golden shows neither the capturing Mac's registration nor the location warning.

### About

```swift
AboutSettingsPane(app: Support.app)              // a whole pane
AboutSettingsSection(app: Support.app)           // just the rows, for an existing Form
```

Version and build from `Diagnostics`, the machine, a copy button that writes
`Diagnostics.bugReportSummary` to the pasteboard, and `SupportSettingsSection` beneath it.

The support rows matter most on an **iPhone**, which has no Help menu for `SupportCommands` to
fill — without them the feedback form, the tracker and the support page are reachable from
nowhere at all. An iPad with a menu bar gets both.

Pass `diagnostics:` to pin the version for a screenshot run. A real version number renders into
every settings capture, which churns a golden gate on each release and can publish a version to
a marketing site before the listing showing it has caught up.

### Screenshots

`staged:` forces a pane **and drops every selection write** while it is set, so a capture run
cannot land on whatever the developer last had open, and cannot change it either. `onPaneChange:`
is there to assert on: a settings window that came up on the wrong pane is a valid,
correctly-sized, perfectly still photograph that every automated gate passes.

The package never learns about `DemoSeed`, `ScreenshotStage` or `DemoMode` — differently named
per-app types with different launch-argument parsing. It takes a pane or nil.

### Sizing

`.settingsWindowSize(_:)` goes on the **content**, never the scene or the window. A `Settings`
scene sizes itself to its content, so `NSWindow.setContentSize` loses to SwiftUI's clamp: it
takes the height and silently drops the width. Three apps in the fleet found that separately
before anyone noticed it was one bug.

### Colour rows

`SwatchColorPicker` is a settings row for a colour: the label, a chip that opens a few swatches
chosen for what is being coloured, a hex field for anything else, and the system panel past that.
`set(nil)` means "remove the key" — the caller stores nothing rather than the default's hex, so a
later change to the default reaches everyone who never picked. The palette is the app's own.

```swift
SwatchColorPicker(
  "Paper", value: paper, default: .hex(0xF7F5ED), palette: papers
) { SupportDefaults.store.set($0?.hex, forKey: "app.paper") }
```

`SwatchColorWell` is the row's chip on its own, for a layout the row does not fit: a run of
colours side by side, each under its caption. The label is whatever shows the colour, and a click
opens the same popover. It has no restore button: the default is the popover's first swatch.

```swift
SwatchColorWell(value: red, default: .hex(0xD62828), palette: notes) { store($0?.hex) } label: {
  Circle().fill(red.color).frame(width: 14, height: 14)
}
.accessibilityLabel("C")
```

### Pro gates

Settings ▸ Pro is where somebody checks what they own. The gate is where they meet Pro: a
locked control, and the sheet it raises. Three pieces, none of which calls StoreKit: they take
values and closures, which [`ProStore`](#the-pro-store) supplies, or the app's own store.

- `ProBadge(state:)`: the "PRO" capsule beside a locked control. It draws nothing while the
  state is `.unknown`, because a badge drawn before the store answers is shown to somebody who
  has paid. `ProBadge.title(_:isLocked:)` gives a menu or picker item its "(Pro)" suffix.
- `ProUpgradeSheet`: names what was reached for, says what stays free, lists the same
  `ProFeatureEntry` rows as the pane, and offers Unlock, Restore Purchase and Not Now. It
  closes itself when the state turns `.unlocked`.
- `.proUpgradeSheet(item:isUnlocked:onUnlock:content:)`: presents the sheet for a request, and
  calls `onUnlock` with it if Pro is unlocked when the sheet closes.

```swift
@State private var upgrade: UpgradeRequest?

Toggle("Arcade Effects", isOn: arcadeBinding)  // sets `upgrade` when locked
  .proUpgradeSheet(item: $upgrade, isUnlocked: { store.isPro }) { _ in
    arcade = true
  } content: { request in
    ProUpgradeSheet(
      productName: "Pupitre Pro", headline: request.headline, alwaysFree: alwaysFree,
      features: ProFeature.entries, state: store.purchaseState, isWorking: store.isWorking,
      isLoadingProduct: store.isLoadingProduct, errorMessage: store.lastError,
      isPending: store.isPurchasePending, purchase: { Task { await store.purchase() } },
      retry: { store.start() }, restore: { Task { await store.restore() } })
  }
```

With `retry`, a product that did not load draws Try Again instead of a disabled Unavailable,
and is asked for once as the sheet or pane appears; `isLoadingProduct` shows progress in its
place while it asks, and leaves Restore enabled. `isPending` draws the kit's note for a
purchase waiting on Ask to Buy. `ProSettingsPane` takes the same four.

`ProSettingsPane(priceToOwn:)` (1.39.0) is for somebody who has Pro only while a subscription
runs. With a price, the unlocked pane says Pro is included with their subscription (or the app's
`unlockedDetail`) rather than thanking them for a purchase, and offers Buy for that price in place
of Purchased, since buying keeps Pro when the subscription ends. Nil, the default, is the pane as
before. With `ProStore`, pass `priceToOwn: pro.priceToOwn`.

### What's New

`ReleaseNotes` is the app's generated `ChangelogRelease` list plus the record of which versions
were read; `badge` goes on the pane's sidebar row and `WhatsNewSettingsPane(notes:)` draws it.
Call `markSeenIfUnset()` at launch, before anything reads the badge.

An app in more than one language hands over one list per language:

```swift
static let notes = ReleaseNotes(
  localizedReleases: ["en": releasesEN, "fr": releasesFR],
  showsUnreleased: false)
```

It resolves once, to `Bundle.main.preferredLocalizations` (the app's language, never the Mac's),
and each version on its own falls back to `sourceLanguage` when nobody translated it. The source
list decides which versions exist, their order and their dates.

Notes with no sections, such as an App Store listing's paragraph and points, come as a section
named `""`: it draws no badge, and an entry with no `headline` draws its first paragraph as the
point itself rather than as grey detail.

## The Pro store

`SupportKitStore`: the Pro unlock, one non-consumable, what the App Store says about it, and
buying and restoring it. Every StoreKit app in the fleet sells exactly that, so the lifecycle
lives here once.

```swift
import SupportKitStore

let pro = ProStore(.init(
  productID: "io.mgcrea.KVExplorer.pro",
  mode: ScreenshotMode.isActive ? .forced(isPro: true, price: nil) : .live,
  cacheKey: "kv-explorer.pro-unlocked"))
pro.start()   // at launch, and from every view that wants a price
```

It owns the first entitlement read, retries a product that did not load each time `start()`
is called, gives up on a lookup after 30 seconds rather than waiting forever, grants straight
from a verified purchase, and lets neither a read that began before a grant nor one overtaken
by a later read have the last word. `purchaseState` feeds `ProSettingsPane`, `ProUpgradeSheet` and `ProBadge`;
an app with its own paywall reads `isProductUnavailable` and calls `start()` for Try Again.

- `alsoEntitling`: other product ids that grant Pro: a retired non-consumable, which its buyers
  own as they own `productID`, or a subscription that gives Pro while it runs. `ownsPro`
  (1.39.0) tells them apart, from `TransactionInfo.isSubscription`: true for an unrevoked
  purchase that is not a subscription, for `upgradeFromPaid`, and for a forced Pro, so a capture
  never offers Buy; never true while `isPro` is false. `priceToOwn` is `displayPrice` while Pro
  is on but not owned, and nil otherwise. `purchase()` works while Pro is on, and makes it owned.
- `accept(_:)` (1.40.0): a subscription bought in a `SubscriptionStoreView` whose sheet sets
  `onInAppPurchaseCompletion` never reaches `Transaction.updates`, so Pro would open only at the
  next launch. Hand its transaction over, from that action or from a view:

  ```swift
  .currentEntitlementTask(for: subscriptionID) { state in
    if let result = state.transaction ?? nil { await pro.accept(result) }
  }
  ```

  It grants, finishes the transaction, and never locks for want of one: a subscription that
  lapses while the app runs is seen at the next launch.
- `upgradeFromPaid`: buyers of the paid app at or before this version get Pro, in
  production only. It is compared with `AppTransaction.originalAppVersion`, which is the
  marketing version on macOS and the **build number** on iOS.
- `cacheKey`: a cached unlock draws Unlocked from the first frame; StoreKit's answer still
  corrects it. `ownsPro` is cached beside it under `<cacheKey>.owns`; an unlock cached before
  that key existed reads as owned, so a buyer is never offered Pro before StoreKit answers.
- `onChange`: called when `isPro` changes, never for the initial value.
- `resetKey` (1.34.0): offers Reset Purchase where the purchase is not real money, an Xcode
  run or TestFlight, as `AppTransaction` says. `canResetPurchase` tells, and `resetPurchase()`
  puts the copy back on Free under that key until Buy or Restore, across launches, so the gate
  and the purchase can be tried again. A copy signed for production drops a leftover reset.
  Pass `resetPurchase: pro.canResetPurchase ? { pro.resetPurchase() } : nil` to
  `ProSettingsPane`, which draws the button once Pro is unlocked.
- `.forced(isPro:price:)`: screenshots, demo mode, and an app not selling yet. StoreKit is
  never touched.
- A test host with the `.live` client starts nothing and settles locked. A hosted suite that
  drives StoreKit through an `SKTestSession` passes `client: .storeKitTesting`; `SKTestSession`
  does not run under `swift test`, so that suite lives in an app's test target.
- `ProStore.hasEntitlement(_:)`: for App Intents and share extensions, with no store.

The paywall flag, the gate and partial grandfathering stay in the app, built on `isPro`.

## The menu bar panel

The chrome around a `MenuBarExtra` summary — header, footer row, width, scroll cap — once. The
app supplies only the rows in the middle.

```swift
import SupportKitMenuBar

MenuBarExtra {
    MenuBarPanel(
        app: .bastion,
        version: AppInfo.shortVersion,
        onOpenApp: { MainWindowController.show() },
        onShowAbout: { SettingsWindowController.show(.about) },
        footer: MenuBarFooter(
            routes: [
                .logs { MainWindowController.show(.log) },
                .settings { SettingsWindowController.show() },
            ],
            whatsNew: Changelog.hasUnseen
                ? .init(version: AppInfo.version) { SettingsWindowController.show(.whatsNew) }
                : nil
        )
    ) {
        // the app's own rows
    }
} label: { ... }
```

`onShowAbout` is optional: pass nil while an app has no About pane and the version renders as
plain text rather than as a button that goes nowhere.

### The header

Name at the leading edge, version pinned to the trailing edge — armada's arrangement, which is
the one the fleet settled on. Three apps showed a version here and they did not agree: two set
it immediately after the name as a baseline-aligned suffix, one pushed it right. Both sides had
a written reason, but the suffix argument was about a panel too narrow to spend width on, and
the panel is a fixed 320 for everyone now. What settles it is that the two ends of the row are
two destinations — the name opens the app, the version opens About — and a suffix reads as a
footnote to the title rather than as its own target.

### One footer, two idioms

The fleet drew two footers and they looked incompatible — three apps a single row, two a
vertical list. The difference turned out to be that the stacked pair have a **verb** ("Collect
now", "Refresh Now"): work the panel does itself, which is neither the primary nor a route and
cannot be reduced to a glyph nobody has to be taught. Everything else they listed was already a
route. So it is one footer with one optional part:

```
[verbs — stacked, named, only if the app has any]
───────
[Open <App>]  ·······  [route] [route]  [Quit]
[What's new in 1.2.0…  — only just after an update]
```

Two routes is the working ceiling, and it is a measurement rather than a taste: a fourth *text*
button was recorded truncating "Open Cupertino" to "Open Cuperti…" at this width. Glyphs cost a
fraction of that, which is why the row holds two of them and could not hold one more word.

### Sizing

`MenuBarMetrics.default` is 320 / 14 / 12, which is what the fleet converged on without
coordinating. The number and the reasoning that argues for it now live in the same place —
previously these were five sets of inline literals restated in prose more often than in code,
and two comments in one app disagreed about that app's own width.

`bodyCap` is derived from the screen rather than fixed, because a constant tuned on a laptop is
wrong on a studio display in the direction nobody notices until a panel is cut off. It is read
at layout time and is not reactive to a display change; `MenuBarExtra` content is lazy and
rebuilt on every open, so the only window it can be wrong in is a display change *while the
panel is open*.

### Rows in the body

The body is the app's own, but a row that goes somewhere is drawn the same way everywhere:

```swift
MenuBarRow(help: "Show \(session.name) in Armada") {
    MenuBarPanelWindow.dismiss()
    MainWindowRoute.shared.open(session)
} label: {
    Text(session.name)
} accessory: {
    FocusButton(session)  // optional, and a sibling of the row's button, never inside it
}
```

It carries a hover fill, because `pointerStyle(.link)` does not show inside a `MenuBarExtra`
panel and a row with only a press flash reads as dead. `help` is the tooltip and the VoiceOver
hint.

`MenuBarPanelWindow.dismiss()` exists because the panel closes only when the app resigns
active, and opening one of the app's own windows never makes it resign. Call it **before**
opening the window: it finds the panel as the key window that cannot become main, and once the
new window is key there is nothing left for it to find.

## Toolbar caption controls

A toolbar control that names a setting over its value — "Model" above "Parakeet TDT v3" — with a
glyph beside it, opening a popover or a menu.

```swift
import SupportKitToolbar

.toolbar {
    ToolbarCaptionItem(placement: .primaryAction) {
        ToolbarCaptionButton(
            "Model",
            value: engine.current?.displayName,
            placeholder: "Choose a model",
            systemImage: "cube.box",
            isPresented: $isPickerPresented
        ) {
            ModelPicker()
        }
        .help("Choose the model the next transcription uses")
    }
}
```

`ToolbarCaptionMenu` draws the same label over menu items instead of a popover. Reach for the
popover when a row needs more than a name — a summary, a download size, or a slider, which a menu
dismisses on the first drag.

### Why it exists

Five controls in three apps drew this label by hand. Cadence's broke on macOS 27, and the other
four are built the same way. The toolbar there wraps each item in a glass capsule one control row
tall and clips what does not fit, so the value lost its lower half and its last characters. The
binary was built against the 26.5 SDK and drew correctly on 26: the toolbar changed underneath it,
nothing was relinked.

The controls draw their own capsule, and `ToolbarCaptionItem` hides the toolbar's shared
background with `sharedBackgroundVisibility(.hidden)`. That modifier belongs to the toolbar item,
not the view inside it, so no control can apply it to itself. The wrapper is how a call site
cannot forget it — and a call site that forgot would look right on 26 and ship clipped on 27.

### Menus

Contour's toolbar menus hold a single `Text` with a newline in an `AttributedString`, on the
grounds that a toolbar `Menu` flattened a stacked label to its first `Text`. On macOS 27 it is
that workaround that flattens: it draws the caption and an ellipsis. A button-styled menu drawing
its own glass keeps the stacked label whole, and that is what `ToolbarCaptionMenu` is.

### Dimming

A plain button style leaves a custom label bright in an inactive window while the system items
beside it dim. The label steps its text down a level when its window is inactive or the control is
disabled, so it dims with its neighbours.

## Floating chrome

`SupportKitChrome` (1.32.0) is what floats over an app's content: the controls in a canvas's
corners, a tool rail, a strip of options, a transport or a find bar. Liquid Glass throughout, at
one set of sizes (`ChromeMetrics`): a 44-point target on iOS, the pointer's 30 by 28 on the Mac.

```swift
import SupportKitChrome

ChromeCluster {
    ChromeToggle("Freeze the Years", systemImage: "pin", isOn: $freezesHeader)
    ChromeGroup {
        ChromeButton("Recenter", systemImage: "scope") { recentre() }
    }
    ChromeGroup {
        ChromeButton("Zoom Out", systemImage: "minus", shortcut: .init("-")) { zoomOut() }
        ChromeButton(Text("Zoom \(title)"), hint: Text("Returns to 100%"), minWidth: 44) {
            actualSize()
        } label: {
            Text(title).monospacedDigit()
        }
        ChromeButton("Zoom In", systemImage: "plus", shortcut: .init("+")) { zoomIn() }
    }
}
.padding(ChromeMetrics.margin)
```

| Piece | What it is |
|---|---|
| `ChromeButton` | A glyph or a short value in a full press target, its title the accessibility label, its shortcut named in the help, shown in the Large Content Viewer. No glass of its own |
| `ChromeGroup` | Buttons on one capsule of interactive glass; one button alone is a group of one |
| `ChromeToggle` | A view option on its own capsule: on, the glass takes the accent at 40 % and the symbol its fill |
| `ChromeCluster` | Groups and toggles in one corner: one `GlassEffectContainer`, 8 points apart, text capped at `ChromeMetrics.largestText` |
| `chromeBar()` | A strip of controls — sliders, fields, segmented pickers — on a capsule of glass that does not bounce |
| `chromePanel(cornerRadius:)` | A panel or a wide bar on a rounded rectangle of glass (18 by default); padding and margin stay the app's |
| `ChromeRail`, `ChromeRailTile`, `ChromeRailRule` | A column of tools down a canvas's edge. A tile with kinds has a corner mark and takes a long press |
| `ChromeShortcut` | "⌘−", "⇧⌘D": a shortcut as a tooltip names it |

### Shortcuts belong to menu commands

A chrome button names its shortcut in its help and does not bind it. Bound on the button, a
shortcut answers only while the button is on screen, and appears nowhere a person could learn it:
not in the menu bar, not in Help's search. Bind it on a `Commands` item and pass the same
`KeyboardShortcut` to the button for its tooltip.

### Interactive or not

Interactive glass bounces under a press, as a button does, and is for controls: a group of
buttons, a toggle. A bar or a panel holding sliders, fields or text is not interactive, or the
whole surface would answer a drag on its slider.

## Grouped sidebars

Since 1.36.0, Mac apps can use `LibraryRow` for the title, symbol, availability,
count or progress, selection and drop highlight. Pass `targeted` when the app
accepts a drop, including on the selected row if appropriate. `LibraryFooter`
lays out the add button in the list’s bottom inset.

For folder libraries, add each item’s first directory component to a
`LibraryFolderIndex` using the same name comparison as the app’s filter. Pass
its sorted names to `LibraryFolderRows` and keep a `LibraryDisclosureState`
per sidebar. The app supplies each child row and handles file operations.

`SupportKitSidebar` (1.30.0) is what a sidebar of groups with drag and drop shares: a dragged
row lights the whole section it would land in, not the row under the pointer, and the rows draw
their own selection and drop outlines in place of the table's. Each app keeps its group model,
how it builds its sections and what a drop does; these take ids, colours and closures.

```swift
import SupportKitSidebar

struct Sidebar: View {
    @State private var highlight = DropHighlight<GroupSection.Kind>()

    var body: some View {
        List(selection: $selection) {
            ForEach(sections) { section in
                Section {
                    ForEach(section.items) { item in
                        Row(item)
                            .sectionDragSource(in: section.kind) { ItemReference(id: item.id) }
                            .sectionDropTarget(
                                section.kind, accepting: ItemReference.self, tint: section.tint,
                                outline: .row(isFirst: item.id == section.items.first?.id,
                                              isLast: item.id == section.items.last?.id)
                            ) { references in move(references.map(\.id), to: section) }
                    }
                } header: {
                    Header(section)
                        .sectionDropTarget(
                            section.kind, accepting: ItemReference.self, tint: section.tint,
                            outline: .header(isCollapsed: false), isHeader: true
                        ) { references in move(references.map(\.id), to: section) }
                }
            }
        }
        .environment(highlight)
        .background(SidebarTableFeedback())   // macOS
    }
}
```

- **`DropHighlight<ID>`** is shared through the environment, by its `ID` type. A section lights at
  once and goes dark 80 ms late: the Mac sidebar reports a drag leaving a row before it reports it
  entering the next, and a section that went dark in between would blink at every row. The
  section a drag started in never lights, since a drop there changes nothing. The Mac sidebar
  reports no drag session either, so there a drag is over when the mouse button comes up. A list
  dragged onto sidebar rows from elsewhere (Carbone's documents) uses it with row ids and never
  calls `dragBegan`.
- **`InternalDragReference`** is the payload: an id, under the app's own exported type conforming
  to `public.item` only, readable by this process alone. The app still declares the type in its
  Info.plist. Never `public.data`: SwiftUI hands a data type to other apps as a file promise
  whatever its visibility, so a row dropped on a web page uploaded its id as a JSON file
  (Carbone, 2026-12-14). An app moving off `public.data` takes a new identifier too, since its
  older builds keep declaring the old one as data.
- **`sectionDropTarget`** takes any `Transferable`, so a section can accept more than the app's
  own reference: Valise's takes files from the Finder too, through one enum of both.
  **`sectionDropOutline`** is the outline alone, for a target wired some other way.
  **`sidebarSelection`** and **`sidebarDropOutline`** draw a single row's; macOS only.
- **`SidebarTableFeedback`** turns off the table's own selection and drop feedback.
  `SidebarTableFeedback(dropFeedback: .native)` (1.33.0) keeps the drop feedback for a list whose
  rows reorder by drag (`.onMove`): the line showing where a row will land is that feedback.
- **`GroupPalette`** is the ten colour tokens groups store, their colours, their VoiceOver names,
  and a `swatch` for a palette `Picker`, which otherwise draws its images as uncoloured templates.
  **`GroupDetailsSheet`** is New Group and Edit Group over plain values, with an `extra` slot for
  the app's own sections; **`GroupColorGrid`** and **`GroupSymbolGrid`** are its two grids.
- **`ProgressRing`** (1.35.0) is a run's progress where a row's count sits, a ring filling in the
  accent, spinning while the fraction is not known yet. Drawn rather than a circular
  `ProgressView(value:)`, which the Mac greys in a window that is not in front.

## Rating prompts

Wrapping `requestReview` in the two rules that decide *who* gets asked:

```swift
@Environment(\.requestReview) private var requestReview
private let prompt = ReviewPrompt(keyPrefix: "silhouette")

prompt.notePaywallShown()                                   // when the paywall appears
if prompt.recordMilestoneAndShouldAsk() { requestReview() }  // when an export succeeds
```

- **Only after a successful outcome** — not on launch, not on a timer. The user has just got the
  thing they came for.
- **Never in a session where the paywall appeared.** Someone mid-friction asked to rate the app
  writes the review that friction would write. For an app introducing a gate where there was
  none, the *first* review it ever gets should not be that person's.

Asks at most once per app version. Apple throttles `requestReview` to roughly three prompts a
year and may show nothing at all, so nothing here treats "asked" as "reviewed".

## Asking Pro users for feedback

The feedback form sits in the Help menu and in Settings, where only somebody already looking for
it finds it, and the apps collect nothing, so there is no address to write to. `FeedbackPrompt`
asks each Pro user once, in the app, what it should do better:

```swift
let feedback = FeedbackPrompt(keyPrefix: "silhouette")

feedback.recordMilestone(isPro: store.isUnlocked)   // when an export succeeds
if review.recordMilestoneAndShouldAsk() {
  feedback.noteReviewAsked()                         // the rating ask wins this session
  requestReview()
}

// where the card goes, with the app's own chrome (SupportKitUI)
FeedbackPromptCard(app: .silhouette, prompt: feedback, isPro: store.isUnlocked)
  .padding(12)
  .background(.quaternary, in: .rect(cornerRadius: 10))
```

- **Only milestones reached as Pro count**, five by default, so the count starts at the purchase.
  Somebody who bought today is asked once Pro has been useful a few times, not today.
- **Never in a session where the rating ask fired.** The card stays due and shows on the next
  launch.
- **Once, ever.** It is a card the app places, not an alert: it waits until it is answered or
  closed, and then never returns, update or not. There is no "remind me later".

The card is no view at all while the prompt is not pending, so inside a stack put the chrome on
the card and not on a container around it: it then draws nothing and takes no room. In a `List`
section, put it behind `if prompt.isPending && isPro`, the two things it checks itself. Its
button opens the web form with `kind=idea`; nothing is sent from the app. Keep one
`FeedbackPrompt` per app: two instances share what is stored, not the session's rating ask.

## Memory budget

`SupportKitMemory`, for apps that run on-device inference. MLX's defaults let a process
cache up to the GPU's whole working set and allocate past physical memory, so a leak does not
crash the app — it stalls the Mac until it is power-cycled. The budget caps both:

```swift
import SupportKitMemory

let budget = MemoryBudget.forThisMachine   // cache ≤ 2 GB, ceiling 80% of RAM
MLX.Memory.cacheLimit = budget.cache
MLX.Memory.memoryLimit = budget.ceiling
MemoryPressureWatcher.start { _ in MLX.Memory.clearCache() }
```

- **The product depends on nothing, MLX included.** The app hands the numbers over, so no app
  that links the Help menu fetches mlx-swift to get it.
- **Apply it in the test host as well.** Exempting XCTest is how Contour's parallel parity
  tests took a 64 GB Mac down twice in an afternoon. Run model-loading tests one at a time
  instead.
- **On pressure, drop caches, not models.** A resident model evicted under a moment of
  pressure is a ten-second reload on the user's next click.

## Model downloads

`SupportKitModels`, for apps that download machine-learning models on demand. Each model is
one or more files in a Hugging Face repository, pinned to a commit and each checked for size
and SHA-256. The installer stages verified files, compiles a
Core ML package or keeps a weights file or a folder as it is, and moves the result into place:

```swift
import SupportKitModels

let installer = ModelInstaller(locations: .applicationSupport("Pupitre"))
let store = ModelInstallStore(installer: installer, packages: registry.compactMap(\.package))
store.install(package) { result in /* activate it, or drop a loaded copy */ }
store.state(of: package.id)         // .downloading(received:total:), .verifying, .ready(url), …
store.installedURL(of: package.id)  // what to load now, even mid-update
```

- **The registry stays in the app.** Pipeline steps, Pro tiers and which model is active are
  the app's business. It hands the store a `ModelPackage` per downloadable entry.
- **Three forms.** `.coreML(path:)` compiles a package to a `.mlmodelc` folder,
  `.file(path:)` keeps one weights file as it is, and `.folder(path:)` keeps a folder with
  every file under it, for an MLX model made of shards, a config and a tokenizer.
- **A model is fully installed or not there at all.** Every exit path deletes the staging
  folder, and a failed or cancelled update leaves the previous version usable.
- **Use `.folder(path: "")` for files at the repository root.** The installed directory
  contains only the files listed in the manifest.
- **Downloads resume on retry.** The default fetcher uses HTTP range requests. Partial
  files stay in `downloads/` beside staging. The installer checks the full size and
  digest before using them. Uninstalling removes partial files too.
- **Private downloads.** Pass `ModelDownloadPolicy.configuration` to `URLSessionFetcher`
  for an ephemeral session without cookies or a cache. Check the target volume with
  `volumeFreeSpace(at:)` and `insufficientSpace(downloadBytes:available:reclaiming:)`
  to keep 1 GiB free. Only count bytes you will remove before the download.
- **Custom folders on macOS.** Use `ModelFolder` to persist a security-scoped bookmark.
  Pass an existing `pathKey` to preserve a separate path preference. For a live store,
  compare `savedChoice()` with the current choice on `watchVolumes` events and call
  `applyChoice(_:relocate:)` only on changes. It holds the old grant through relocation.
  If the folder becomes unavailable, let the user reconnect or reset it. Give
  `ModelLocations(root:)` a dedicated subdirectory because the installer cleans up
  other files inside each model directory.
- **The models folder is excluded from backups.** Everything in it can be downloaded again.
- **Offline tests.** The network and the Core ML compiler sit behind `FileFetcher` and
  `ModelCompiler`, so the tests serve files from memory.

## Driving a Debug build

`SupportKitDriving` lets an agent click, drag, hover, type and press shortcuts in a Debug
build **without the app coming forward**, so the person at the keyboard keeps their focus.
Driving a Mac app usually means posting events to the login session, which has one cursor
and one frontmost app. Here the agent writes commands to a file and the app delivers them to
its own windows as `NSEvent`s, the way WebDriverAgent drives an iOS Simulator from inside the
device:

```swift
import SupportKitDriving

// At launch, beside AppShotCues.start. Keep it alive for the life of the process.
driving = Driving.startIfRequested()
```

- **Compiled only in DEBUG, and opened only on `-DrivingChannel YES`.** An input channel
  bypasses the Accessibility permission that guards every other way of driving the app, so a
  Release build has no channel at all, not even dead code: its object holds no channel
  symbols. Cupertino's `apple_desktop_launch` with `channel: true` passes the argument; an
  Xcode scheme can pass it too.
- **The channel is `<NSTemporaryDirectory()>/SupportKitDriving/<pid>/`**, inside the app's
  container when it is sandboxed. `commands.jsonl` takes one `DrivingCommand` per line, in
  global top-left points; `events.jsonl` gets `ready` (with the channel's `version`, now 2),
  then an `ack` (what was hit, what has the focus) or an `error` for each `seq`.
- **The commands**, each line with its `seq`; a field with a default may be left out,
  and the default is in parentheses, first where there is a choice:

  | verb | fields |
  | --- | --- |
  | `click` | `x`, `y`, `button` (`left`, the only one), `count` (1) |
  | `drag` | `from`, `to` as `[x, y]`, `durationMs` (300), `button` (`left`, or `other`, the middle one), `modifiers` (none), `paced` (false) |
  | `hover` | `x`, `y`, `durationMs` (600), `from` as `[x, y]` (none) |
  | `scroll` | `x`, `y`, `dx` and `dy` (0), `units` (`line`, or `pixel`) |
  | `type` | `text` |
  | `key` | `key`, `modifiers` (none; `command`, `shift`, `option`, `control`, as a drag takes them) |

  Version 2 added a drag's `button`, `modifiers` and `paced`, a hover's `from` and a scroll's
  `units`. A version 1 app ignores them and does what it did, so send them only to 2.
- **Pointer events carry their movement.** A drag step's `deltaX`/`deltaY` is its movement
  from the step before, in whole points, y down as AppKit's are, and they add up to the whole
  drag; a hover's moves the same along its path from `from`; a down, an up and a click carry
  none. A canvas, a map or a 3D view moves by them, and `NSEvent.mouseEvent(with:…)` leaves
  them at 0, so they are set on each event's `CGEvent` and the event made again from it, which
  keeps its window and its timestamp (measured). Its point in the window it does not always
  keep (macOS 26 moved it, probably where the window server had not yet placed the window), so
  an event that comes back elsewhere has its point set back, and is checked. Only an event
  with something to add (a delta, the middle button) is made again: a click, a left drag's
  down and up, and a hover with no `from` are made as before. When the point cannot be set
  back the event goes without its delta and middle button, and the ack's `note` says how many
  did.
- **A drag is queued, or paced.** By default its steps and its up are queued before its down,
  so a control that tracks the mouse inside its down (a slider) takes them there, and the drag
  takes no time. `paced` sends step `k` of `n` at `k` × `durationMs` / `n`, each once the app
  has taken the one before, for a view that animates or throttles between events; a control
  tracking the mouse takes those too. The steps go on the main run loop's timers, in its
  common modes, so a drag also completes inside a modal run from a main-queue block. Patience
  is a second per drag: once the app has not taken an event a second after it was sent, the
  next goes, and every one after it at its own time without waiting, so a drag ends within
  `durationMs` plus a second; the ack's `note` says how many went before the one before was
  taken. The channel does not wait for one command to finish before it performs the next, so
  a caller waits for a paced drag's ack for up to `durationMs` plus that second before it
  sends anything else.
- **A scroll reaches the view under its point**, in `line` units as a mouse's wheel or
  `pixel`, a trackpad's precise scroll (`hasPreciseScrollingDeltas`, `scrollingDeltaY` in
  points). It is made by CoreGraphics and its deltas copied onto a mouse event made for the
  window: one made at a screen point found no window, and was hit-tested at the screen point.
- **The app hit-tests its own windows**, so a window covered by another app's still takes the
  click, and the app never becomes active.
- **Shortcuts are matched against the main menu** and the item's action sent where AppKit
  would send it if the window were key: up the responder chain from the window's first
  responder to the first that implements it, then the window's delegate, the app and its
  delegate. With a text field focused, Cmd-Z's `undo:` goes past the field editor to the
  window. An inactive app has no key window, and a key equivalent posted from outside is
  ignored.
- **A command that raises answers an `error`** naming the exception and its reason, and the
  channel goes on. Through 1.25.0 the exception went on up out of the channel's poll and the
  channel answered nothing more.
- **What reads the key window stays as an inactive app has it.** SwiftUI's `.commands` and
  `focusedSceneValue` read the key window, so an item they enable (Maquette's View ▸ Show
  Bodies) stays disabled through the channel and its shortcut does nothing; the main menu is
  not revalidated either, so its titles (Edit ▸ Undo's action name) are stale. `makeKey()`
  does not help: while the app is inactive it leaves the app with no key window (measured, in
  a background SwiftUI app and an accessory one), and the channel never activates the app. A
  shortcut's own item is validated against its target before it runs, which retitles it, and
  the ack names that title.
- **Measured, and not yet measured.** Keys, clicks on AppKit and SwiftUI buttons, click to
  focus and Select All were measured with Cupertino's `make channel-check`. The deltas, the
  middle button, the modifiers, the pacing (against a view, against a control tracking the
  mouse in its down, and inside a loop run from a main-queue block), a hover's moves and line
  and pixel scrolls reaching an `NSView` were measured in the package's tests, in a window off
  every display, on macOS 27; CI runs them on macOS 26. Whether a hover fires a tracking area
  or SwiftUI's `onContinuousHover`, scrolls in SwiftUI or a real app, and WebKit content were
  not.
  A right-click and a right-button drag are refused: the menu a right-press opens is a window
  of its own, drawn over the person's work, and nothing sent through the channel can close it.
- **A shortcut the app disabled stays disabled.** In a menu that does not enable its items
  automatically, as SwiftUI command menus do not, the item's `isEnabled` decides. Otherwise the
  target is asked, as AppKit would ask it from the key window.
- **A SwiftUI menu `Toggle` changes once by its shortcut.** Sent again, the shortcut writes the
  same value, because the menu item is not brought up to date in an app that is never active
  (Chevalet, 2026-12-28). Pressing the item through Accessibility toggles it both ways.
- **macOS only.** On iOS, `startIfRequested()` returns nil.

### A driven copy beside the person's

A driven copy is usually a Debug build launched beside the person's own copy, by `path` with
`channel: true`. The two share the bundle id, so they share the container, the preferences and
the saved window state: the driven copy would reopen the person's windows and save its own over
them. `DrivenLaunch` keeps that apart, and does nothing unless the launch asked for the channel:

```swift
// The App's init, before AppKit restores anything:
DrivenLaunch.prepare()          // registers ApplePersistenceIgnoreState, for this process only

// applicationWillFinishLaunching:
DrivenLaunch.keepWindowsFromSaving()   // every window: its saved state, and its frame
```

#### Its preferences

`UserDefaults.standard` is shared too, so whatever a driven copy writes there (a setting a check
flips, a pane Settings opened on, a prompt's counter, the Pro cache) lands live in the copy the
person is using. `SupportDefaults.store` (in `SupportKit`, 1.31.0) is `.standard` in every launch
but a driven one, which gets a suite of its own, `<bundle id>.driven`. It starts empty, so a
driven copy reads the registered defaults rather than the person's values.

Every type in the kit that keeps something in the defaults (`ReviewPrompt`, `FeedbackPrompt`,
`SettingsSelection` and the scaffold's stored pane, `LoginItem`, `ProStore`, `ReleaseNotes`)
takes it unless handed another, so bumping the kit is enough for those. An app routes its own:

```swift
// Each scene (1.41.0): its views' @AppStorage reads the store.
WindowGroup { ContentView() }.supportDefaults()

// Or a scene's root view, unless it is that of a WindowGroup with no id: the Mac saves such a
// window's frame under the root view's type, which the modifier changes, so everyone's window
// would lose its place at the update.
ContentView().supportDefaults()

// Where the environment does not reach, name it.
@AppStorage("app.flag", store: SupportDefaults.store) var flag = false   // on the App, in a Commands
SupportDefaults.store.set(value, forKey: "app.key")                       // instead of .standard
```

Three places sit outside a scene root's environment and need `store:` spelled out: an
`@AppStorage` on the `App` itself, one in a `Commands`, and a view hosted from AppKit
(`NSHostingView`, `NSHostingController`). The argument and registration domains are shared by
every `UserDefaults`, so the suite still sees launch arguments and values registered on
`.standard`; a read of `UserDefaults.argumentDomain` itself stays on `.standard`.

AppKit writes to `.standard` on its own too. `keepWindowsFromSaving()` covers the frames of
windows and split views and the items of a customised toolbar (1.41.0): a driven copy opens
where the person's would, with the toolbar's default items, and saves none of it.
`frameAutosaveName` is therefore empty in a driven copy, so nothing may find a window by it.

`SupportClipboard.copy`, which About's Copy uses, writes a pasteboard named `<bundle id>.driven`
instead of the person's clipboard (1.41.0); an app that names `NSPasteboard.general` itself
still writes theirs.

What stays shared is the Open panel's last folder, text substitutions, and a table's columns
when the app gives it an autosave name.

#### The rest

Everything else a driven copy must keep apart (its documents, its database, a server's port) is
the app's, and `DrivenLaunch.isRequestedAtLaunch` is what it asks. Cupertino's launch passes no
other argument, so an app cannot be told to isolate itself: it has to decide from that flag.

## Hosted tests off the screen

`SupportKitTestHost` keeps an app's hosted test run (`xcodebuild test` with the app as
`TEST_HOST`) off the screen of the person working at the Mac. Left alone, the test host is a
regular app: it opens its window over their work at launch, and every window a test orders
front is drawn there too, for the whole run.

```swift
import SupportKitTestHost

// In the App's init, or the app delegate's applicationWillFinishLaunching:
TestHost.stayInBackground()
// On the scene that opens at launch:
.defaultLaunchBehavior(TestHost.launchBehavior)
```

In the tests, a window is a `HostedWindow` rather than an `NSWindow`, and a document is shown
with `HostedWindow.show(document)` or `HostedWindow.openUntitled()` rather than `showWindows()`
or `openUntitledDocumentAndDisplay(true)`.

- **Only a Debug build, only under a test host.** `XCTestConfigurationFilePath` is how it
  knows. A Release build keeps an empty `stayInBackground()` and `.automatic`, and
  `HostedWindow` is not compiled at all, so a test target built in Release (a benchmark run)
  needs a stand-in of its own.
- **An accessory app**: no Dock icon, and never made active, so the person's keystrokes stay
  where they were.
- **Nothing at launch.** SwiftUI's own app delegate answers `applicationShouldOpenUntitledFile`
  without asking the app's, so the scene's launch behaviour is where a document app's untitled
  document or Open panel is stopped.
- **Every window off every display.** A `HostedWindow` starts past the top right of all of them
  and refuses AppKit's constraint back. Any other top-level window the app has is moved there
  from inside the move that put it on a screen. AppKit keeps 40 points of its own titled
  windows (a document's) on a display, so those go as far as they will and are made
  transparent, letting clicks through. Sheets and popovers, centred on their window, go with
  it; a window made transparent where it stood still showed its sheets sliding in.
- **Events go to the window, not the screen.** A `CGEvent` made at a screen point finds no
  window off screen, and its `locationInWindow` is then the screen point. Make the event with
  `NSEvent.mouseEvent(…windowNumber:…)` and set what it cannot take on its `cgEvent`.
- **Measured** on Maquette, 2026-11-11: a watcher logging every activation and every window
  the test host owned on a display saw none in two full runs of 289 tests, against an Open
  panel at launch and 36 windows in a run with only the accessory policy.
- **macOS only.** On iOS the module is empty.

## Styling

The fleet is Liquid Glass throughout (2026-12-11). What floats over an app's content — a canvas's
controls, a transport, a find bar, a rail — is drawn with `SupportKitChrome`, so that every app's
look and answer alike; see [Floating chrome](#floating-chrome). The toolbar caption controls draw
their own glass for a reason of their own: it is the capsule the toolbar would have drawn, replaced
because the toolbar's clips a two-line label on macOS 27.

`FeedbackLink` and `IssueTrackerLink` render a bare `Label`, because they go inside a sheet or a
pane the app already draws, as a row among its own. Floating over content, wrap one as any other
control:

```swift
FeedbackLink(app: .silhouette)
    .buttonStyle(.plain)
    .chromeBar()
```

There is no shared `HelpView`. Apps have bespoke help sheets worth keeping.

Nothing here reads Reduce Transparency or Increase Contrast, and no app should offer a setting of
its own for either: `glassEffect` follows both, turning nearly opaque and gaining an edge, as the
system's own bars do. What would defeat them is translucency the system cannot see — a material
with a hand-drawn stroke and shadow, a colour at a fraction of its opacity used as a background —
which is why the chrome draws only `glassEffect`. Check each new piece in Xcode's Environment
Overrides with both on.

## Localization

The package ships its own strings in English, French, German, Italian and Spanish, one String
Catalog per UI target.
Which language shows follows **the app's** language, not the Mac's: an English-only app on a
French Mac stays English throughout, and an app translated into one of those languages gets the
package's rows in it beside its own screens. An app that ships a language the package lacks shows
the package's rows in English inside its translated window.

Two kinds of text, two catalogs:

- **What the package names** — "Send Feedback…", "Version", "Quit" — lives in the package's
  catalog and is looked up with `bundle: .module`. The app has nothing to add.
- **What the app names** — pane titles, `intro:`, `debugNotice:`, a menu bar verb — is a
  `LocalizedStringKey`, resolved in the app's catalog like any other string the app writes.

Every lookup goes through `localized(_:)` rather than a bare `Text("…")`, because a literal inside
a package resolves against `Bundle.main` and silently draws English. That hides the literal from
Xcode's extractor, so `SupportKitLocalizationTests` does the extractor's job: every call site has
an entry, every entry has a call site, every shipped language is complete, no literal reaches
SwiftUI unwrapped,
and no entry generates a Swift symbol. That last one is not tidiness — Xcode 26 turns "Send
Feedback" and "Send Feedback…" into the same symbol, which breaks the build of every app linking
the module while `swift build` stays green.

Adding a string means adding its French, German, Italian and Spanish in the same commit
(`CatalogScanner.shippedLanguages`).

## Requirements

macOS 26+ / iOS 26+, Swift 6.4 (Xcode 27): the manifest's tools version is 6.4, so Xcode 26 cannot
resolve the package. The floor follows the consuming apps, every one of which is on 26.
It was macOS 15 / iOS 17 until 1.6.0, on the reasoning that nothing here needed more — which
stopped being true when `SupportKitMenuBar` arrived and leaned on the macOS 26 glass button
styles.

## Notes for anyone reading the source

Three traps are handled, each of which fails by returning a plausible **wrong answer** rather
than an error:

- **`hw.model` is the wrong sysctl on iOS.** It gives a board id like `D74AP`; `hw.machine`
  gives `iPhone17,1`. The key is compile-switched.
- **The Simulator reports the host Mac.** `SIMULATOR_MODEL_IDENTIFIER` wins when set.
- **`mailto:` is not an HTTP query.** `+` is a literal plus, not a space, and line breaks must be
  CRLF. Reusing a GitHub issue URL's query string in a mail draft produces a subject reading
  `[silhouette]+`. Everything is built through `URLComponents`, which encodes a space as `%20`.

## License

MIT — see [LICENSE](./LICENSE).
