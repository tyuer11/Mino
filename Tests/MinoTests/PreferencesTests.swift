#if MINO_TEST
import AppKit
import Carbon.HIToolbox

@MainActor
func runPreferencesTests() throws {
    precondition(MinoCommand.create.initial.label == "⌃⌥N")
    precondition(MinoCommand.search.initial.label == "⌃⌥F")

    func keyDown(_ code: Int, _ flags: NSEvent.ModifierFlags, _ text: String) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                         isARepeat: false, keyCode: UInt16(code))!
    }
    precondition(MinoShortcut.read(keyDown(kVK_ANSI_N, [], "n")) == nil)
    precondition(MinoShortcut.read(keyDown(kVK_ANSI_N, .shift, "N")) == nil)
    let input = MinoShortcut.read(keyDown(kVK_ANSI_N, [.control, .option], "n"))
    precondition(input?.matches(MinoCommand.create.initial) == true)
    precondition(MinoShortcut.read(keyDown(kVK_LeftArrow, [.command, .option], ""))?.label == "⌥⌘←")
    precondition(MinoShortcut.read(keyDown(kVK_F15, [], ""))?.label == "F15")

    let reserved = MinoShortcut(code: UInt32(kVK_ANSI_W), modifiers: UInt32(cmdKey), key: "W")
    precondition(reserved.isReserved)
    precondition(MinoShortcut(code: UInt32(kVK_ANSI_P), modifiers: UInt32(cmdKey | shiftKey), key: "P").isReserved)
    // Spotlight may be reassigned by the user. Check the actual enabled system bindings instead.
    var keys: Unmanaged<CFArray>?
    if CopySymbolicHotKeys(&keys) == noErr,
       let entries = keys?.takeRetainedValue() as? [[String: NSNumber]],
       let system = entries.first(where: { $0[kHISymbolicHotKeyEnabled as String]?.boolValue == true }),
       let code = system[kHISymbolicHotKeyCode as String]?.uint32Value,
       let modifiers = system[kHISymbolicHotKeyModifiers as String]?.uint32Value {
        precondition(MinoShortcut(code: code, modifiers: modifiers, key: "System").isReserved)
    }

    // Override the two shortcuts in memory before any controller is created.
    // This never reads or registers the running app's actual choices.
    let suite = "MinoTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let savedArguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    let savedAppearance = NSApp.appearance
    defer {
        defaults.setVolatileDomain(savedArguments, forName: UserDefaults.argumentDomain)
        NSApp.appearance = savedAppearance
    }
    var arguments = savedArguments
    arguments[MinoCommand.search.preference] = Data()  // Explicitly cleared.
    arguments[MinoCommand.create.preference] = try JSONEncoder().encode(reserved)
    arguments["sidebar.left"] = true
    arguments["sidebar.hover"] = false
    arguments["appearance"] = "深色"
    defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    var changes = 0
    let preferences = PreferencesController(defaults: defaults, onNew: {}, onSearch: {}, onChange: { changes += 1 })
    precondition(preferences.newLabel.isEmpty && preferences.searchLabel.isEmpty)
    precondition(preferences.startupWarning?.contains(MinoCommand.create.title) == true)
    precondition(preferences.startupWarning?.contains(MinoCommand.search.title) == false)
    precondition(preferences.placement == .edge(left: true) && !preferences.hover && !preferences.isRecording && changes == 0)
    precondition(NSApp.appearance?.name == .darkAqua)

    let display = Monitor(name: "External", area: CGRect(x: -1600, y: 0, width: 1600, height: 900))
    let moved = DrawerPlacement.dropped(at: CGPoint(x: -930, y: 310), on: display)
    preferences.placement = moved
    let restored = PreferencesController(defaults: defaults, onNew: {}, onSearch: {}, onChange: {})
    precondition(changes == 1 && restored.placement == moved && restored.placement.kind == .floating)

    // Both controls share one preference and reset together in a single edit.
    precondition(preferences.typography == NoteTypography(face: .handwriting, size: 17))
    preferences.typography.face = .system
    preferences.typography.size += 1
    let selected = NoteTypography(face: .system, size: 18)
    precondition(changes == 3 && preferences.typography == selected)
    preferences.typography = selected
    func reloadFont() -> NoteTypography {
        PreferencesController(defaults: defaults, onNew: {}, onSearch: {}, onChange: {}).typography
    }
    precondition(changes == 3 && reloadFont() == selected)
    preferences.typography = NoteTypography()
    precondition(changes == 4 && reloadFont() == NoteTypography())
    defaults.set(["face": "unknown", "size": 999], forKey: "note.typography")
    precondition(reloadFont() == NoteTypography())
    defaults.set(["face": "system", "size": "broken"], forKey: "note.typography")
    precondition(reloadFont() == NoteTypography(face: .system))
    defaults.set(["face": "unknown", "size": 26], forKey: "note.typography")
    precondition(reloadFont() == NoteTypography(size: 26))

    precondition(NoteTypography.monoLisaName(in: ["Menlo", "Monaco", "Mono Lisa Plus", "MonoLisa"]) == "MonoLisa")
    precondition(NoteTypography.monoLisaName(in: ["mono-lisa-custom-Regular"]) == "mono-lisa-custom-Regular")
    precondition(NoteTypography.monoLisaName(in: ["Menlo", "SF Mono"]) == nil)
    precondition(preferences.monoLisaAvailable == NoteTypography.hasMonoLisa)
    preferences.typography = NoteTypography(face: .monoLisa, size: 22)
    let mono = reloadFont()
    precondition(changes == 5 && mono == NoteTypography(face: .monoLisa, size: 22))
    precondition(mono.bodyFont.pointSize == 22 && mono.titleFont.pointSize == 26 && mono.listFont.pointSize == 19)
    if NoteTypography.hasMonoLisa {
        precondition(mono.face == .monoLisa)
        precondition(NoteTypography.monoLisaName(in: [mono.bodyFont.familyName ?? "", mono.bodyFont.fontName]) != nil)
        precondition(mono.bodyFont.familyName == mono.titleFont.familyName)
    } else {
        precondition(mono.face == .handwriting && mono.bodyFont == NoteTypography(size: 22).bodyFont)
        var system = selected
        system.face = .monoLisa
        precondition(system == selected)
        defaults.set(["face": "monoLisa", "size": 22], forKey: "note.typography")
        precondition(reloadFont().face == .handwriting)
    }

    let beforeCatChange = changes
    precondition(preferences.catStyle == .ginger)
    preferences.catStyle = .pixel
    precondition(changes == beforeCatChange + 1)
    preferences.catStyle = .pixel
    precondition(changes == beforeCatChange + 1)
    func reloadCat() -> IslandCatStyle {
        PreferencesController(defaults: defaults, onNew: {}, onSearch: {}, onChange: {}).catStyle
    }
    precondition(reloadCat() == .pixel)
    preferences.catStyle = .ginger
    precondition(changes == beforeCatChange + 2 && reloadCat() == .ginger)
    defaults.set("unknown", forKey: "sidebar.catStyle")
    precondition(reloadCat() == .ginger)

    var received: [MinoCommand] = []
    let hotKeys = MinoHotKeys { received.append($0) }
    // Send only process-local Carbon events. No keyboard events are posted to the desktop.
    let sequence: [MinoCommand] = [.create, .search, .create]
    for command in sequence {
        var event: EventRef?
        let result = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                                 GetCurrentEventTime(), 0, &event)
        guard result == noErr, let event else { preconditionFailure("Cannot create Carbon test event") }
        defer { ReleaseEvent(event) }
        var id = EventHotKeyID(signature: 0x4D696E6F, id: command.rawValue)
        let setID = SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                      EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        precondition(setID == noErr)
        let delivered = SendEventToEventTarget(event, GetApplicationEventTarget())
        precondition(delivered == noErr)
    }
    let timeout = Date().addingTimeInterval(0.5)
    while received.count < sequence.count && Date() < timeout {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(received == sequence)

    // These keys are deliberately unrelated to Mino’s normal shortcuts.
    let candidates = [kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20].enumerated().map { index, code in
        MinoShortcut(code: UInt32(code), modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey),
                     key: "F\(index + 16)")
    }
    guard let testKey = candidates.first(where: { hotKeys.assign($0, to: .create) }) else {
        print("SKIP Carbon registration – isolated combinations unavailable")
        return
    }
    precondition(!hotKeys.assign(reserved, to: .create), "Reserved combination accepted")
    precondition(!hotKeys.assign(testKey, to: .search), "Conflict released the original binding")
    precondition(hotKeys.assign(nil, to: .create))
    precondition(hotKeys.assign(testKey, to: .search), "Clearing did not release the key")
    precondition(hotKeys.assign(nil, to: .search))
    print("PASS preferences, shortcut validation, Carbon dispatch and registration")
}
#endif
