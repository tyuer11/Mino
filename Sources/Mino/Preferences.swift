import AppKit
import SwiftUI
import Carbon.HIToolbox

private enum MinoAppearance: String, CaseIterable {
    case system = "跟随系统", light = "浅色", dark = "深色"

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
final class PreferencesController: NSObject, ObservableObject, NSWindowDelegate {
    let updates: UpdateController
    private let defaults: UserDefaults
    private let onNew: () -> Void
    private let onSearch: () -> Void
    private let onChange: () -> Void
    private var window: NSWindow?
    private var keyMonitor: Any?
    private var localShortcutMonitor: Any?
    private lazy var hotKeys = MinoHotKeys { [weak self] command in self?.dispatch(command) }
    @Published private(set) var monoLisaAvailable = NoteTypography.hasMonoLisa

    @Published var placement: DrawerPlacement {
        didSet {
            guard placement != oldValue, let data = try? JSONEncoder().encode(placement) else { return }
            save(data, key: "sidebar.placement")
        }
    }
    @Published var hover: Bool {
        didSet { save(hover, key: "sidebar.hover") }
    }
    @Published var catStyle: IslandCatStyle {
        didSet {
            guard catStyle != oldValue else { return }
            save(catStyle.rawValue, key: "sidebar.catStyle")
        }
    }
    @Published var typography: NoteTypography {
        didSet {
            guard typography != oldValue else { return }
            save(["face": typography.face.rawValue, "size": typography.size], key: "note.typography")
        }
    }
    @Published fileprivate var appearance: MinoAppearance {
        didSet {
            NSApp.appearance = appearance.nsAppearance
            save(appearance.rawValue, key: "appearance")
        }
    }
    @Published fileprivate private(set) var recording: MinoCommand?
    @Published fileprivate private(set) var warning: String?
    @Published private var shortcuts: [MinoCommand: MinoShortcut] = [:]
    private(set) var startupWarning: String?

    var isRecording: Bool { recording != nil }
    var newLabel: String { shortcuts[.create]?.label ?? "" }
    var searchLabel: String { shortcuts[.search]?.label ?? "" }

    init(defaults: UserDefaults = .standard, updates: UpdateController? = nil,
         onNew: @escaping () -> Void, onSearch: @escaping () -> Void, onChange: @escaping () -> Void) {
        self.defaults = defaults
        self.updates = updates ?? UpdateController()
        self.onNew = onNew
        self.onSearch = onSearch
        self.onChange = onChange
        placement = defaults.data(forKey: "sidebar.placement")
            .flatMap { try? JSONDecoder().decode(DrawerPlacement.self, from: $0) }
            ?? .edge(left: defaults.bool(forKey: "sidebar.left"))
        hover = defaults.object(forKey: "sidebar.hover") as? Bool ?? true
        catStyle = IslandCatStyle(rawValue: defaults.string(forKey: "sidebar.catStyle") ?? "") ?? .ginger
        let saved = defaults.dictionary(forKey: "note.typography")
        var font = NoteTypography()
        if let name = saved?["face"] as? String, let face = NoteTypography.Face(rawValue: name) {
            font.face = face
        }
        if let size = saved?["size"] as? Int, NoteTypography.sizeRange.contains(size) {
            font.size = size
        }
        typography = font
        appearance = MinoAppearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(fontsChanged(_:)),
                                                name: NSFont.fontSetChangedNotification, object: nil)
        NSApp.appearance = appearance.nsAppearance
        var conflicts: [String] = []
        for action in MinoCommand.allCases {
            let shortcut: MinoShortcut
            let previous = defaults.data(forKey: action.preference)
            if let data = previous {
                // Empty data represents an explicitly cleared shortcut.
                guard let saved = try? JSONDecoder().decode(MinoShortcut.self, from: data) else { continue }
                shortcut = saved
            } else {
                shortcut = action.initial
            }
            if hotKeys.assign(shortcut, to: action) {
                shortcuts[action] = shortcut
            } else {
                conflicts.append(action.title)
                // Don't lose a chosen binding on a transient startup conflict.
                if previous == nil { defaults.set(Data(), forKey: action.preference) }
            }
        }
        if !conflicts.isEmpty {
            startupWarning = "「\(conflicts.joined(separator: "」「"))」快捷键不可用，请在设置中重新录入。"
            warning = startupWarning
        }

