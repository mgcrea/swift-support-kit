#if os(macOS)
  import SwiftUI

  /// Pinned by the caller so an app can add content above the button.
  public struct LibraryFooter<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
      self.content = content()
    }

    public var body: some View {
      HStack {
        content.labelStyle(.iconOnly).buttonStyle(.borderless)
        Spacer()
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
    }
  }

  /// Apps determine availability outside the view, without touching bookmarks during layout.
  public enum LibraryAvailability {
    case unopened, missing, missingOutput, localOnly

    fileprivate var identifier: String {
      switch self {
      case .unopened: "sidebar.notOpened"
      case .missing, .missingOutput: "sidebar.folderNotFound"
      case .localOnly: "sidebar.thisMacOnly"
      }
    }

    @MainActor @ViewBuilder fileprivate var label: some View {
      switch self {
      case .unopened:
        HStack(spacing: 3) {
          Image(systemName: "icloud")
          Text(localized("Not opened on this Mac"))
        }
      case .missing: Text(localized("Folder not found"))
      case .missingOutput: Text(localized("Output folder not found"))
      case .localOnly:
        HStack(spacing: 3) {
          Image(systemName: "icloud.slash")
          Text(localized("On this Mac only"))
        }
      }
    }
  }

  public enum LibraryRowAccessory {
    case none
    case count(Int)
    case progress(Double?, help: String? = nil)
  }

  /// A library label and its feedback. The list owns tags, menus and drop actions.
  public struct LibraryRow: View {
    private let title: String
    private let symbol: String
    private let tint: Color
    private let caption: Text?
    private let availability: LibraryAvailability?
    private let dropTint: Color
    private let accessory: LibraryRowAccessory
    private let selected: Bool
    private let targeted: Bool
    private let overhang: CGFloat

    public init(
      title: String, symbol: String, tint: Color, caption: Text? = nil,
      availability: LibraryAvailability? = nil, dropTint: Color? = nil,
      accessory: LibraryRowAccessory = .none, selected: Bool, targeted: Bool = false,
      disclosure: Bool = false
    ) {
      self.title = title
      self.symbol = symbol
      self.tint = tint
      self.caption = caption
      self.availability = availability
      self.dropTint = dropTint ?? tint
      self.accessory = accessory
      self.selected = selected
      self.targeted = targeted
      overhang = disclosure ? 16 : 6
    }

    public var body: some View {
      Label {
        VStack(alignment: .leading, spacing: 1) {
          Text(title).lineLimit(1).truncationMode(.middle)
          if let availability {
            availability.label
              .font(.caption).foregroundStyle(.secondary)
              .accessibilityElement(children: .combine)
              .accessibilityIdentifier(availability.identifier)
          } else if let caption {
            caption.font(.caption).foregroundStyle(.secondary)
          }
        }
      } icon: {
        Image(systemName: symbol).foregroundStyle(tint)
      }
      .libraryAccessory(accessory)
      .sidebarSelection(selected, leadingOverhang: overhang)
      .sidebarDropOutline(isLit: targeted, tint: dropTint, leadingOverhang: overhang)
    }
  }

  extension View {
    @ViewBuilder public func libraryAccessory(_ accessory: LibraryRowAccessory) -> some View {
      switch accessory {
      case .none: self
      case .count(let count): badge(count)
      case .progress(let fraction, let help):
        HStack(spacing: 4) {
          self
          Spacer(minLength: 0)
          let ring = ProgressRing(fraction: fraction, size: 13)
            .accessibilityIdentifier("sidebar.progress")
          if let help { ring.help(help) } else { ring }
        }
      }
    }
  }

  @MainActor @Observable public final class LibraryDisclosureState {
    private var open: Set<UUID> = []
    fileprivate var showingAll: Set<UUID> = []

    public init() {}

    public func expanded(_ id: UUID) -> Binding<Bool> {
      Binding(
        get: { self.open.contains(id) },
        set: { value in
          if value { self.open.insert(id) } else { self.open.remove(id) }
        })
    }
  }

  public struct LibraryFolderRows<Row: View>: View {
    private let id: UUID
    private let names: [String]
    private let state: LibraryDisclosureState
    private let row: (String) -> Row

    public init(
      id: UUID, names: [String], state: LibraryDisclosureState,
      @ViewBuilder row: @escaping (String) -> Row
    ) {
      self.id = id
      self.names = names
      self.state = state
      self.row = row
    }

    public var body: some View {
      let limited = names.count > 12 && !state.showingAll.contains(id)
      ForEach(limited ? Array(names.prefix(12)) : names, id: \.self, content: row)
      if limited {
        Button(localized("More…")) { state.showingAll.insert(id) }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("sidebar.moreFolders")
      }
    }
  }
#endif
