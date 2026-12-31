import AppKit
import Carbon.HIToolbox

enum HotkeyStatus: Equatable {
    case disabled
    case registered
    case conflict(OSStatus)

    var label: String {
        switch self {
        case .disabled: return "Off"
        case .registered: return "Active"
        case .conflict(let code): return "Conflict (\(code))"
        }
    }

    var shortLogDescription: String {
        switch self {
        case .disabled: return "disabled"
        case .registered: return "registered(\(GlobalHotkey.displayName))"
        case .conflict(let code): return "conflict(\(code))"
        }
    }
}

/// Registers a single global hotkey (⌃⌥⌘B) via the Carbon Hot Key API.
///
/// Carbon hotkeys require no Accessibility permission and work system-wide even
/// when SystemBar isn't frontmost.
@MainActor
final class GlobalHotkey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let onFire: () -> Void

    private(set) var status: HotkeyStatus = .disabled {
        didSet {
            guard status != oldValue else { return }
            onStatusChange?(status)
            NotificationCenter.default.post(name: .systemBarDiagnosticsChanged, object: nil)
        }
    }

    var onStatusChange: ((HotkeyStatus) -> Void)?

    // ⌃⌥⌘B — avoids ⌥⌘Space (Finder search) and other common system combos.
    private static let keyCode = UInt32(kVK_ANSI_B)
    private static let modifiers = UInt32(controlKey | optionKey | cmdKey)
    private static let signature = OSType(0x53594252) // 'SYBR'
    private static let id: UInt32 = 1

    init(onFire: @escaping () -> Void) {
        self.onFire = onFire
    }

    nonisolated static let displayName = "⌃⌥⌘B"
    var description: String { Self.displayName }

    @discardableResult
    func register() -> Bool {
        guard ref == nil else {
            status = .registered
            return true
        }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var installedHandler: EventHandlerRef?
        let installStatus = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let userData, let event else { return noErr }
            var hkID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            if hkID.signature == GlobalHotkey.signature && hkID.id == GlobalHotkey.id {
                let me = Unmanaged<GlobalHotkey>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in me.onFire() }
            }
            return noErr
        }, 1, &eventType, selfPtr, &installedHandler)

        guard installStatus == noErr else {
            SystemBarLogger.log("Failed to install Carbon event handler (status \(installStatus))", level: "ERROR")
            status = .conflict(installStatus)
            return false
        }
        self.handler = installedHandler

        let hkID = EventHotKeyID(signature: Self.signature, id: Self.id)
        var hotKeyRef: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            Self.keyCode,
            Self.modifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard registerStatus == noErr, let hotKeyRef else {
            // Avoid leaking the Carbon handler when registration fails (v0.2.0 bug).
            if let handler {
                RemoveEventHandler(handler)
                self.handler = nil
            }
            SystemBarLogger.log("Hotkey registration failed (status \(registerStatus)) for \(description)", level: "WARN")
            status = .conflict(registerStatus)
            return false
        }

        self.ref = hotKeyRef
        self.status = .registered
        SystemBarLogger.log("Global hotkey registered: \(description)")
        return true
    }

    func unregister() {
        if let ref {
            UnregisterEventHotKey(ref)
            self.ref = nil
        }
        if let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
        status = .disabled
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            register()
        } else {
            unregister()
        }
    }
}
