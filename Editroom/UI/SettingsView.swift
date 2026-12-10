import AppKit
import SwiftUI

/// Editroom > Settings… (⌘,): keyboard shortcuts, and Magic (on or off, and the AI apps it can use).
struct SettingsView: View {
    @ObservedObject var model: EditorModel

    enum Tab: String, CaseIterable, Identifiable {
        case general = "General", shortcuts = "Shortcuts", magic = "Magic", updates = "Updates"
        var id: Self { self }
        var title: String {
            switch self {
            case .general: "通用"
            case .shortcuts: "快捷键"
            case .magic: "魔法剪辑"
            case .updates: "更新"
            }
        }
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .shortcuts: "keyboard"
            case .magic: "wand.and.sparkles"
            case .updates: "arrow.down.circle"
            }
        }
        /// The tab's name kept in UserDefaults ("general", "shortcuts", "magic", "updates").
        var key: String { rawValue.lowercased() }
    }

    @AppStorage("settingsTab") private var tabKey = "shortcuts"
    @State private var hovered: Tab?
    /// A new theme rebuilds these views, so every colour is read again.
    @ObservedObject private var themes = ThemeStore.shared
    /// General was called Appearance, and may still be the tab kept from then.
    private var tab: Tab { tabKey == "appearance" ? .general : Tab.allCases.first { $0.key == tabKey } ?? .shortcuts }

    var body: some View {
        VStack(spacing: 0) {
            // Our own tab row, like a Mac app's Settings toolbar: icon over name, a soft backing on the
            // chosen one (the native toolbar would draw it in the system accent colour).
            HStack(spacing: 2) {
                ForEach(Tab.allCases) { tabButton($0) }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            Divider().overlay(Theme.stroke)

            // Each tab is a page: its title is the first thing in it and scrolls away with the rest.
            VStack(alignment: .leading, spacing: 0) {
                switch tab {
                case .general: GeneralSettings()
                case .shortcuts: ShortcutSettings()
                case .magic: MagicSettings(model: model)
                case .updates: UpdateSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .id(themes.look)
        .frame(width: 600, height: 640)
        .background(Theme.panel)
        .navigationTitle("设置")
        .preferredColorScheme(Theme.scheme)
    }

    private func tabButton(_ item: Tab) -> some View {
        let selected = tab == item
        return Button { tabKey = item.key } label: {
            VStack(spacing: 3) {
                Image(systemName: item.symbol).font(.system(size: 20)).frame(width: 28, height: 26)
                Text(item.title).font(.system(size: 13))
            }
            .foregroundStyle(selected ? Theme.text : Theme.textDim)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.ink.opacity(selected ? 0.1 : hovered == item ? 0.05 : 0),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? item : (hovered == item ? nil : hovered) }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A settings page's name, at the top of what scrolls (the tab above already says where you are).
private struct PageTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Theme.text)
            .padding(.top, 4)
            .padding(.bottom, 16)
    }
}

private struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(Theme.label()).kerning(1.4).foregroundStyle(Theme.textFaint)
    }
}

// MARK: General

/// The themes, each shown as a small picture of the editor in its colours; how media and times are shown;
/// and whether projects save themselves.
private struct GeneralSettings: View {
    @ObservedObject var themes = ThemeStore.shared
    @AppStorage(MediaLayout.key) private var mediaLayout = MediaLayout.thumbnails
    @AppStorage(EditorModel.autosaveKey) private var autosave = true
    @AppStorage(FCPXMLExporter.enabledKey) private var fcpxmlExport = false

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 0) {
        PageTitle("通用")
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection("主题") {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(AppTheme.allCases) { theme in
                        ThemeChoice(theme: theme, selected: themes.theme == theme) { themes.theme = theme }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 10)
            }
            SettingsSection("显示") {
                SettingsRow("媒体") {
                    SegmentedChoice(options: MediaLayout.allCases.map { ($0, $0.name) }, selection: $mediaLayout)
                }
                Divider().overlay(Theme.stroke)
                SettingsRow("时间显示方式") {
                    SegmentedChoice(options: [(TimeStyle.timecode, "00:00:05:15"), (TimeStyle.simple, "0:05.50")],
                                    selection: $themes.timeStyle, mono: true)
                }
            }
            SettingsSection("存储") {
                SettingsRow("自动存储", detail: autosave ? "已存储的项目会在编辑时自动保存。"
                                                          : "项目仅在手动存储 (⌘S) 时保存更改。") {
                    Toggle("", isOn: $autosave)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                        .tint(Theme.accent)
                }
            }
            SettingsSection("语音转写") {
                SpeechLanguageRow()
            }
            SettingsSection("导出") {
                SettingsRow("FCPXML 时间线", detail: "在导出格式列表中添加 FCPXML (.fcpxml)，供 Final Cut Pro 和 DaVinci Resolve 使用。") {
                    Toggle("", isOn: $fcpxmlExport)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                        .tint(Theme.accent)
                }
            }
        }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        }
    }
}

