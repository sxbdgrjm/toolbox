import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 闹钟模块

struct AlarmView: View {
    @ObservedObject var store: AlarmStore
    let theme: ThemeTokens
    var onNotify: (String) -> Void = { _ in }
    var onHideForPicker: () -> Void = {}
    var onShow: () -> Void = {}

    @State private var editorAlarm: Alarm?
    @State private var editorIsNew = false

    private let alarmTint = Color(hex: 0xF97316)
    private let previewExpandPresets: Bool

    init(
        store: AlarmStore,
        theme: ThemeTokens,
        onNotify: @escaping (String) -> Void = { _ in },
        onHideForPicker: @escaping () -> Void = {},
        onShow: @escaping () -> Void = {},
        previewEditing: Bool = false,
        previewAlarm: Alarm? = nil,
        previewExpandPresets: Bool = false
    ) {
        _store = ObservedObject(wrappedValue: store)
        self.theme = theme
        self.onNotify = onNotify
        self.onHideForPicker = onHideForPicker
        self.onShow = onShow
        self.previewExpandPresets = previewExpandPresets
        if previewEditing {
            _editorAlarm = State(initialValue: previewAlarm ?? Alarm())
            _editorIsNew = State(initialValue: true)
        }
    }

    var body: some View {
        if let alarm = editorAlarm {
            AlarmEditorView(
                initial: alarm,
                isNew: editorIsNew,
                theme: theme,
                onHideForPicker: onHideForPicker,
                onShow: onShow,
                onNotify: onNotify,
                previewExpandPresets: previewExpandPresets,
                onSave: { saved in
                    if editorIsNew {
                        store.add(saved)
                    } else {
                        store.update(saved)
                    }
                    editorAlarm = nil
                    onNotify("已保存闹钟")
                },
                onDelete: { target in
                    store.delete(id: target.id)
                    editorAlarm = nil
                    onNotify("已删除闹钟")
                },
                onCancel: {
                    editorAlarm = nil
                }
            )
        } else {
            list
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                SectionHeader(title: "闹钟", theme: theme, systemImage: "alarm")
                Spacer(minLength: 0)
                Text("\(store.alarms.count)")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.tertiaryText)
                PillButton(title: "新建", theme: theme, systemImage: "plus", prominent: true) {
                    editorIsNew = true
                    editorAlarm = Alarm()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: 8) {
                    if store.alarms.isEmpty {
                        emptyState
                    } else {
                        ForEach(store.sortedAlarms) { alarm in
                            AlarmRowView(
                                alarm: alarm,
                                theme: theme,
                                onToggle: { enabled in
                                    store.setEnabled(id: alarm.id, enabled: enabled)
                                    onNotify(enabled ? "闹钟已开启" : "闹钟已关闭")
                                },
                                onEdit: {
                                    editorIsNew = false
                                    editorAlarm = alarm
                                },
                                onTest: {
                                    AlarmCenter.shared.testFire(alarm)
                                },
                                onDelete: {
                                    store.delete(id: alarm.id)
                                    onNotify("已删除闹钟")
                                }
                            )
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            IconTile(symbol: "alarm.fill", tint: alarmTint, theme: theme, size: 40)
                .padding(.bottom, 2)
            Text("还没有闹钟")
                .font(.system(size: 12, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
            Text("支持倒计时、指定日期与每周循环；到点从右上角滑出弹窗。")
                .font(.system(size: 10, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 240)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }
}

// MARK: - 列表行

private struct AlarmRowView: View {
    let alarm: Alarm
    let theme: ThemeTokens
    let onToggle: (Bool) -> Void
    let onEdit: () -> Void
    let onTest: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    private let tint = Color(hex: 0xF97316)

    var body: some View {
        HStack(spacing: 9) {
            IconTile(symbol: "alarm.fill", tint: tint, theme: theme, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(verbatim: alarm.title.isEmpty ? L10n.t("闹钟") : alarm.title)
                        .font(.system(size: 12.5, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                    if !alarm.isEnabled {
                        TagChip(text: "关闭", theme: theme, tint: theme.tertiaryText)
                    }
                }
                Text("\(alarm.modeSubtitle) · \(alarm.nextFireText)")
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 2) {
                Toggle("", isOn: Binding(get: { alarm.isEnabled }, set: onToggle))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                HStack(spacing: 1) {
                    IconActionButton(symbol: "bell.badge", theme: theme, size: 19, help: "试响", action: onTest)
                    IconActionButton(symbol: "pencil", theme: theme, size: 19, help: "编辑", action: onEdit)
                    IconActionButton(symbol: "trash", theme: theme, size: 19, help: "删除", action: onDelete)
                }
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)
                .animation(.easeOut(duration: 0.12), value: hovering)
            }
        }
        .padding(9)
        .cardSurface(theme, radius: 12)
        .onHover { hovering = $0 }
    }
}

// MARK: - 编辑器

struct AlarmEditorView: View {
    @State private var alarm: Alarm
    @State private var presetsExpanded = false
    @State private var validationMessage: String?
    @State private var mainImagePreview: NSImage?
    @State private var backgroundImagePreview: NSImage?
    let isNew: Bool
    let theme: ThemeTokens
    var onHideForPicker: () -> Void
    var onShow: () -> Void
    var onNotify: (String) -> Void
    var previewExpandPresets: Bool = false
    var onSave: (Alarm) -> Void
    var onDelete: (Alarm) -> Void
    var onCancel: () -> Void

    init(
        initial: Alarm,
        isNew: Bool,
        theme: ThemeTokens,
        onHideForPicker: @escaping () -> Void,
        onShow: @escaping () -> Void,
        onNotify: @escaping (String) -> Void,
        previewExpandPresets: Bool = false,
        onSave: @escaping (Alarm) -> Void,
        onDelete: @escaping (Alarm) -> Void,
        onCancel: @escaping () -> Void
    ) {
        let normalized = initial.normalized()
        _alarm = State(initialValue: normalized)
        _mainImagePreview = State(initialValue: AlarmImageLoader.shared.cachedImage(
            path: normalized.mainImagePath,
            maxPixel: 256
        ))
        _backgroundImagePreview = State(initialValue: AlarmImageLoader.shared.cachedImage(
            path: normalized.background.kind == .image ? normalized.background.imagePath : nil,
            maxPixel: 512
        ))
        self.isNew = isNew
        self.theme = theme
        self.onHideForPicker = onHideForPicker
        self.onShow = onShow
        self.onNotify = onNotify
        self.previewExpandPresets = previewExpandPresets
        _presetsExpanded = State(initialValue: previewExpandPresets)
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            HairlineDivider(theme: theme)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let validationMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text(validationMessage)
                                .font(.system(size: 10, design: theme.fontDesign))
                            Spacer(minLength: 0)
                            Button("顺延到明天") {
                                rollToTomorrow()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.accent)
                        }
                        .foregroundStyle(Color.orange)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.orange.opacity(0.12))
                        )
                    }
                    previewCard
                    modeCard
                    timeCard
                    contentCard
                    backgroundCard
                    mainImageCard
                    soundCard
                    footerRow
                }
                .padding(12)
            }
            .scrollIndicators(.never)
        }
        .task(id: alarm.mainImagePath) {
            mainImagePreview = await AlarmImageLoader.shared.load(path: alarm.mainImagePath, maxPixel: 256)
        }
        .task(id: activeBackgroundImagePath) {
            backgroundImagePreview = await AlarmImageLoader.shared.load(path: activeBackgroundImagePath, maxPixel: 512)
        }
    }

    private var activeBackgroundImagePath: String? {
        alarm.background.kind == .image ? alarm.background.imagePath : nil
    }

    private var header: some View {
        HStack(spacing: 8) {
            IconActionButton(symbol: "chevron.left", theme: theme, size: 26, help: "返回列表") {
                onCancel()
            }
            Text(isNew ? "新建闹钟" : "编辑闹钟")
                .font(.system(size: 14, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.primaryText)
            Spacer(minLength: 0)
            PillButton(title: "保存", theme: theme, systemImage: "checkmark", prominent: true) {
                saveTapped()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
    }

    // MARK: 模式

    private var modeCard: some View {
        card("类型", symbol: "timer") {
            Picker("", selection: $alarm.mode) {
                ForEach(AlarmMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(alarm.mode == .countdown ? "从现在开始倒计时" : "指定日期时间，可加每周循环")
                .font(.system(size: 9.5, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
        }
    }

    // MARK: 时间

    private var timeCard: some View {
        card("时间", symbol: "clock") {
            if alarm.mode == .countdown {
                stepperInputRow("时", value: countdownHours, range: 0...23, unit: "小时")
                stepperInputRow("分", value: countdownMinutes, range: 0...59, unit: "分")
                stepperInputRow("秒", value: countdownSeconds, range: 0...59, unit: "秒")
                Text(L10n.format("共 %lld 秒 · 可直接输入数字", max(alarm.countdownSeconds, 0)))
                    .font(.system(size: 9, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
            } else {
                Text("重复")
                    .font(.system(size: 10, weight: .medium, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)

                HStack(spacing: 5) {
                    ForEach(AlarmWeekday.displayOrder, id: \.self) { weekday in
                        weekdayChip(weekday)
                    }
                    Spacer(minLength: 0)
                    Text(AlarmWeekday.repeatText(alarm.repeatWeekdays))
                        .font(.system(size: 9, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                }

                if alarm.repeatWeekdays.isEmpty {
                    DatePicker(
                        "",
                        selection: $alarm.scheduledDate,
                        displayedComponents: [.date]
                    )
                    .labelsHidden()
                    .datePickerStyle(.compact)
                } else {
                    Text("按星期循环，日期自动计算，不需要选择日期")
                        .font(.system(size: 9, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                }

                stepperInputRow("时", value: scheduledHour, range: 0...23, unit: "点")
                stepperInputRow("分", value: scheduledMinute, range: 0...59, unit: "分")
            }
        }
    }

    // MARK: 标题内容

    private var contentCard: some View {
        card("弹窗内容", symbol: "text.bubble") {
            field("标题", text: $alarm.title, placeholder: "闹钟")
            field("内容", text: $alarm.content, placeholder: "到点显示的一句话（可留空）")
        }
    }

    // MARK: 背景

    private var backgroundCard: some View {
        card("弹窗背景", symbol: "photo") {
            Picker("", selection: $alarm.background.kind) {
                ForEach(AlarmBackgroundKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch alarm.background.kind {
            case .gradient:
                HStack(spacing: 12) {
                    colorRow("上", binding: colorBinding(\.background.topHex))
                    colorRow("下", binding: colorBinding(\.background.bottomHex))
                }
            case .solid:
                HStack(spacing: 12) {
                    colorRow("颜色", binding: colorBinding(\.background.topHex))
                }
            case .image:
                imageRow(title: "背景图", path: alarm.background.imagePath) {
                    pickImage { alarm.background.imagePath = $0 }
                } onClear: {
                    alarm.background.imagePath = nil
                }
            }
        }
    }

    // MARK: 主图

    private var mainImageCard: some View {
        card("主图", symbol: "photo.artframe") {
            HStack(spacing: 8) {
                if let path = alarm.mainImagePath {
                    Group {
                        if let image = mainImagePreview {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(theme.chipBackground)
                        }
                    }
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(theme.cardBorder, lineWidth: 0.5)
                    )
                    Text((path as NSString).lastPathComponent)
                        .font(.system(size: 9.5, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    PillButton(title: "更换", theme: theme) {
                        pickImage { alarm.mainImagePath = $0 }
                    }
                    PillButton(title: "移除", theme: theme) {
                        alarm.mainImagePath = nil
                    }
                } else {
                    Text("不选则显示闹钟图标")
                        .font(.system(size: 9.5, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                    Spacer(minLength: 4)
                    PillButton(title: "选择图片", theme: theme, systemImage: "photo") {
                        pickImage { alarm.mainImagePath = $0 }
                    }
                }
            }
        }
    }

    // MARK: 声音

    private var soundCard: some View {
        card("提示音", symbol: "speaker.wave.2") {
            // 预设提示音：点标题展开/折叠（不用 DisclosureGroup，避免面板非激活时点击无响应）
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(theme.tertiaryText)
                    .rotationEffect(.degrees(presetsExpanded ? 90 : 0))
                Text(L10n.format("预设提示音 · %lld 个", Alarm.soundPresets.count))
                    .font(.system(size: 10, weight: .medium, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                Spacer(minLength: 4)
                Text(currentSoundName)
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.14)) {
                    presetsExpanded.toggle()
                }
            }

            if presetsExpanded {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4),
                    spacing: 5
                ) {
                    ForEach(Alarm.soundPresets, id: \.self) { preset in
                        presetChip(preset)
                    }
                }
                .transition(.opacity.combined(with: .offset(y: -4)))
            }

            // 自定义音频（优先级高于预设）
            HStack(spacing: 6) {
                Text(customSoundName)
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                PillButton(title: "自定义音频", theme: theme, systemImage: "folder") {
                    pickAudio { alarm.soundPath = $0 }
                }
                if alarm.soundPath != nil {
                    PillButton(title: "清除", theme: theme) {
                        alarm.soundPath = nil
                    }
                }
            }

            Picker("", selection: $alarm.soundMode) {
                ForEach(AlarmSoundMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if alarm.soundMode == .periodic {
                stepperInputRow("间隔", value: Binding(
                    get: { max(alarm.periodicInterval, 1) },
                    set: { alarm.periodicInterval = $0 }
                ), range: 1...120, unit: "秒响一次")
            }

            Text("提示音按自己的循环/周期节奏播放，与弹窗停留时间无关；弹窗收起（到点或手动关闭）时停止提示音。")
                .font(.system(size: 9, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 底部

    private var previewCard: some View {
        card("弹窗预览", symbol: "rectangle.on.rectangle") {
            AlarmPopupPreview(
                alarm: alarm,
                theme: theme,
                accentHex: hexString(from: theme.accent)
            )
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 6) {
                Text("实际尺寸 368×168 · 按比例预览")
                    .font(.system(size: 9, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
                Spacer(minLength: 4)
                PillButton(title: "试响", theme: theme, systemImage: "bell.badge") {
                    AlarmCenter.shared.testFire(preparedAlarm())
                }
            }

            stepperInputRow("停留", value: Binding(
                get: { max(alarm.popupDuration, 3) },
                set: { alarm.popupDuration = $0 }
            ), range: 3...600, unit: "秒后自动收起")
        }
    }

    private var currentSoundName: String {
        if alarm.soundPath != nil {
            return (alarm.soundPath! as NSString).lastPathComponent
        }
        return alarm.soundPreset ?? "Glass（默认）"
    }

    private var customSoundName: String {
        if let path = alarm.soundPath {
            return L10n.format("自定义：%@", (path as NSString).lastPathComponent)
        }
        return "未选择自定义音频（使用预设）"
    }

    private func presetChip(_ name: String) -> some View {
        let selected = alarm.soundPath == nil && (alarm.soundPreset ?? "Glass") == name
        return Button {
            alarm.soundPreset = name
            alarm.soundPath = nil
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 7.5))
                Text(name)
                    .font(.system(size: 9, weight: .medium, design: theme.fontDesign))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? Color.white : theme.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4.5)
            .background(
                Capsule().fill(selected ? AnyShapeStyle(theme.accentFill) : AnyShapeStyle(theme.chipBackground))
            )
        }
        .buttonStyle(.plain)
        .help(L10n.format("使用预设提示音 %@", name))
    }

    private var footerRow: some View {
        HStack(spacing: 8) {
            PillButton(title: "试响", theme: theme, systemImage: "bell.badge") {
                AlarmCenter.shared.testFire(preparedAlarm())
            }
            Spacer(minLength: 0)
            if !isNew {
                PillButton(title: "删除", theme: theme, systemImage: "trash") {
                    onDelete(alarm)
                }
            }
        }
        .padding(.top, 2)
    }

    // MARK: 组件

    private func card<Content: View>(
        _ title: String,
        symbol: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: title, theme: theme, systemImage: symbol)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(theme, interactive: false)
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9.5, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: theme.fontDesign))
                .foregroundStyle(theme.primaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.fieldFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.cardBorder, lineWidth: 0.5)
                )
        }
    }

    private func stepperRow(
        _ label: String,
        value: Binding<Int>,
        range: ClosedRange<Int>,
        unit: String
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 10, weight: .medium, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .frame(width: 30, alignment: .leading)
            Stepper(value: value, in: range) {
                Text("\(value.wrappedValue) \(unit)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.primaryText)
            }
            .controlSize(.small)
            Spacer(minLength: 0)
        }
    }

    /// 数字输入 + 步进按钮：既可以直接敲数字，也可以用按钮微调。
    private func stepperInputRow(
        _ label: String,
        value: Binding<Int>,
        range: ClosedRange<Int>,
        unit: String
    ) -> some View {
        let clamped = clamping(value, to: range)
        return HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .medium, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .frame(width: L10n.effectiveLanguage == .en ? 32 : 22, alignment: .leading)

            TextField("0", value: clamped, format: .number)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(theme.primaryText)
                .multilineTextAlignment(.trailing)
                .frame(width: 40)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.fieldFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.cardBorder, lineWidth: 0.5)
                )

            Stepper("", value: clamped, in: range)
                .labelsHidden()
                .controlSize(.mini)

            Text(unit)
                .font(.system(size: 9.5, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)

            Spacer(minLength: 0)
        }
    }

    private func clamping(_ binding: Binding<Int>, to range: ClosedRange<Int>) -> Binding<Int> {
        Binding(
            get: { min(max(binding.wrappedValue, range.lowerBound), range.upperBound) },
            set: { binding.wrappedValue = min(max($0, range.lowerBound), range.upperBound) }
        )
    }

    private var scheduledHour: Binding<Int> {
        Binding(
            get: { Calendar.current.component(.hour, from: alarm.scheduledDate) },
            set: { alarm.scheduledDate = replacingTime(of: alarm.scheduledDate, hour: $0) }
        )
    }

    private var scheduledMinute: Binding<Int> {
        Binding(
            get: { Calendar.current.component(.minute, from: alarm.scheduledDate) },
            set: { alarm.scheduledDate = replacingTime(of: alarm.scheduledDate, minute: $0) }
        )
    }

    private func replacingTime(of date: Date, hour: Int? = nil, minute: Int? = nil) -> Date {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        if let hour { components.hour = hour }
        if let minute { components.minute = minute }
        components.second = 0
        return calendar.date(from: components) ?? date
    }

    private func weekdayChip(_ weekday: Int) -> some View {
        let selected = alarm.repeatDaysSet.contains(weekday)
        return Button {
            var set = alarm.repeatDaysSet
            if selected {
                set.remove(weekday)
            } else {
                set.insert(weekday)
            }
            alarm.repeatDaysSet = set
        } label: {
            Text(AlarmWeekday.shortName(weekday))
                .font(.system(size: 10, weight: .medium, design: theme.fontDesign))
                .foregroundStyle(selected ? Color.white : theme.secondaryText)
                .frame(width: 24, height: 24)
                .background(
                    Circle().fill(
                        selected ? AnyShapeStyle(theme.accentFill) : AnyShapeStyle(theme.chipBackground)
                    )
                )
        }
        .buttonStyle(.plain)
        .help(AlarmWeekday.label(weekday))
    }

    private func colorRow(_ label: String, binding: Binding<Color>) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 9.5, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
            ColorPicker("", selection: binding)
                .labelsHidden()
        }
    }

    private func imageRow(
        title: String,
        path: String?,
        onPick: @escaping () -> Void,
        onClear: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            if let path {
                Group {
                    if let image = backgroundImagePreview {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(theme.chipBackground)
                    }
                }
                .frame(width: 42, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text((path as NSString).lastPathComponent)
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                PillButton(title: "更换", theme: theme, systemImage: "photo", action: onPick)
                PillButton(title: "移除", theme: theme, action: onClear)
            } else {
                Text("未选择背景图（将使用渐变）")
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
                Spacer(minLength: 4)
                PillButton(title: "选择图片", theme: theme, systemImage: "photo", action: onPick)
            }
        }
    }

    // MARK: 绑定与工具

    private var countdownHours: Binding<Int> {
        Binding(
            get: { alarm.countdownSeconds / 3600 },
            set: { value in
                let minutes = (alarm.countdownSeconds % 3600) / 60
                let seconds = alarm.countdownSeconds % 60
                alarm.countdownSeconds = value * 3600 + minutes * 60 + seconds
            }
        )
    }

    private var countdownMinutes: Binding<Int> {
        Binding(
            get: { (alarm.countdownSeconds % 3600) / 60 },
            set: { value in
                let hours = alarm.countdownSeconds / 3600
                let seconds = alarm.countdownSeconds % 60
                alarm.countdownSeconds = hours * 3600 + value * 60 + seconds
            }
        )
    }

    private var countdownSeconds: Binding<Int> {
        Binding(
            get: { alarm.countdownSeconds % 60 },
            set: { value in
                let hours = alarm.countdownSeconds / 3600
                let minutes = (alarm.countdownSeconds % 3600) / 60
                alarm.countdownSeconds = hours * 3600 + minutes * 60 + value
            }
        )
    }

    private func colorBinding(_ keyPath: WritableKeyPath<Alarm, String>) -> Binding<Color> {
        Binding(
            get: { Color(hex: UInt32(alarm[keyPath: keyPath], radix: 16) ?? 0xF0568C) },
            set: { alarm[keyPath: keyPath] = hexString(from: $0) }
        )
    }

    private func hexString(from color: Color) -> String {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.black
        let red = Int(round(nsColor.redComponent * 255))
        let green = Int(round(nsColor.greenComponent * 255))
        let blue = Int(round(nsColor.blueComponent * 255))
        return String(format: "%02X%02X%02X", red, green, blue)
    }

    private func saveTapped() {
        let value = preparedAlarm()
        if value.mode == .scheduled, value.repeatWeekdays.isEmpty {
            let now = Date()
            if value.scheduledDate <= now {
                validationMessage = "所选时间已过，请改到未来时间，或点“顺延到明天”。"
                return
            }
        }
        validationMessage = nil
        onSave(value)
    }

    private func rollToTomorrow() {
        let calendar = Calendar.current
        let now = Date()
        // 保留用户原本设置的时 / 分 / 秒，只把日期改到明天；
        // 已经过期的闹钟不能以“当前时刻”为基准顺延（否则会变成明天此刻）。
        let time = calendar.dateComponents([.hour, .minute, .second], from: alarm.scheduledDate)
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            var components = calendar.dateComponents([.year, .month, .day], from: tomorrow)
            components.hour = time.hour
            components.minute = time.minute
            components.second = time.second
            if let date = calendar.date(from: components) {
                alarm.scheduledDate = date
            }
        }
        validationMessage = nil
    }

    private func preparedAlarm() -> Alarm {
        var value = alarm
        // 模型层统一合法范围（与导入 / 解码 / 存储共用同一套规则），避免界面显示与模型值不一致。
        value.normalizeInPlace()
        return value
    }

    // MARK: 文件选择

    private func pickImage(assign: @escaping (String) -> Void) {
        pickMedia(kind: .image, assign: assign)
    }

    private func pickAudio(assign: @escaping (String) -> Void) {
        pickMedia(kind: .audio, assign: assign)
    }

    /// 选择图片 / 音频：先复制到应用自身的 media 目录，再保存路径。
    /// 这样保存 / 导出的路径一定落在白名单内，运行时读取可以严格校验而不影响正常选文件。
    private func pickMedia(kind: AlarmMediaKind, assign: @escaping (String) -> Void) {
        onHideForPicker()
        DispatchQueue.main.async {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = kind == .image ? [.image] : [.audio]
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.prompt = "选择"
            NSApp.activate(ignoringOtherApps: true)
            var failureMessage: String?
            if panel.runModal() == .OK, let url = panel.url {
                do {
                    let imported = try AlarmMediaPolicy.importUserPickedFile(from: url, kind: kind)
                    assign(imported.path)
                } catch {
                    let detail = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    failureMessage = kind == .image ? L10n.format("图片未使用：%@", detail) : L10n.format("音频未使用：%@", detail)
                }
            }
            onShow()
            if let failureMessage {
                onNotify(failureMessage)
            }
        }
    }
}


// MARK: - 编辑页里的弹窗预览

private struct AlarmPopupPreview: View {
    let alarm: Alarm
    let theme: ThemeTokens
    let accentHex: String

    var body: some View {
        let config = AlarmPopupConfiguration(
            title: alarm.title.isEmpty ? "闹钟" : alarm.title,
            content: alarm.content,
            background: alarm.background,
            mainImagePath: alarm.mainImagePath,
            accentHex: accentHex
        )

        AlarmPopupView(config: config, onClose: {})
            .frame(width: 368, height: 168)
            .scaleEffect(0.78)
            .frame(width: 287, height: 131)
            .allowsHitTesting(false)
            .shadow(color: .black.opacity(0.16), radius: 8, x: 0, y: 3)
    }
}
