import AppKit
import SwiftUI

@MainActor
struct SettingsActions {
    let openSecondBar: (NSScreen?) -> Void
    let revealDivider: () -> Void
    let resetChevronPosition: () -> Void
    let openOnboarding: (NSScreen?) -> Void
    let currentHotkeyStatus: () -> HotkeyStatus
    let currentNotchClearance: () -> NotchClearance
    let refreshDiagnostics: () -> Void
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var startCollapsed: Bool {
        didSet { Preferences.shared.startCollapsed = startCollapsed }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            guard !suppressLoginWrite else { return }
            LaunchAtLogin.set(launchAtLogin)
            refreshLaunchStatus()
        }
    }
    @Published var hotkeyEnabled: Bool {
        didSet {
            Preferences.shared.hotkeyEnabled = hotkeyEnabled
            NotificationCenter.default.post(name: .systemBarPreferencesChanged, object: nil)
        }
    }
    @Published var autoRehideSeconds: Double {
        didSet {
            Preferences.shared.autoRehideSeconds = Int(autoRehideSeconds)
            NotificationCenter.default.post(name: .systemBarPreferencesChanged, object: nil)
        }
    }
    @Published var primaryClickAction: PrimaryClickAction {
        didSet { Preferences.shared.primaryClickAction = primaryClickAction }
    }
    @Published var showSecondBarLabels: Bool {
        didSet {
            Preferences.shared.showSecondBarLabels = showSecondBarLabels
            NotificationCenter.default.post(name: .systemBarPreferencesChanged, object: nil)
        }
    }
    @Published var showSystemItemsInSecondBar: Bool {
        didSet {
            Preferences.shared.showSystemItemsInSecondBar = showSystemItemsInSecondBar
            NotificationCenter.default.post(name: .systemBarPreferencesChanged, object: nil)
        }
    }
    @Published var suppressExternalDisplayHint: Bool {
        didSet { Preferences.shared.suppressExternalDisplayHint = suppressExternalDisplayHint }
    }
    @Published var autoRescueFromNotch: Bool {
        didSet {
            Preferences.shared.autoRescueFromNotch = autoRescueFromNotch
            if autoRescueFromNotch { actions.refreshDiagnostics() }
        }
    }

    @Published var hasAccessibility: Bool = false
    @Published var hasScreenRecording: Bool = false
    @Published var launchStatusText: String = ""
    @Published var launchNeedsApproval: Bool = false
    @Published var hotkeyStatus: HotkeyStatus = .disabled
    @Published var notchClearance: NotchClearance = .unknown

    private var suppressLoginWrite = false
    private let actions: SettingsActions
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init(actions: SettingsActions) {
        self.actions = actions
        startCollapsed = Preferences.shared.startCollapsed
        launchAtLogin = LaunchAtLogin.isEnabled
        hotkeyEnabled = Preferences.shared.hotkeyEnabled
        autoRehideSeconds = Double(Preferences.shared.autoRehideSeconds)
        primaryClickAction = Preferences.shared.primaryClickAction
        showSecondBarLabels = Preferences.shared.showSecondBarLabels
        showSystemItemsInSecondBar = Preferences.shared.showSystemItemsInSecondBar
        suppressExternalDisplayHint = Preferences.shared.suppressExternalDisplayHint
        autoRescueFromNotch = Preferences.shared.autoRescueFromNotch

        refresh()

        let activeObs = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        let diagObs = NotificationCenter.default.addObserver(
            forName: .systemBarDiagnosticsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDiagnosticsOnly() }
        }
        observers = [activeObs, diagObs]
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func refresh() {
        actions.refreshDiagnostics()
        hasAccessibility = MenuBarActivator.hasAccessibility
        hasScreenRecording = ScreenRecordingPermission.isGranted
        hotkeyStatus = actions.currentHotkeyStatus()
        notchClearance = actions.currentNotchClearance()
        refreshLaunchStatus()
    }

    func refreshDiagnosticsOnly() {
        hotkeyStatus = actions.currentHotkeyStatus()
        notchClearance = actions.currentNotchClearance()
    }

    private func refreshLaunchStatus() {
        launchStatusText = LaunchAtLogin.statusDescription
        launchNeedsApproval = LaunchAtLogin.requiresApproval
        suppressLoginWrite = true
        launchAtLogin = LaunchAtLogin.isEnabled
        suppressLoginWrite = false
    }
}

struct SettingsView: View {
    @StateObject private var model: SettingsModel
    private let actions: SettingsActions
    private let hostScreen: () -> NSScreen?