/// The language what's said in clips is heard in (captions, cutting by what's said, search, AI apps): the Mac's
/// own by default, or one picked here. Languages this Mac can't hear are said, not guessed at.
private struct SpeechLanguageRow: View {
    @AppStorage(Transcripts.languageKey) private var chosen = ""
    @State private var languages: [Locale] = []
    @State private var unavailable: [String] = []

    private static func name(_ l: Locale) -> String { Locale.current.localizedString(forIdentifier: l.identifier) ?? l.identifier }
    private var macLanguage: String {
        Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "") ?? "系统语言"
    }

    private var detail: String {
        var lines = [chosen.isEmpty ? "“自动”将使用你 Mac 的系统语言（\(macLanguage)）。" : "字幕和语音搜索将以此语言识别语音。"]
        if !unavailable.isEmpty {
            lines.append("此 Mac 暂不支持转写 \(unavailable.joined(separator: "、"))。")
        }
        return lines.joined(separator: " ")
    }

    var body: some View {
        SettingsRow("语音语言", detail: detail) {
            Picker("", selection: $chosen) {
                Text("自动").tag("")
                Divider()
                ForEach(languages, id: \.identifier) { l in Text(Self.name(l)).tag(l.identifier) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
        .task {
            let supported = await Transcripts.supportedLanguages()
            languages = supported.sorted { Self.name($0).localizedCompare(Self.name($1)) == .orderedAscending }
            // The Mac's other languages that can't be heard (Vietnamese, say), so it's clear before captions are tried.
            let codes = Set(supported.compactMap { $0.language.languageCode?.identifier })
            var seen = Set<String>()
            unavailable = Locale.preferredLanguages.compactMap { id -> String? in
                guard let code = Locale(identifier: id).language.languageCode?.identifier, !codes.contains(code), seen.insert(code).inserted else { return nil }
                return Locale.current.localizedString(forLanguageCode: code)
            }
        }
        .onChange(of: chosen) { _, _ in Transcripts.shared.languageChanged() }
    }
}

/// A small grey label over a rounded box of settings, like the inspector's section names.
private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased())
                .font(Theme.label())
                .kerning(1.5)
                .foregroundStyle(Theme.textFaint)
                .padding(.leading, 2)
            VStack(spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.field))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
        }
    }
}

/// One setting: its name (and a line on what it does) on the left, its control on the right.
private struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control

    init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(Theme.text)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(Theme.textDim) }
            }
            Spacer(minLength: 0)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// A segmented switch in Editroom's own greys (the system one is drawn in the system's colours).
private struct SegmentedChoice<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var mono = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, name in
                Button { selection = value } label: {
                    Text(name)
                        .font(mono ? Theme.mono(11.5) : .system(size: 12))
                        .foregroundStyle(selection == value ? Theme.text : Theme.textDim)
                        .padding(.horizontal, 11)
                        .frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(selection == value ? Theme.ink.opacity(0.16) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.ink.opacity(0.06)))
        .fixedSize()
    }
}

private struct ThemeChoice: View {
    let theme: AppTheme
    let selected: Bool
    let pick: () -> Void
    @State private var hovering = false

