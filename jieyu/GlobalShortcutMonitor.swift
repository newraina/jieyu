import Carbon
import AppKit

enum ShortcutPreset: String, CaseIterable, Identifiable {
    case optionSpace
    case rightCommand
    case functionKey
    case rightOption

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionSpace:
            return "Option + Space"
        case .rightCommand:
            return "右 Command"
        case .functionKey:
            return "Fn"
        case .rightOption:
            return "右 Option"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .optionSpace:
            return UInt32(kVK_Space)
        case .rightCommand:
            return UInt32(kVK_RightCommand)
        case .functionKey:
            return UInt32(kVK_Function)
        case .rightOption:
            return UInt32(kVK_RightOption)
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .optionSpace:
            return UInt32(optionKey)
        case .rightCommand, .functionKey, .rightOption:
            return 0
        }
    }

    var holdDescription: String {
        "按住 \(title) 说话，松开后自动填入"
    }

    var startPrompt: String {
        "按住 \(title) 开始说话"
    }

    var usesModifierMonitoring: Bool {
        switch self {
        case .optionSpace:
            return false
        case .rightCommand, .functionKey, .rightOption:
            return true
        }
    }

    var modifierFlag: NSEvent.ModifierFlags? {
        switch self {
        case .optionSpace:
            return nil
        case .rightCommand:
            return .command
        case .functionKey:
            return .function
        case .rightOption:
            return .option
        }
    }
}

final class GlobalShortcutMonitor {
    var shortcut: ShortcutPreset = .optionSpace {
        didSet {
            guard oldValue != shortcut else {
                return
            }

            start()
        }
    }

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onRegistrationError: ((String) -> Void)?

    private let hotKeyID = EventHotKeyID(signature: fourCharCode("JYHK"), id: 1)
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var modifierShortcutPressed = false

    func start() {
        stop()
        if shortcut.usesModifierMonitoring {
            installModifierMonitors()
        } else {
            installEventHandlerIfNeeded()
            registerHotKey()
        }
    }

    func stop() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }

        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }

        if let globalFlagsMonitor {
            NSEvent.removeMonitor(globalFlagsMonitor)
            self.globalFlagsMonitor = nil
        }

        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }

        modifierShortcutPressed = false
    }

    private func installEventHandlerIfNeeded() {
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]

        let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        InstallEventHandler(
            GetApplicationEventTarget(),
            Self.eventHandler,
            eventTypes.count,
            &eventTypes,
            userData,
            &eventHandlerRef
        )
    }

    private func registerHotKey() {
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive),
            &hotKeyRef
        )

        guard status == noErr else {
            onRegistrationError?("无法注册快捷键“\(shortcut.title)”，请尝试切换为其他按键。")
            return
        }
    }

    private func installModifierMonitors() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            self?.handleModifierFlagsEvent(event)
        }

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler)
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleModifierFlagsEvent(event)
            return event
        }

        guard globalFlagsMonitor != nil || localFlagsMonitor != nil else {
            onRegistrationError?("无法监听快捷键“\(shortcut.title)”，请确认已允许辅助功能权限。")
            return
        }
    }

    private func handleModifierFlagsEvent(_ event: NSEvent) {
        guard shortcut.usesModifierMonitoring,
              UInt32(event.keyCode) == shortcut.keyCode,
              let modifierFlag = shortcut.modifierFlag else {
            return
        }

        let isPressedNow = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(modifierFlag)
        if isPressedNow == modifierShortcutPressed {
            return
        }

        modifierShortcutPressed = isPressedNow
        if isPressedNow {
            onPress?()
        } else {
            onRelease?()
        }
    }

    private func handleEvent(_ event: EventRef?) -> OSStatus {
        guard let event else {
            return noErr
        }

        var pressedHotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &pressedHotKeyID
        )

        guard status == noErr,
              pressedHotKeyID.id == hotKeyID.id,
              pressedHotKeyID.signature == hotKeyID.signature else {
            return noErr
        }

        switch GetEventKind(event) {
        case UInt32(kEventHotKeyPressed):
            onPress?()
        case UInt32(kEventHotKeyReleased):
            onRelease?()
        default:
            break
        }

        return noErr
    }

    private static let eventHandler: EventHandlerUPP = { _, event, userData in
        guard let userData else {
            return noErr
        }

        let monitor = Unmanaged<GlobalShortcutMonitor>
            .fromOpaque(userData)
            .takeUnretainedValue()
        return monitor.handleEvent(event)
    }
}

private func fourCharCode(_ string: String) -> OSType {
    string.utf8.reduce(0) { partialResult, char in
        (partialResult << 8) + OSType(char)
    }
}
