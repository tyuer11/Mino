import AppKit
import Carbon.HIToolbox

enum MinoCommand: UInt32, CaseIterable {
    case create = 1, search

    var title: String { self == .create ? "新建便签" : "搜索便签" }
    var preference: String { self == .create ? "shortcut.new" : "shortcut.search" }

    var initial: MinoShortcut {
        MinoShortcut(code: UInt32(self == .create ? kVK_ANSI_N : kVK_ANSI_F),
                     modifiers: UInt32(controlKey | optionKey),
                     key: self == .create ? "N" : "F")
    }
}

struct MinoShortcut: Codable {
    let code: UInt32
    let modifiers: UInt32
    let key: String

    var label: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + key
    }

    func matches(_ other: Self) -> Bool {
        code == other.code && modifiers == other.modifiers
    }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "空格", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_DownArrow: "↓", kVK_UpArrow: "↑", kVK_Home: "↖", kVK_End: "↘",
        kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌤"
    ]

    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ]

    @MainActor
    static func read(_ event: NSEvent) -> MinoShortcut? {
        let code = Int(event.keyCode)
        let flags = event.modifierFlags
        var mask = 0
        if flags.contains(.control) { mask |= controlKey }
        if flags.contains(.option) { mask |= optionKey }
        if flags.contains(.command) { mask |= cmdKey }
        if flags.contains(.shift) { mask |= shiftKey }
        let key: String
        if let index = functionKeys.firstIndex(of: code) {
            key = "F\(index + 1)"
        } else {
            // Avoid intercepting ordinary typing in every application.
            guard mask & (controlKey | optionKey | cmdKey) != 0 else { return nil }
            if let special = specialKeys[code] {
                key = special
            } else {
                guard let value = event.characters(byApplyingModifiers: [.command])?.uppercased(),
                      value.count == 1, value.rangeOfCharacter(from: .controlCharacters) == nil
                else { return nil }
                key = value
            }
        }
        return Self(code: UInt32(code), modifiers: UInt32(mask), key: key)
    }

    var isReserved: Bool {
        // These shortcuts belong to the editor or the app itself.
        if modifiers == UInt32(cmdKey), "acqvwxzm,.".contains(key.lowercased()) { return true }
        if modifiers == UInt32(cmdKey | shiftKey), ["P", "Z"].contains(key) { return true }
        var array: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&array) == noErr,
              let keys = array?.takeRetainedValue() as? [[String: NSNumber]] else { return false }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled as String]?.boolValue == true &&
            $0[kHISymbolicHotKeyCode as String]?.uint32Value == code &&
            $0[kHISymbolicHotKeyModifiers as String]?.uint32Value == modifiers
        }
    }
}

/// Carbon sends registrations to the main application event target, even while
/// another app is active. Only registered combinations are delivered here.
@MainActor
final class MinoHotKeys {
    private var handler: EventHandlerRef?
    private var references: [MinoCommand: EventHotKeyRef] = [:]
    private let perform: (MinoCommand) -> Void
    private static let signature: OSType = 0x4D696E6F // Mino

    init(perform: @escaping (MinoCommand) -> Void) {
        self.perform = perform
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let error = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                          EventParamType(typeEventHotKeyID), nil,
                                          MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard error == noErr, key.signature == MinoHotKeys.signature,
                  let command = MinoCommand(rawValue: key.id)
            else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<MinoHotKeys>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { [weak owner] in owner?.perform(command) }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Keep the previous shortcut live until the replacement is accepted.
    func assign(_ shortcut: MinoShortcut?, to command: MinoCommand) -> Bool {
        var next: EventHotKeyRef?
        if let shortcut {
            let id = EventHotKeyID(signature: Self.signature, id: command.rawValue)
            guard handler != nil, !shortcut.isReserved,
                  RegisterEventHotKey(shortcut.code, shortcut.modifiers, id,
                                      GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive),
                                      &next) == noErr else { return false }
        }
        if let previous = references[command] { UnregisterEventHotKey(previous) }
        references[command] = next
        return true
    }

    deinit {
        for reference in references.values { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }
}