    /// Auto: Light on the left, Dark on the right.
    @ViewBuilder private var preview: some View {
        if theme == .auto {
            ZStack {
                ThemePreview(palette: AppTheme.light.palette)
                ThemePreview(palette: AppTheme.dark.palette).mask(RightHalf())
            }
        } else {
            ThemePreview(palette: theme.palette)
        }
    }

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 7) {
                preview
                    .frame(height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.ink.opacity(0.12), lineWidth: 1))
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? Theme.accent : (hovering ? Theme.ink.opacity(0.25) : .clear), lineWidth: 2))
                Text(theme.name)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.textDim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The right half of a box: Auto's Dark half.
private struct RightHalf: Shape {
    func path(in r: CGRect) -> Path {
        Path(CGRect(x: r.midX, y: r.minY, width: r.width / 2, height: r.height))
    }
}

/// The editor in miniature, in a theme's colours: Media, viewer and inspector over the timeline.
private struct ThemePreview: View {
    let palette: Palette

    private func c(_ hex: UInt32, _ a: Double = 1) -> Color { Color(hex: hex, alpha: a) }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let top = h * 0.11, split = h * 0.56
            ZStack(alignment: .topLeading) {
                c(palette.bg)
                // Title bar, with the Export pill.
                c(palette.panel).frame(width: w, height: top)
                Capsule().fill(c(palette.text)).frame(width: w * 0.12, height: top * 0.5)
                    .offset(x: w * 0.84, y: top * 0.25)
                // Media, with a few items.
                c(palette.panel).frame(width: w * 0.22, height: split - top).offset(y: top)
                ForEach(0..<3) { i in
                    RoundedRectangle(cornerRadius: 1.5).fill(c(palette.video))
                        .frame(width: w * 0.08, height: h * 0.07)
                        .offset(x: w * 0.025, y: top + h * 0.06 + CGFloat(i) * h * 0.11)
                    Capsule().fill(c(palette.textDim, 0.7)).frame(width: w * 0.08, height: 2)
                        .offset(x: w * 0.12, y: top + h * 0.085 + CGFloat(i) * h * 0.11)
                }
                // The viewer: black, in every theme.
                Color.black.frame(width: w * 0.42, height: split - top - h * 0.12)
                    .offset(x: w * 0.29, y: top + h * 0.05)
                Circle().fill(c(palette.text)).frame(width: h * 0.05, height: h * 0.05)
                    .offset(x: w * 0.5 - h * 0.025, y: split - h * 0.065)
                // Inspector.
                c(palette.panel).frame(width: w * 0.22, height: split - top).offset(x: w * 0.78, y: top)
                ForEach(0..<3) { i in
                    Capsule().fill(c(palette.ink, 0.12)).frame(width: w * 0.16, height: 2)
                        .offset(x: w * 0.81, y: top + h * 0.08 + CGFloat(i) * h * 0.09)
                }
                // Timeline: ruler, lanes and clips, and the playhead.
                c(palette.panel).frame(width: w, height: h * 0.07).offset(y: split)
                ForEach(0..<3) { i in
                    c(palette.lane).frame(width: w, height: h * 0.1).offset(y: split + h * 0.09 + CGFloat(i) * h * 0.12)
                }
                ForEach(Array([(0.04, 0.2), (0.25, 0.28), (0.54, 0.16)].enumerated()), id: \.offset) { _, clip in
                    RoundedRectangle(cornerRadius: 2).fill(c(palette.video))
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(c(palette.clipStroke)))
                        .frame(width: w * clip.1, height: h * 0.1)
                        .offset(x: w * clip.0, y: split + h * 0.09)
                    RoundedRectangle(cornerRadius: 2).fill(c(palette.audio))
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(c(palette.clipStroke)))
                        .frame(width: w * clip.1, height: h * 0.1)
                        .offset(x: w * clip.0, y: split + h * 0.21)
                }
                RoundedRectangle(cornerRadius: 2).fill(c(palette.audio))
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(c(palette.clipStroke)))
                    .frame(width: w * 0.66, height: h * 0.1)
                    .offset(x: w * 0.04, y: split + h * 0.33)
                c(palette.accent).frame(width: 1.5, height: h - split).offset(x: w * 0.36, y: split)
            }
        }
    }
}

// MARK: Shortcuts

