import SwiftUI

enum SecondBarFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case hidden = "Hidden"
    case visible = "Visible"
    case system = "System"

    var id: String { rawValue }
}

enum SelectionSource {
    case keyboard
    case hover
}

/// Shared keyboard & interaction state owned by `SecondBarPanel`.
@MainActor
final class SecondBarState: ObservableObject {
    @Published var items: [MenuBarItem] = []
    @Published var images: [CGWindowID: NSImage] = [:]
    @Published var stripBackedIDs: Set<CGWindowID> = []
    @Published var query: String = ""
    @Published var filter: SecondBarFilter = .all
    @Published var selectedIndex: Int = 0
    @Published var hoveredID: CGWindowID?
    @Published var showLabels: Bool = Preferences.shared.showSecondBarLabels
    @Published var screenOptions: [String] = []
    @Published var selectedScreenIndex: Int = 0
    @Published var isLoading: Bool = false
    @Published var hasScreenRecording: Bool = ScreenRecordingPermission.isGranted
    @Published var notchClearance: NotchClearance = .noNotch
    /// Only keyboard moves may scroll the grid; scrolling under the pointer
    /// changes the hovered tile and makes the grid jitter.
    var lastSelectionSource: SelectionSource = .keyboard

    let gridColumns = 6

    var filteredItems: [MenuBarItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { item in
            switch filter {
            case .all:
                break
            case .hidden:
                if !item.isHiddenOrNotched { return false }
            case .visible:
                if item.isHiddenOrNotched { return false }
            case .system:
                if !item.isSystemItem { return false }
            }
            if trimmed.isEmpty { return true }
            return item.searchText.contains(trimmed)
        }
    }

    var hiddenCount: Int {
        items.filter(\.isHiddenOrNotched).count
    }

    /// Items strictly collapsed off-screen (excludes `.notched` so the header
    /// doesn't double-count notched items under both "hidden" and "notch").
    var collapsedHiddenCount: Int {
        items.filter { $0.badgePlacement == .hidden }.count
    }

    var notchedCount: Int {
        items.filter { $0.badgePlacement == .notched }.count
    }

    var activeItem: MenuBarItem? {
        let list = filteredItems
        if let hoveredID, let hovered = list.first(where: { $0.id == hoveredID }) {
            return hovered
        }
        guard !list.isEmpty else { return nil }
        let clamped = min(max(0, selectedIndex), list.count - 1)
        return list[clamped]
    }

    func clampSelection() {
        let count = filteredItems.count
        if count == 0 {
            selectedIndex = 0
        } else if selectedIndex >= count {
            selectedIndex = count - 1
        }
    }

    func moveSelection(dx: Int, dy: Int) {
        let list = filteredItems
        guard !list.isEmpty else { return }
        hoveredID = nil
        lastSelectionSource = .keyboard
        let delta = dx + dy * gridColumns
        let next = min(max(0, selectedIndex + delta), list.count - 1)
        selectedIndex = next
    }
}

/// Floating frosted-glass Second Bar panel content (dark slate contrast tuned
/// for both light and dark macOS wallpapers).
struct SecondBarView: View {
    @ObservedObject var state: SecondBarState
    let onTap: (MenuBarItem) -> Void
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void
    let onRescueChevron: () -> Void
    let onSelectScreen: (Int) -> Void
    let onClose: () -> Void
    let onHoverChange: (Bool) -> Void