    init(actions: SettingsActions, hostScreen: @escaping () -> NSScreen? = { nil }) {
        self.actions = actions
        self.hostScreen = hostScreen
        _model = StateObject(wrappedValue: SettingsModel(actions: actions))
    }

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "slider.horizontal.3") }

            secondBarTab
                .tabItem { Label("Second Bar", systemImage: "rectangle.grid.2x2") }

            permissionsTab
                .tabItem { Label("Permissions", systemImage: "lock.shield") }

            aboutTab
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 530, height: 470)
        .onAppear { model.refresh() }
    }

    private var generalTab: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("SystemBar")
                                .font(.system(size: 15, weight: .semibold))
                            Text("v\(SystemBarLogger.appVersion)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.14)))
                        }
                        Text("Tidy menu bar manager with a notch-safe Second Bar.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 2)
            }

            Section("Click & Startup") {
                Picker("Primary action (click / hotkey)", selection: $model.primaryClickAction) {
                    ForEach(PrimaryClickAction.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
                .pickerStyle(.menu)

                Toggle("Auto-collapse icons on launch", isOn: $model.startCollapsed)

                HStack {
                    Toggle("Launch SystemBar at login", isOn: $model.launchAtLogin)
                    Spacer()
                    if model.launchNeedsApproval {
                        Button("Approve\u{2026}") { LaunchAtLogin.openLoginItemsSettings() }
                            .controlSize(.small)
                    } else {
                        statusBadge(
                            text: model.launchAtLogin ? "Enabled" : "Off",
                            color: model.launchAtLogin ? .green : .secondary
                        )
                    }
                }
            }

            Section("Global Hotkey & Auto-Collapse") {
                HStack {
                    Toggle("Enable global hotkey (\(GlobalHotkey.displayName))", isOn: $model.hotkeyEnabled)
                    Spacer()
                    statusBadge(
                        text: model.hotkeyStatus.label,
                        color: hotkeyColor(model.hotkeyStatus)
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Auto-collapse again after")
                        Spacer()
                        Text(model.autoRehideSeconds == 0 ? "Never" : "\(Int(model.autoRehideSeconds))s")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $model.autoRehideSeconds, in: 0...60, step: 5)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                    Text("Re-hides revealed icons after idle time (0 = stay open). Pauses while another app's menu or popover is open, the pointer is on the menu bar, Second Bar is open, or rearranging the divider.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
    }

    private var secondBarTab: some View {
        Form {
            Section("Appearance & Contents") {
                Toggle("Show app names under icons", isOn: $model.showSecondBarLabels)
                Toggle("Include system items (Wi-Fi, Battery, Clock…)", isOn: $model.showSystemItemsInSecondBar)
                Toggle("Auto-keep chevron visible on main display (avoid notch)", isOn: $model.autoRescueFromNotch)
                Toggle("Show external display tip when clicking collapse", isOn: Binding(
                    get: { !model.suppressExternalDisplayHint },
                    set: { model.suppressExternalDisplayHint = !$0 }
                ))
            }

            Section("Menu Bar & Notch Status") {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: model.notchClearance.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(model.notchClearance.isWarning ? .orange : .green)
                        .font(.system(size: 16))
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.notchClearance.title)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(model.notchClearance.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    Button("Open Second Bar") { actions.openSecondBar(hostScreen()) }
                        .buttonStyle(.borderedProminent)
                    Button("Reveal Divider") { actions.revealDivider() }
                    Button("Move Chevron Right") {
                        actions.resetChevronPosition()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                            model.refresh()
                        }
                    }
                }
                .controlSize(.small)
            }

            Section("How to Arrange") {
                Text("Right-click the chevron → **Reveal Divider to Rearrange**, then ⌘-drag the wide divider left or right. Icons to the **left** hide when collapsed; icons to the **right** stay pinned.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var permissionsTab: some View {
        Form {
            Section("macOS Permissions") {
                permissionRow(
                    title: "Accessibility",
                    granted: model.hasAccessibility,
                    grantedText: "Clicking icons inside Second Bar and resolving app names on macOS 26 work.",
                    deniedText: "Used to click icons from Second Bar and resolve third-party app names on single-display macOS 26.",
                    action: { MenuBarActivator.requestAccessibility() }
                )
                permissionRow(
                    title: "Screen Recording",
                    granted: model.hasScreenRecording,
                    grantedText: "Second Bar shows live menu bar captures.",
                    deniedText: "Optional. Enables live menu bar captures in Second Bar and Apple system-item names on macOS 26.",
                    action: { ScreenRecordingPermission.request() }
                )

                HStack {
                    Button("Refresh Status") { model.refresh() }
                    Spacer()
                    Button("Open Logs Folder") {
                        try? FileManager.default.createDirectory(at: SystemBarLogger.logDirectory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(SystemBarLogger.logDirectory)
                    }
                }
                .controlSize(.small)
            }

            Section("Privacy Note") {
                Text("SystemBar runs entirely locally on your Mac with zero background network requests or telemetry. Accessibility is used to click items from Second Bar (including direct activation of notch-trapped items) and to resolve third-party app names via AXExtrasMenuBar on macOS 26. Screen Recording is strictly opt-in for live icon captures while Second Bar is open, and for reading status-item window names there and when checking SystemBar's own position near the notch. Diagnostic logs stay on this Mac and record clicks as window IDs and screen coordinates only, never app names.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var aboutTab: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)

            VStack(spacing: 4) {
                Text("SystemBar")
                    .font(.system(size: 22, weight: .bold))
                Text("Version \(SystemBarLogger.appVersion) · macOS 14+ · GPLv3")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Text("A clean, transparent menu-bar manager built for notched MacBooks and multi-display setups.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            HStack(spacing: 10) {
                Button("Setup Guide\u{2026}") { actions.openOnboarding(hostScreen()) }
                Button("Check for Updates") {
                    if let url = URL(string: "https://github.com/h3nryprod01/systembar/releases/latest") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("GitHub") {
                    if let url = URL(string: "https://github.com/h3nryprod01/systembar") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Support ☕") { Donate.open() }
                    .buttonStyle(.borderedProminent)
            }

            Button("Crafted by Pocket Delta") {
                if let url = URL(string: "https://pocketdelta.fun/en/apps/") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.link)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func hotkeyColor(_ status: HotkeyStatus) -> Color {
        switch status {
        case .registered: return .green
        case .conflict: return .orange
        case .disabled: return .secondary
        }
    }

    private func statusBadge(text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    @ViewBuilder
    private func permissionRow(
        title: String,
        granted: Bool,
        grantedText: String,
        deniedText: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
                .font(.system(size: 16))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 12.5, weight: .semibold))
                    statusBadge(text: granted ? "Granted" : "Not Granted", color: granted ? .green : .orange)
                }
                Text(granted ? grantedText : deniedText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Grant…", action: action)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }
}