/// Listens for the next key press while a shortcut is being changed.
@MainActor
private final class ShortcutRecorder: ObservableObject {
    @Published var note: String?
    private var monitor: Any?
    private var noteTimer: Timer?

    func start(_ action: ShortcutAction) {
        stop()
        ShortcutStore.shared.recording = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, let action = ShortcutStore.shared.recording else { return e }
                // Escape cancels.
                if let combo = KeyCombo(event: e) {
                    if let taken = ShortcutStore.shared.set(action, to: combo) {
                        self.show("\(combo.display) 原先分配给“\(taken.title)”，现已从“\(taken.title)”移除。")
                    }
                }
                self.stop()
                return nil
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        ShortcutStore.shared.recording = nil
    }

    private func show(_ s: String) {
        note = s
        noteTimer?.invalidate()
        noteTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.note = nil }
        }
    }
}

private struct ShortcutSettings: View {
    @ObservedObject var keys = ShortcutStore.shared
    @StateObject private var recorder = ShortcutRecorder()
    @State private var search = ""

    /// The skimming choice under Play / Pause shows with it, and for searches about skimming.
    private var showsSkim: Bool {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return matches(.playPause) || (!q.isEmpty && ["skim", "playhead", "space", "浏览", "播放头", "空格"].contains { $0.hasPrefix(q) || q.hasPrefix($0) })
    }

    private func matches(_ a: ShortcutAction) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        return a.title.lowercased().contains(q) || keys.combos(a).contains { $0.display.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
              VStack(alignment: .leading, spacing: 0) {
                PageTitle("快捷键")
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                    TextField("搜索快捷键", text: $search)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.field))
                .padding(.bottom, 16)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(ShortcutAction.Group.allCases, id: \.self) { group in
                        let actions = ShortcutAction.allCases.filter { $0.group == group && matches($0) }
                        let skim = group == .playback && showsSkim
                        if !actions.isEmpty || skim {
                            VStack(alignment: .leading, spacing: 4) {
                                SectionLabel(text: group.rawValue).padding(.leading, 10)
                                VStack(spacing: 0) {
                                    if skim && !actions.contains(.playPause) { SkimPlayRow() }
                                    ForEach(actions) { a in
                                        ShortcutRow(action: a, keys: keys, recorder: recorder)
                                        if a == .playPause, skim { SkimPlayRow() }
                                    }
                                }
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.field))
                            }
                        }
                    }
                }
              }
              .padding(.horizontal, 24)
              .padding(.vertical, 16)
            }

            Divider().overlay(Theme.stroke)
            HStack {
                Text(recorder.note ?? (keys.recording != nil ? "请按下新的快捷键，或按 Esc 取消。" : "点击快捷键即可修改，右键点击查看更多选项。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(recorder.note != nil ? Theme.text : Theme.textDim)
                    .lineLimit(2)
                Spacer()
                PillButton(title: "恢复默认设置", prominent: false) {
                    recorder.stop()
                    keys.resetAll()
                }
                .disabled(keys.changed.isEmpty)
            }
            .padding(.horizontal, 24)
            .frame(height: 52)
        }
        .onDisappear { recorder.stop() }
    }
}

/// Under Play / Pause: where space plays from while skimming.
private struct SkimPlayRow: View {
    @AppStorage(EditorModel.playFromSkimmerKey) private var fromSkimmer = true

    var body: some View {
        HStack(spacing: 8) {
            Text("↳  浏览时播放起始位置")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textDim)
            Spacer()
            SegmentedChoice(options: [(false, "播放头"), (true, "浏览指针")], selection: $fromSkimmer)
        }
        .padding(.leading, 24)
        .padding(.trailing, 12)
        .frame(height: 34)
    }
}

private struct ShortcutRow: View {
    let action: ShortcutAction
    @ObservedObject var keys: ShortcutStore
    @ObservedObject var recorder: ShortcutRecorder
    @State private var hovering = false

    private var recording: Bool { keys.recording == action }