    @FocusState private var searchFocused: Bool

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 84, maximum: 112), spacing: 8), count: state.gridColumns)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.11))
            searchAndFilters
            if !state.hasScreenRecording {
                permissionBanner
            }
            contentArea
            Divider().overlay(Color.white.opacity(0.11))
            footerBar
        }
        .frame(width: 690)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.11, green: 0.12, blue: 0.16).opacity(0.86),
                    Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.90)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .onHover { onHoverChange($0) }
        .onChange(of: state.query) { _, _ in
            state.selectedIndex = 0
        }
        .onChange(of: state.filter) { _, _ in
            state.selectedIndex = 0
        }
        .onAppear {
            state.clampSelection()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5))

            Text("Second Bar")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()

            HStack(spacing: 5) {
                countPill("\(state.items.count) icons", fg: .white.opacity(0.90), bg: .white.opacity(0.13))
                if state.collapsedHiddenCount > 0 {
                    countPill("\(state.collapsedHiddenCount) hidden", fg: Color(red: 0.45, green: 0.88, blue: 1.0), bg: Color.cyan.opacity(0.22))
                }
                if state.notchedCount > 0 {
                    countPill("\(state.notchedCount) notch", fg: Color(red: 1.0, green: 0.72, blue: 0.30), bg: Color.orange.opacity(0.24))
                }
            }
            .fixedSize()

            Spacer(minLength: 8)

            if state.screenOptions.count > 1 {
                Picker("Display", selection: Binding(
                    get: { state.selectedScreenIndex },
                    set: { onSelectScreen($0) }
                )) {
                    ForEach(state.screenOptions.indices, id: \.self) { idx in
                        Text(state.screenOptions[idx]).tag(idx)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 158)
                .controlSize(.small)
                .accessibilityLabel("Target display")
            }

            HStack(spacing: 2) {
                if case .clipped = state.notchClearance {
                    Button(action: onRescueChevron) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.right.to.line")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("Rescue Chevron")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.35))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.orange.opacity(0.22)))
                    }
                    .buttonStyle(.plain)
                    .help("Move SystemBar's chevron right of the notch")
                    .padding(.trailing, 4)
                }

                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(HeaderIconButtonStyle())
                .help("Rescan menu bar icons")
                .accessibilityLabel("Refresh icons")

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(HeaderIconButtonStyle())
                .help("Open SystemBar Settings")
                .accessibilityLabel("Open Settings")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(HeaderIconButtonStyle())
                .help("Close (Esc)")
                .accessibilityLabel("Close Second Bar")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func countPill(_ text: String, fg: Color, bg: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(bg))
            .lineLimit(1)
    }

    private var searchAndFilters: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))

                TextField(
                    "",
                    text: $state.query,
                    prompt: Text("Search apps or icons…")
                        .foregroundStyle(Color.white.opacity(0.55))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(.white)
                .focused($searchFocused)
                .accessibilityLabel("Search menu bar icons")

                if !state.query.isEmpty {
                    Button {
                        state.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.11))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.white.opacity(searchFocused ? 0.45 : 0.16), lineWidth: 1)
                    )
            )

            HStack(spacing: 5) {
                ForEach(SecondBarFilter.allCases) { f in
                    let isSelected = state.filter == f
                    Button {
                        state.filter = f
                    } label: {
                        Text(f.rawValue)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color(red: 0.08, green: 0.09, blue: 0.12) : .white.opacity(0.88))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule().fill(isSelected ? Color.white.opacity(0.95) : Color.white.opacity(0.10))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Filter \(f.rawValue)")
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    /// macOS 26 withholds live pixels and Control Center window names without Screen Recording.
    private var permissionNotice: String {
        if #available(macOS 26, *) {
            return "Grant Screen Recording for live icon captures and Apple system-item names on macOS 26."
        }
        return "Screen Recording is off — showing app icons instead of live menu bar captures."
    }

    private var permissionBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 12))
            Text(permissionNotice)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Enable…") {
                ScreenRecordingPermission.request()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.18))
    }

    @ViewBuilder
    private var contentArea: some View {
        let filtered = state.filteredItems
        if filtered.isEmpty {
            VStack(spacing: 6) {
                if state.isLoading {
                    ProgressView().controlSize(.small).tint(.white)
                    Text("Scanning menu bar icons…")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.45))
                    Text(state.items.isEmpty ? "No menu bar items found" : "No icons match \"\(state.query)\"")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                    if !state.query.isEmpty || state.filter != .all {
                        Button("Clear Filters") {
                            state.query = ""
                            state.filter = .all
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 120)
        } else {
            let rowCount = max(1, (filtered.count + state.gridColumns - 1) / state.gridColumns)
            let tileHeight: CGFloat = state.showLabels ? 68 : 48
            let naturalHeight = CGFloat(rowCount) * tileHeight + CGFloat(max(0, rowCount - 1)) * 8 + 24

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: naturalHeight > 316) {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, item in
                            SecondBarItemTile(
                                item: item,
                                capturedImage: state.images[item.id],
                                isStripBacked: state.stripBackedIDs.contains(item.id),
                                showLabel: state.showLabels,
                                isSelected: state.hoveredID == nil && state.selectedIndex == index,
                                isHovered: state.hoveredID == item.id,
                                onTap: { onTap(item) },
                                onHover: { hovering in
                                    if hovering {
                                        state.lastSelectionSource = .hover
                                        state.hoveredID = item.id
                                        state.selectedIndex = index
                                    } else if state.hoveredID == item.id {
                                        state.hoveredID = nil
                                    }
                                }
                            )
                            .id(item.id)
                        }
                    }
                    .padding(12)
                }
                .frame(height: min(max(naturalHeight, 92), 316))
                .onChange(of: state.selectedIndex) { _, newIndex in
                    guard state.lastSelectionSource == .keyboard else { return }
                    let current = state.filteredItems
                    if current.indices.contains(newIndex) {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(current[newIndex].id, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            if let active = state.activeItem {
                Circle()
                    .fill(badgeColor(for: active))
                    .frame(width: 7, height: 7)
                Text(active.displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(active.badgePlacement.label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(badgeColor(for: active))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(badgeColor(for: active).opacity(0.22)))
                if let bundle = active.bundleIdentifier {
                    Text(bundle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if active.currentPlacement == .notched, let ext = NSScreen.screens.dropFirst().first(where: { MenuBarScanner.notchGap(for: $0) == nil }) {
                    Text("· opens via \(ext.localizedName)")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                } else if active.currentPlacement == .notched && MenuBarActivator.hasAccessibility {
                    Text("· opens via Accessibility")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                if state.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white.opacity(0.7))
                        .padding(.leading, 4)
                }
            } else {
                Text(state.notchClearance.isWarning ? "Tip: \(state.notchClearance.title)" : "Click any icon to open it")
                    .font(.system(size: 11))
                    .foregroundStyle(state.notchClearance.isWarning ? .orange : .white.opacity(0.68))
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                keycap("↑↓←→")
                keycap("↩")
                keycap("Esc")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func badgeColor(for item: MenuBarItem) -> Color {
        switch item.badgePlacement {
        case .notched: return Color(red: 1.0, green: 0.72, blue: 0.30)
        case .hidden: return Color(red: 0.45, green: 0.88, blue: 1.0)
        case .visible: return item.isSystemItem ? Color.white.opacity(0.72) : Color(red: 0.42, green: 0.90, blue: 0.56)
        }
    }

    private func keycap(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white.opacity(0.82))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                    )
            )
    }
}

private struct SecondBarItemTile: View {
    let item: MenuBarItem
    let capturedImage: NSImage?
    let isStripBacked: Bool
    let showLabel: Bool
    let isSelected: Bool
    let isHovered: Bool
    let onTap: () -> Void
    let onHover: (Bool) -> Void

    private var highlighted: Bool { isSelected || isHovered }

    private var statusColor: Color? {
        switch item.badgePlacement {
        case .notched: return Color(red: 1.0, green: 0.72, blue: 0.30)
        case .hidden: return Color(red: 0.45, green: 0.88, blue: 1.0)
        case .visible: return nil
        }
    }

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 5) {
                    ZStack {
                        if let capturedImage {
                            if isStripBacked {
                                // Hug rounded clip & border directly around the
                                // aspect-fitted icon pill (no hollow outer box!).
                                Image(nsImage: capturedImage)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(height: 22)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5)
                                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
                                    )
                                    .frame(maxWidth: 86)
                            } else {
                                Image(nsImage: capturedImage)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: 82, maxHeight: 24)
                            }
                        } else if let fallback = item.fallbackAppIcon {
                            Image(nsImage: fallback)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 24, height: 24)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        } else {
                            Image(systemName: item.fallbackSystemSymbol)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.white.opacity(0.88))
                                .frame(width: 24, height: 24)
                        }
                    }
                    .frame(height: 28)

                    if showLabel {
                        Text(item.displayName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(highlighted ? 1.0 : 0.88))
                            .lineLimit(1)
                            .minimumScaleFactor(0.84)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 6)
                .padding(.vertical, 8)

                if let statusColor {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6.5, height: 6.5)
                        .padding(5)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(highlighted ? Color.white.opacity(0.18) : Color.white.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(
                                isSelected ? Color(red: 0.25, green: 0.62, blue: 1.0) : Color.white.opacity(highlighted ? 0.30 : 0.10),
                                lineWidth: isSelected ? 1.6 : 0.8
                            )
                    )
            )
            .scaleEffect(isHovered ? 1.03 : 1.0)
            .animation(.easeOut(duration: 0.12), value: highlighted)
        }
        .buttonStyle(.plain)
        .help("\(item.displayName) (\(item.badgePlacement.label))")
        .accessibilityLabel("\(item.displayName), \(item.badgePlacement.label)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover(perform: onHover)
    }
}

private struct HeaderIconButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white.opacity(configuration.isPressed ? 1.0 : (hovering ? 1.0 : 0.82)))
            .frame(width: 24, height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.25 : (hovering ? 0.14 : 0.0)))
            )
            .onHover { hovering = $0 }
    }
}
