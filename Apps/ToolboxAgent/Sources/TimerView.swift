import SwiftUI

struct TimerView: View {
    let theme: ThemeTokens
    var onBecomeKey: () -> Void = {}

    @ObservedObject private var timer = TimerCenter.shared
    @State private var customMinutes: Int
    @FocusState private var minutesFocused: Bool

    private let presets = [1, 3, 5, 10, 15, 25, 45, 60]

    init(theme: ThemeTokens, onBecomeKey: @escaping () -> Void = {}) {
        self.theme = theme
        self.onBecomeKey = onBecomeKey
        _customMinutes = State(initialValue: max(1, Int(TimerCenter.shared.countdownConfigured / 60)))
    }

    var body: some View {
        VStack(spacing: 9) {
            Picker("", selection: Binding(
                get: { timer.mode },
                set: { timer.selectMode($0) }
            )) {
                ForEach(TimerCenter.Mode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            timeCard

            HStack(spacing: 8) {
                PillButton(
                    title: primaryTitle,
                    theme: theme,
                    systemImage: primarySymbol,
                    prominent: true
                ) {
                    onBecomeKey()
                    timer.toggleActive()
                }

                PillButton(title: "重置", theme: theme, systemImage: "arrow.counterclockwise") {
                    timer.resetActive()
                }

                if timer.mode == .stopwatch {
                    PillButton(
                        title: "计次",
                        theme: theme,
                        systemImage: "flag",
                        enabled: timer.stopwatchRunning
                    ) {
                        timer.recordLap()
                    }
                }

                Spacer(minLength: 0)

                Text("面板收起也继续计时")
                    .font(.system(size: 9, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
                    .lineLimit(1)
            }

            lowerCard

            Text(tipText)
                .font(.system(size: 9, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { onBecomeKey() }
        .onChange(of: customMinutes) { _, value in
            let clamped = min(max(value, 1), 600)
            if clamped != value {
                customMinutes = clamped
                return
            }
            timer.setCountdown(minutes: clamped)
        }
    }

    // MARK: 时间卡

    private var timeCard: some View {
        VStack(spacing: 5) {
            Text(timer.mode == .stopwatch ? timer.stopwatchText : timer.countdownText)
                .font(.system(size: 40, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.12), value: timer.tick)

            HStack(spacing: 6) {
                Text(subtitle)
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                Spacer(minLength: 4)
                Text(statusText)
                    .font(.system(size: 9, weight: .medium, design: theme.fontDesign))
                    .foregroundStyle(timer.activeRunning ? theme.accent : theme.tertiaryText)
            }

            if timer.mode == .countdown {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.chipBackground)
                        Capsule()
                            .fill(theme.accentFill)
                            .frame(width: max(proxy.size.width * timer.countdownProgress, timer.countdownRunning ? 4 : 0))
                    }
                }
                .frame(height: 4)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .cardSurface(theme, interactive: false)
    }

    private var subtitle: String {
        switch timer.mode {
        case .stopwatch:
            let count = timer.laps.count
            return count == 0 ? "正计时 · 点开始计时" : L10n.format("已计 %@ 圈", String(count))
        case .countdown:
            if timer.countdownRunning {
                return L10n.format("共 %@ · 到点弹窗提醒", timer.countdownTotalText)
            }
            if timer.countdownMissed {
                return L10n.format("已错过提醒 · 共 %@", timer.countdownTotalText)
            }
            if timer.countdownRemaining <= 0 {
                return L10n.format("已结束 · 共 %@", timer.countdownTotalText)
            }
            if timer.countdownRemaining < timer.countdownConfigured {
                return L10n.format("已暂停 · 共 %@", timer.countdownTotalText)
            }
            return L10n.format("共 %@ · 到点弹窗提醒", timer.countdownTotalText)
        }
    }

    private var statusText: String {
        if timer.activeRunning { return "计时中" }
        if timer.mode == .stopwatch {
            return timer.stopwatchElapsed > 0 ? "已暂停" : "未开始"
        }
        if timer.countdownMissed { return L10n.t("已错过提醒") }
        if timer.countdownRemaining <= 0 { return "已结束" }
        return timer.countdownRemaining < timer.countdownConfigured ? "已暂停" : "待开始"
    }

    private var primaryTitle: String {
        if timer.activeRunning { return "暂停" }
        switch timer.mode {
        case .stopwatch:
            return timer.stopwatchElapsed > 0 ? "继续" : "开始"
        case .countdown:
            if timer.countdownRemaining <= 0 { return "重新开始" }
            return timer.countdownRemaining < timer.countdownConfigured ? "继续" : "开始"
        }
    }

    private var primarySymbol: String {
        timer.activeRunning ? "pause.fill" : "play.fill"
    }

    private var tipText: String {
        switch timer.mode {
        case .stopwatch:
            return "切到「倒计时」可以设 1 分钟~10 小时；两种计时互相独立，切标签不会暂停。"
        case .countdown:
            return "面板收起后倒计时继续走，到点会从右上角滑入弹窗并响提示音；退出重开后按结束时间恢复剩余时间。"
        }
    }

    // MARK: 下方内容

    @ViewBuilder
    private var lowerCard: some View {
        if timer.mode == .stopwatch {
            lapsCard
        } else {
            presetsCard
        }
    }

    private var lapsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("计次")
                    .font(.system(size: 10, weight: .semibold, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                Spacer(minLength: 4)
                if !timer.laps.isEmpty {
                    Text(L10n.format("共 %lld 次", timer.laps.count))
                        .font(.system(size: 9, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                }
            }

            if timer.laps.isEmpty {
                Text("点「计次」记录每一圈；秒表在面板收起后也会继续走。")
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(timer.laps.indices).reversed(), id: \.self) { index in
                            lapRow(index: index, time: timer.laps[index])
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: 92)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(theme, interactive: false)
    }

    private func lapRow(index: Int, time: TimeInterval) -> some View {
        let previous = index > 0 ? timer.laps[index - 1] : 0
        let delta = max(0, time - previous)
        return HStack {
            Text(String(format: "#%02d", index + 1))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.tertiaryText)
                .frame(width: 32, alignment: .leading)
            Text("+\(TimerCenter.format(delta, tenths: true))")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(theme.secondaryText)
            Spacer(minLength: 4)
            Text(TimerCenter.format(time, tenths: true))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.primaryText)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(index == timer.laps.count - 1 ? theme.chipBackground : Color.clear)
        )
    }

    private var presetsCard: some View {
        let configLocked = timer.countdownConfigLocked
        let lockHint = configLocked ? L10n.t("运行或暂停中不能改总时长，先重置") : ""
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("快捷时长")
                    .font(.system(size: 10, weight: .semibold, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                Spacer(minLength: 4)
                Text("最长 10 小时")
                    .font(.system(size: 9, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4),
                spacing: 5
            ) {
                ForEach(presets, id: \.self) { minutes in
                    let selected = timer.countdownConfigured == TimeInterval(minutes * 60)
                    Button {
                        customMinutes = minutes
                        timer.setCountdown(minutes: minutes)
                    } label: {
                        Text(minutes >= 60 ? "1 时" : L10n.format("%@ 分", String(minutes)))
                            .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
                            .foregroundStyle(selected ? Color.white : theme.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule().fill(
                                    selected
                                        ? AnyShapeStyle(theme.accentFill)
                                        : AnyShapeStyle(theme.chipBackground)
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(configLocked)
                    .help(lockHint)
                }
            }

            HStack(spacing: 6) {
                Text("自定义")
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)

                TextField("5", value: $customMinutes, format: .number)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .frame(width: 38)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.fieldFill)
                    )
                    .focused($minutesFocused)
                    .onTapGesture { onBecomeKey() }
                    .disabled(configLocked)
                    .help(lockHint)

                Text("分钟")
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)

                Stepper("", value: $customMinutes, in: 1...600)
                    .labelsHidden()
                    .controlSize(.mini)
                    .disabled(configLocked)
                    .help(lockHint)

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(theme, interactive: false)
    }
}