    var body: some View {
        HStack(spacing: 8) {
            Text(action.title)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.text)
            if keys.isChanged(action) {
                Circle().fill(Theme.accent).frame(width: 5, height: 5).help("已修改默认快捷键")
            }
            Spacer()
            if recording {
                Text("请按键…")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(Capsule().fill(Theme.accent.opacity(0.25)))
                    .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.8)))
            } else if keys.combos(action).isEmpty {
                Text("无").font(.system(size: 11.5)).foregroundStyle(Theme.textFaint)
            } else {
                HStack(spacing: 4) {
                    ForEach(keys.combos(action), id: \.self) { KeyCap(text: $0.display) }
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.ink.opacity(hovering || recording ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { recording ? recorder.stop() : recorder.start(action) }
        .contextMenu {
            Button("更改快捷键") { recorder.start(action) }
            Button("移除快捷键") { keys.clear(action) }
                .disabled(keys.combos(action).isEmpty)
            Button("恢复默认 (\(action.defaults.map(\.display).joined(separator: ", ")))") { keys.reset(action) }
                .disabled(!keys.isChanged(action))
        }
    }
}

private struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.ink.opacity(0.1)))
    }
}

// MARK: Magic

private struct MagicSettings: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var server = MCPServer.shared
    @ObservedObject var connect = AgentConnect.shared
    @AppStorage("magicEnabled") private var magicEnabled = true
    @AppStorage("magicShowWork") private var showWork = true
    @ObservedObject var ai = MagicAgent.shared



    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            PageTitle("魔法剪辑")
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "魔法剪辑")
                    VStack(spacing: 0) {
                        ToggleRow(title: "启用魔法剪辑",
                                  note: "魔法剪辑可为你自动完成剪辑：在本机快速生成剪辑，或让 Claude、ChatGPT、Gemini 根据你的描述完成编辑。关闭后会隐藏顶部“魔法”按钮。",
                                  isOn: $magicEnabled, boxed: false)
                        Divider().overlay(Theme.stroke)
                        ToggleRow(title: "展示剪辑过程动画",
                                  note: "观看虚拟光标在时间线上完成剪辑。关闭后，剪辑结果会一步直接生效（同样支持撤销）。",
                                  isOn: $showWork, boxed: false)
                            .disabled(!magicEnabled)
                            .opacity(magicEnabled ? 1 : 0.4)
                    }
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.field))
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        SectionLabel(text: "AI")
                        Spacer()
                        SectionLabel(text: "在魔法中显示").padding(.trailing, 14)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(MagicAgent.Tab.allCases.enumerated()), id: \.element) { i, tab in
                            if i > 0 { Divider().overlay(Theme.stroke).padding(.leading, 58) }
                            AIRow(tab: tab, ai: ai, connect: connect, magicEnabled: magicEnabled)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.field))
                    Text("已连接的应用直接使用你现有的账号订阅，无需 API Key。断开连接后，Editroom 将停止响应对应应用的魔法剪辑和外部 MCP 编辑请求。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "从其他应用编辑")
                    ToggleRow(title: "允许 AI 应用在 Editroom 中编辑",
                              note: server.enabled
                                ? "开启：已连接的应用可使用专属光标在此编辑，所有更改均可撤销。仅限此 Mac 上的本地应用连接。"
                                : "关闭：外部应用无法连接 Editroom，魔法剪辑仅在本机运行。",
                              isOn: $server.enabled)
                    OwnAgentRow(enabled: server.enabled)
                    if let problem = server.problem, server.enabled {
                        Text(problem).font(.system(size: 11.5)).foregroundStyle(Color(hex: 0xE5735C))
                    }
                    // Only agents that have done something in the last minute.
                    TimelineView(.periodic(from: .now, by: 5)) { context in
                        let active = server.clients.values.filter { context.date.timeIntervalSince($0.lastSeen) < 60 }
                        if !active.isEmpty {
                            HStack(spacing: 10) {
                                Text("正在工作：").font(.system(size: 11.5)).foregroundStyle(Theme.textDim)
                                ForEach(active.sorted { $0.lastSeen > $1.lastSeen }) { c in
                                    HStack(spacing: 5) {
                                        Circle().fill(Color(nsColor: MCPTools.color(for: c.name))).frame(width: 7, height: 7)
                                        Text(c.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.text)
                                    }
                                }
                            }
                        }
                    }
                }
            }
          }
          .padding(.horizontal, 24)
          .padding(.vertical, 16)
        }
        .onAppear { connect.refresh() }
        // Back from Claude or ChatGPT: see what changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            connect.refresh()
        }
    }
}