        // Exclusive Carbon registrations consume system hot keys first. When
        // AppKit receives a shortcut directly, handle that delivery as well.
        localShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.isRecording, NSApp.modalWindow == nil,
                  let combo = MinoShortcut.read(event),
                  let action = self.shortcuts.first(where: { combo.matches($0.value) })?.key else { return event }
            if !event.isARepeat { self.dispatch(action) }
            return nil
        }
    }

    deinit {
        if let localShortcutMonitor { NSEvent.removeMonitor(localShortcutMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    func show() {
        if window == nil {
            let panel = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                                 backing: .buffered, defer: false)
            panel.title = "Mino 设置"
            panel.titlebarAppearsTransparent = true
            panel.toolbarStyle = .unifiedCompact
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.delegate = self
            let host = NSHostingView(rootView: PreferencesView(controller: self))
            let size = host.fittingSize
            let available = NSScreen.main.map { panel.contentRect(forFrameRect: $0.visibleFrame).height - 20 }
            if let available, size.height > available {
                // Keep every section reachable on a low-resolution display.
                let scroll = NSScrollView()
                scroll.hasVerticalScroller = true
                scroll.scrollerStyle = .overlay
                scroll.drawsBackground = false
                host.setFrameSize(size)
                scroll.documentView = host
                panel.contentView = scroll
                panel.setContentSize(NSSize(width: size.width, height: available))
                if updates.availableVersion != nil {
                    let bottom = host.isFlipped ? host.bounds.maxY - 1 : host.bounds.minY
                    host.scrollToVisible(NSRect(x: 0, y: bottom, width: 1, height: 1))
                }
            } else {
                panel.contentView = host
                panel.setContentSize(size)
            }
            panel.center()
            window = panel
        }
        NSApp.activate()
        window?.level = .init(rawValue: NSWindow.Level.floating.rawValue + 1)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        window?.level = .init(rawValue: NSWindow.Level.floating.rawValue + 1)
    }

    @objc private func fontsChanged(_ notification: Notification) {
        NoteTypography.refreshFonts()
        monoLisaAvailable = NoteTypography.hasMonoLisa
        if !monoLisaAvailable && typography.face == .monoLisa {
            typography.face = .handwriting
        } else if monoLisaAvailable,
                  defaults.dictionary(forKey: "note.typography")?["face"] as? String == NoteTypography.Face.monoLisa.rawValue {
            typography.face = .monoLisa
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        stopRecording()
        // Only a focused settings window should cover pinned notes or other apps.
        window?.level = .normal
    }

    func windowWillClose(_ notification: Notification) {
        stopRecording()
        // Release the hosting view and its observed controller.
        window = nil
    }

    private func save(_ value: Any, key: String) {
        defaults.set(value, forKey: key)
        onChange()
    }

    private func dispatch(_ action: MinoCommand) {
        // Pressing an already registered shortcut doesn't produce a keyDown.
        if let recording {
            assign(shortcuts[action], to: recording)
        } else if action == .create {
            onNew()
        } else {
            onSearch()
        }
    }

    fileprivate func beginRecording(_ action: MinoCommand) {
        stopRecording()
        recording = action
        warning = nil
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) {
            [weak self] event in
            guard let self, let command = self.recording else { return event }
            guard event.type == .keyDown else {
                self.stopRecording()
                return event
            }
            if event.isARepeat { return nil }
            switch Int(event.keyCode) {
            case kVK_Escape:
                self.stopRecording()
            case kVK_Delete, kVK_ForwardDelete:
                self.assign(nil, to: command)
            default:
                if let shortcut = MinoShortcut.read(event) {
                    self.assign(shortcut, to: command)
                } else {
                    self.warning = "请搭配 ⌃、⌥ 或 ⌘ 组合使用，也可以直接按功能键。"
                }
            }
            return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if recording != nil {
            recording = nil
            warning = nil
        }
    }

    fileprivate func assign(_ next: MinoShortcut?, to command: MinoCommand) {
        stopRecording()
        warning = nil
        if let next, let existing = shortcuts.first(where: { next.matches($0.value) }) {
            if existing.key != command {
                warning = "\(next.label) 已用于「\(existing.key.title)」，请换一组快捷键。"
            }
            return
        }
        guard hotKeys.assign(next, to: command) else {
            warning = "该快捷键已被占用或系统保留，请换一组。"
            return
        }
        shortcuts[command] = next
        let data = next.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        save(data, key: command.preference)
    }
}

struct PreferencesView: View {
    @ObservedObject var controller: PreferencesController
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private var accent: Color { Color(nsColor: Paper.malt.accent(dark: dark)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("外观") {
                HStack(spacing: 16) {
                    ForEach(MinoAppearance.allCases, id: \.self) { theme in
                        appearanceButton(theme)
                    }
                }
            }
            section("便签字体", detail: controller.monoLisaAvailable ? nil : "MonoLisa 未安装") {
                typography
            }
            section("侧栏") {
                rows {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("把手位置")
                            Text(controller.placement.kind == .island ? "灵动岛贴合刘海，拖动标题可移走。" : "可自由拖动，拖到顶部中央变为灵动岛。")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Menu(controller.placement.kind.label) {
                            Button("顶部灵动岛") { controller.placement = .island }
                            Button("左侧居中") { controller.placement = .edge(left: true) }
                            Button("右侧居中") { controller.placement = .edge(left: false) }
                        }
                        .fixedSize()
                        .accessibilityLabel("选择侧栏位置")
                    }.frame(height: 54)
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("悬停展开")
                            Text(controller.hover
                                 ? (controller.placement.kind == .island ? "移到刘海或屏幕顶边中央预览，移开后收起。" : "鼠标停在把手上时预览，移开后收起。")
                                 : "点击把手或使用搜索快捷键展开。")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("悬停展开", isOn: $controller.hover)
                            .toggleStyle(.switch).labelsHidden()
                    }.frame(height: 54)
                    Divider()
                    HStack(spacing: 20) {
                        CatStylePreview(style: controller.catStyle)
                        ForEach(IslandCatStyle.allCases, id: \.self) { style in
                            catButton(style)
                        }
                    }.frame(height: 58)
                }
            }
            section("全局快捷键") {
                rows {
                    shortcutRow(.create, key: controller.newLabel)
                    Divider()
                    shortcutRow(.search, key: controller.searchLabel)
                }
                footer.frame(height: 26, alignment: .topLeading)
            }
            section("软件更新") {
                rows { UpdateSettings(updates: controller.updates) }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 24).padding(.vertical, 9)
        .frame(width: 458)
        .tint(accent)
    }

    private func section<Content: View>(_ title: String, detail: String? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if let detail {
                    Spacer()
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    Link("获取字体 ↗", destination: URL(string: "https://www.monolisa.dev/buy")!)
                        .font(.system(size: 12)).foregroundStyle(accent)
                }
            }
            content()
        }
    }

    private func rows<Content: View>(inset: CGFloat = 14, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .padding(.horizontal, inset)
            .background(.background.opacity(dark ? 0.44 : 0.68), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.08), lineWidth: 1))
    }

    private var typography: some View {
        rows(inset: 0) {
            Text("周五 9:30，更新 Mino")
                .font(Font(controller.typography.bodyFont))
                .foregroundStyle(Color(nsColor: MinoColors(dark: dark).body))
                .lineLimit(1)
                .frame(maxWidth: .infinity).frame(height: 50)
                .background {
                    Canvas { context, size in
                        let bounds = CGRect(origin: .zero, size: size)
                        let top = UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14)
                        context.clip(to: top.path(in: bounds))
                        context.fill(Path(bounds), with: .color(Color(nsColor: Paper.malt.color(dark: dark))))
                        context.withCGContext { PaperTexture.draw(in: $0, bounds: bounds, dark: dark, sheetOrigin: .zero) }
                    }
                }
                .accessibilityLabel("便签字体预览")
            Divider()
            HStack(spacing: 6) {
                Picker("字体", selection: $controller.typography.face) {
                    Text("手写体").tag(NoteTypography.Face.handwriting)
                    Text("系统字体").tag(NoteTypography.Face.system)
                    Text("MonoLisa").tag(NoteTypography.Face.monoLisa).disabled(!controller.monoLisaAvailable)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 218)
                Spacer(minLength: 0)
                Stepper(value: $controller.typography.size, in: NoteTypography.sizeRange) {
                    Text("字号 \(controller.typography.size) pt").monospacedDigit()
                }
                .fixedSize()
                .accessibilityLabel("便签字号")
                .accessibilityValue("\(controller.typography.size) 磅")
                Spacer(minLength: 0)
                Button { controller.typography = NoteTypography() } label: {
                    Text("还原默认").font(.system(size: 12))
                        .frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(controller.typography == NoteTypography() ? .secondary : accent)
                .disabled(controller.typography == NoteTypography())
                .accessibilityLabel("还原默认便签字体和字号")
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
        }
    }

    // Use the space before the two buttons, so the preview stays visible
    // even when the drawer is docked at the side. Neither hit target moves.
    private struct CatStylePreview: View {
        let style: IslandCatStyle
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var previous: IslandCatStyle?

        var body: some View {
            Text("灵动岛小猫")
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: style) { old, _ in previous = reduceMotion ? nil : old }
                .keyframeAnimator(initialValue: CGFloat.zero, trigger: previous) { [previous, reduceMotion] label, elapsed in
                    if let previous, previous != style, !reduceMotion, elapsed > 0, elapsed < IslandDuel.duration {
                        let opacity = min(1, elapsed * 9, (IslandDuel.duration - elapsed) * 6)
                        label.opacity(1 - opacity).overlay {
                            Canvas { context, size in
                                let bounds = CGRect(origin: .zero, size: size)
                                let home = CGRect(x: bounds.midX - 22, y: bounds.midY - 14, width: 44, height: 28)
                                context.withCGContext { c in
                                    IslandDuel(from: previous, to: style, elapsed: elapsed,
                                               arena: bounds.insetBy(dx: 6, dy: 0), home: home).draw(in: c, clip: bounds)
                                }
                            }
                            .frame(height: 40)
                            .background(.black)
                            .clipShape(Capsule())
                            .opacity(opacity)
                            .accessibilityHidden(true)
                        }
                    } else {
                        label
                    }
                } keyframes: { _ in
                    MoveKeyframe(0)
                    LinearKeyframe(IslandDuel.duration, duration: IslandDuel.duration)
                }
                .accessibilityLabel("灵动岛小猫")
        }
    }

    private func catButton(_ style: IslandCatStyle) -> some View {
        let selected = controller.catStyle == style
        return Button {
            controller.catStyle = style
        } label: {
            HStack(spacing: 6) {
                Canvas { context, size in
                    context.withCGContext { cg in
                        style.draw(in: cg, rect: CGRect(origin: .zero, size: size), pose: IslandCat(time: 0))
                    }
                }
                .frame(width: style == .pixel ? 44 : 50, height: style == .pixel ? 28 : 32)
                .frame(width: 62, height: 36)
                .background(.black, in: Capsule(style: .circular))
                .padding(3)
                .overlay(Capsule(style: .circular).strokeBorder(selected ? accent : .clear, lineWidth: 2))
                Text(style.label).font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? accent : .primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(style.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func appearanceButton(_ theme: MinoAppearance) -> some View {
        let selected = controller.appearance == theme
        return Button {
            controller.appearance = theme
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    DesktopPreview(night: theme == .dark)
                    if theme == .system {
                        DesktopPreview(night: true)
                            .mask(alignment: .trailing) { Rectangle().frame(width: 60) }
                    }
                }
                .frame(width: 120, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.08)))
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? accent : .clear, lineWidth: 2))
                Text(theme.rawValue).font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? accent : .primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func shortcutRow(_ command: MinoCommand, key: String) -> some View {
        let active = controller.recording == command
        return HStack(spacing: 8) {
            Image(systemName: command == .create ? "square.and.pencil" : "magnifyingglass")
                .frame(width: 18).foregroundStyle(accent).accessibilityHidden(true)
            Text(command.title)
            Spacer()
            Button {
                controller.beginRecording(command)
            } label: {
                Text(active ? "按下快捷键…" : key.isEmpty ? "录入快捷键" : key)
                    .font(.system(size: active || key.isEmpty ? 12 : 14, weight: .medium))
                    .foregroundStyle(active ? accent : key.isEmpty ? .secondary : .primary)
                    .frame(minWidth: 100, minHeight: 28)
                    .background((active ? accent : .primary).opacity(active ? 0.09 : 0.045),
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(active ? accent : .primary.opacity(0.12)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更改\(command.title)快捷键")
            .accessibilityValue(key.isEmpty ? "未设置" : key)
            .help("点击录入\(command.title)快捷键")
            Button {
                controller.assign(nil, to: command)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清除\(command.title)快捷键")
            .help("清除快捷键")
            .disabled(key.isEmpty)
            .opacity(key.isEmpty ? 0 : 1)
        }
        .frame(height: 43)
    }

    @ViewBuilder private var footer: some View {
        if let warning = controller.warning {
            Label(warning, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12)).foregroundStyle(dark ? ink(0xFFCA87) : ink(0x975010))
        } else {
            Text(controller.isRecording ? "按下组合键以保存，按 Esc 取消，按 Delete 清除。" : "点击快捷键即可更改。在其他应用中也能使用。")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

private struct UpdateSettings: View {
    @ObservedObject var updates: UpdateController

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Mino \(updates.currentVersion)").monospacedDigit()
                if let version = updates.availableVersion {
                    HStack(spacing: 5) {
                        Circle().fill(.orange).frame(width: 7, height: 7).accessibilityHidden(true)
                        Text("可更新至 \(version)").font(.system(size: 12, weight: .medium))
                    }
                } else {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            Spacer()
            Group {
                if updates.availableVersion != nil {
                    Button("立即更新…", action: updates.checkForUpdates).buttonStyle(.borderedProminent)
                } else {
                    Button("检查更新…", action: updates.checkForUpdates)
                }
            }
            .fixedSize()
            .disabled(!updates.isConfigured || !updates.canCheck)
        }
        .frame(height: 54)
        Divider()
        HStack {
            Text("自动检查更新")
            Spacer()
            Toggle("自动检查更新", isOn: $updates.automaticallyChecks)
                .toggleStyle(.switch).labelsHidden()
                .disabled(!updates.isConfigured)
        }
        .frame(height: 43)
    }

    private var detail: String {
        guard updates.isConfigured else { return "此版本未配置在线更新。" }
        guard let date = updates.lastCheck else { return "尚未检查更新" }
        return "上次检查 \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

private func ink(_ rgb: Int) -> Color { Color(nsColor: NSColor(minoHex: rgb)) }

/// A tiny paper and horizon give all three choices the same reference scene.
private struct DesktopPreview: View {
    let night: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: night ? [ink(0x303742), ink(0x848A95)] : [ink(0xCDDBDE), ink(0xF6E1C4)],
                           startPoint: .top, endPoint: .bottom)
            Circle().fill(ink(night ? 0xEBEBE9 : 0xFFF1CE))
                .frame(width: 17, height: 17).offset(x: 37, y: -17)
            Path { path in
                path.move(to: CGPoint(x: 0, y: 27))
                path.addCurve(to: CGPoint(x: 120, y: 32), control1: CGPoint(x: 54, y: 33),
                              control2: CGPoint(x: 52, y: 79))
                path.addLine(to: CGPoint(x: 120, y: 70))
                path.addLine(to: CGPoint(x: 0, y: 70))
            }.fill(ink(night ? 0x424C54 : 0xA0B3A8))
            Path { path in
                path.move(to: CGPoint(x: 0, y: 62))
                path.addCurve(to: CGPoint(x: 120, y: 46), control1: CGPoint(x: 74, y: 26),
                              control2: CGPoint(x: 70, y: 61))
                path.addLine(to: CGPoint(x: 120, y: 70))
                path.addLine(to: CGPoint(x: 0, y: 70))
            }.fill(ink(night ? 0x232D32 : 0x687F77))
            VStack(alignment: .leading, spacing: 4) {
                Capsule().frame(width: 20, height: 3).padding(.bottom, 2)
                Capsule().frame(width: 34, height: 2)
                Capsule().frame(width: 26, height: 2)
            }
            .foregroundStyle(Color(nsColor: Paper.malt.accent(dark: night)))
            .frame(width: 50, height: 38)
            .background(Color(nsColor: Paper.malt.color(dark: night)), in: RoundedRectangle(cornerRadius: 5))
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        }
        .accessibilityHidden(true)
    }
}