/// For AI apps without a Connect button: one prompt to paste into them, which they follow to connect and start.
private struct OwnAgentRow: View {
    let enabled: Bool
    @State private var copied = false

    private var prompt: String {
        let launcher = Bundle.main.executablePath ?? "/Applications/Editroom.app/Contents/MacOS/Editroom"
        return """
        Connect to Editroom, the video editor on my Mac, and edit only through its MCP tools (never screenshots or clicks). \
        Its MCP server runs as the command "\(launcher)" with the argument --mcp (stdio; it opens Editroom when needed), \
        or at \(MCPServer.endpoint) (Streamable HTTP) while Editroom is open. Add it to your MCP settings as "editroom" \
        (or use the entry if it's already there). Until its tools appear in a new session, call the address directly. \
        Then call get_project and list_media, and follow the instructions Editroom sends when you connect.
        """
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("连接其他 AI 应用").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text("在使用其他 AI 应用？拷贝此提示词并粘贴到该应用中，它会自动完成连接并开始剪辑。")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(prompt, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            } label: {
                // Always as wide as "Copy Prompt", so the note beside it doesn't rewrap when it says "Copied".
                ZStack {
                    Text("拷贝提示词").hidden()
                    Text(copied ? "已拷贝" : "拷贝提示词")
                }
            }
            .controlSize(.small)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.field))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

private struct ToggleRow: View {
    let title: String
    let note: String
    @Binding var isOn: Bool
    /// In its own box; false when it shares one with other rows.
    var boxed = true

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                // Small, like the rest of Editroom's controls (the standard switch looks oversized here).
                .controlSize(.small)
                .tint(Theme.accent)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(boxed ? Theme.field : .clear))
    }
}

/// An AI (or Local): whether it's connected, said by its name with a link to change it, and whether the Magic
/// button shows it. Shown and not yet connected, its tab in the Magic button walks through connecting.
private struct AIRow: View {
    let tab: MagicAgent.Tab
    @ObservedObject var ai: MagicAgent
    @ObservedObject var connect: AgentConnect
    let magicEnabled: Bool

    private var state: AgentConnect.State {
        guard let kind = tab.kind else { return .connected }
        // Claude through the Claude app or Claude Code: connected either way.
        if kind == .claude, connect.states[.claudeCode] == .connected, connect.states[.claude] != .connected,
           connect.states[.claude] != .waiting { return .connected }
        return connect.states[kind.app] ?? .ready
    }

    var body: some View {
        let shown = ai.shownTabs, on = shown.contains(tab)
        HStack(spacing: 12) {
            Group {
                if let kind = tab.kind {
                    AppLogo(kind: kind, size: 32).opacity(state == .missing ? 0.5 : 1)
                } else {
                    Image(systemName: "apple.logo").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                        .frame(width: 32, height: 32)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.well))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tab.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    if tab.kind != nil { badge }
                }
                detail
            }
            Spacer(minLength: 12)
            // The one thing to set here. The last one showing stays.
            Toggle("", isOn: Binding(get: { on }, set: { want in
                ai.shownTabs = want ? MagicAgent.Tab.allCases.filter { shown.contains($0) || $0 == tab } : shown.filter { $0 != tab }
            }))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .tint(Theme.accent)
            .disabled(!magicEnabled || (on && shown.count == 1))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    /// Connected: a green dot. Otherwise a quiet word or two.
    @ViewBuilder private var badge: some View {
        if state == .connected {
            Circle().fill(Color(hex: 0x7FC48A)).frame(width: 7, height: 7).help("已连接")
        } else {
            Text(state == .missing ? "未安装" : "未连接")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.textDim)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Theme.ink.opacity(0.07)))
        }
    }

    /// What it goes through, and the one thing to do about its connection, as a link.
    @ViewBuilder private var detail: some View {
        if let kind = tab.kind {
            let via = kind == .claude ? "Claude 应用" : kind == .gemini ? "Antigravity" : "ChatGPT 应用中的 Codex"
            HStack(spacing: 4) {
                switch state {
                case .missing:
                    link("获取 \(kind.app.title) 应用") { if let url = kind.app.download { NSWorkspace.shared.open(url) } }
                case .working:
                    note("请稍候…")
                case .waiting:
                    note("请在 Claude 应用中点击“安装”以完成 ·")
                    link("取消") { connect.cancelWaiting() }
                case .failed(let why):
                    Text(why).font(.system(size: 11.5)).foregroundStyle(Color(hex: 0xE5735C)).lineLimit(2)
                    link("重试") { connect.connect(kind.app) }
                case .connected where kind == .gemini && !ai.runnable(.gemini):
                    note("如需在魔法剪辑中使用，请")
                    link("安装 Antigravity CLI") {
                        if let url = URL(string: "https://antigravity.google/product/antigravity-cli") { NSWorkspace.shared.open(url) }
                    }
                case .connected:
                    note("通过 \(via) ·")
                    link("断开连接") { connect.disconnect(kind == .claude && connect.states[.claude] != .connected ? .claudeCode : kind.app) }
                case .ready:
                    note("通过 \(via) 使用你的 \(kind == .gemini ? "Google" : kind.name) 订阅 ·")
                    link("连接") {
                        // Connecting an app means letting AI apps in.
                        if !MCPServer.shared.enabled { MCPServer.shared.enabled = true }
                        connect.connect(kind.app)
                    }
                }
            }
        } else {
            note("Apple 智能，本地运行")
        }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.system(size: 11.5)).foregroundStyle(Theme.textDim).lineLimit(1)
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.text).underline()
        }
        .buttonStyle(.plain)
    }
}

// MARK: Updates

/// Which version this is, and checking for new ones (Updates).
private struct UpdateSettings: View {
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
    @ObservedObject private var updates = Updates.shared
    private var checked: String {
        guard let d = updates.lastCheck else { return "从未" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            PageTitle("更新")
            VStack(alignment: .leading, spacing: 16) {
                Card(title: "软件更新") {
                    VStack(alignment: .leading, spacing: 12) {
                        Row(name: "已安装版本", value: "\(version) (\(build))")
                        Row(name: "中文版本开发者", value: "VVLANG")
                        Row(name: "上次检查", value: checked)
                        Divider().overlay(Theme.stroke)
                        Toggle("自动检查更新", isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 }))
                            .toggleStyle(.checkbox)
                            // The grey it's always had: the accent is lighter on Light, for alerts' main buttons.
                            .tint(Color(red: 0.557, green: 0.557, blue: 0.541))
                            .font(.system(size: 12))
                            .disabled(!updates.running)
                        PillButton(title: "检查更新…", prominent: false) { updates.check() }
                            .disabled(!updates.canCheck)
                        if !updates.running {
                            Text("此构建版本未启用自动更新检查。")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textFaint)
                        }
                    }
                }
                Card(title: "发布说明") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("你可以在 GitHub 发布页查看汉化版的各个版本更新记录并下载最新 DMG 安装包。")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                        PillButton(title: "查看 GitHub Releases", prominent: false) {
                            NSWorkspace.shared.open(URL(string: "https://github.com/vvlang/Editroom-zh/releases")!)
                        }
                    }
                }
                Card(title: "版权信息") {
                    VStack(alignment: .leading, spacing: 6) {
                        Row(name: "中文版本开发者", value: "VVLANG")
                        Text("Copyright © 2026 VVLANG. 基于开源项目 Editroom (MIT License) 构建，内置 FFmpeg (LGPL 2.1+)。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
          }
          .padding(.horizontal, 24)
          .padding(.vertical, 16)
        }
    }

    private struct Card<Content: View>: View {
        let title: String
        @ViewBuilder let content: Content
        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.field))
        }
    }

    private struct Row: View {
        let name: String
        let value: String
        var body: some View {
            HStack(spacing: 8) {
                Text(name).foregroundStyle(Theme.textDim)
                Text(value).foregroundStyle(Theme.text).textSelection(.enabled)
            }
            .font(.system(size: 12.5))
        }
    }
}
