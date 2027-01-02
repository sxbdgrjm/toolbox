import AppKit
import Darwin
import Security
import SwiftUI

/// 无 GUI 冒烟测试：验证面板、主题、热键、权限查询，并离屏渲染预览图。
enum SelfTest {
    /// 关键测试因环境缺失被跳过时，默认视为自检失败；显式 `--allow-skip` 才放行（仍单独统计）。
    private static var allowSkip: Bool {
        CommandLine.arguments.contains("--allow-skip")
    }

    /// 本次 run 中被跳过的测试（name, reason）。
    @MainActor private static var skippedTests: [(name: String, reason: String)] = []

    /// 记录一次 SKIP：不算 PASS，是否放行由 run() 末尾根据 `--allow-skip` 统一判定。
    @MainActor
    @discardableResult
    private static func recordSkip(_ name: String, reason: String) -> Bool {
        skippedTests.append((name, reason))
        print("[selftest] SKIP: \(name) (\(reason))")
        return true
    }

    /// 源码所在仓库根目录（构建脚本以绝对路径编译，故可回退到 #filePath）；找不到返回 nil。
    private static func projectRoot() -> URL? {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // ToolboxAgent
            .deletingLastPathComponent() // Apps
            .deletingLastPathComponent() // repo root
        for root in [cwd, sourceRoot] {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("docs/plugins").path) {
                return root
            }
        }
        return nil
    }

    /// 自检专用隔离 defaults：独立 suite，作用域结束（deinit）时移除持久域，避免污染真实共享 defaults。
    private final class IsolatedDefaults {
        let suiteName: String
        let defaults: UserDefaults?

        init(_ label: String) {
            suiteName = "toolbox.selftest.\(label).\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: suiteName)
        }

        deinit {
            defaults?.removePersistentDomain(forName: suiteName)
        }
    }

    /// 列出目录下所有普通文件的相对路径（用于断言导出包内容）。
    private static func relativeFiles(under root: URL) -> [String] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: []
        ) else { return [] }
        let prefix = root.standardizedFileURL.path.hasSuffix("/")
            ? root.standardizedFileURL.path
            : root.standardizedFileURL.path + "/"
        var result: [String] = []
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: Set(keys)).isRegularFile) == true else { continue }
            let path = url.standardizedFileURL.path
            if path.hasPrefix(prefix) { result.append(String(path.dropFirst(prefix.count))) }
        }
        return result.sorted()
    }

    @MainActor
    static func run() -> Bool {
        // 自检不访问 Keychain：ad-hoc 重签后 ACL 授权弹窗会卡住无 GUI 进程
        setenv("TOOLBOX_DISABLE_KEYCHAIN", "1", 1)
        skippedTests = []
        var failedChecks: [String] = []
        var checkCount = 0
        func check(_ name: String, _ ok: Bool) {
            checkCount += 1
            if !ok { failedChecks.append(name) }
        }
        var passed = true

        let theme = ThemeTokens.tokens(for: .frosted)
        let size = theme.panelSize
        let panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size))
        let model = PanelModel()
        let actions = PanelActions()
        let previewData = previewStores()
        defer { try? FileManager.default.removeItem(at: previewData.directory) }
        let hosting = NSHostingView(
            rootView: PanelView(
                model: model,
                store: previewData.paste,
                launcherStore: previewData.launcher,
                aiStore: previewData.ai,
                pluginStore: previewData.plugin,
                actions: actions
            )
        )
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setContentSize(size)

        let hostAppName = HostPaths.appBundle.lastPathComponent
        let runningInUnifiedHelper = Bundle.main.bundlePath.contains("/Contents/Library/Helper/")
        print("[selftest] host app = \(hostAppName) (unified helper = \(runningInUnifiedHelper))")
        check("unified helper host", !(runningInUnifiedHelper && hostAppName != "Toolbox.app"))

        print("[selftest] panel.canBecomeKey = \(panel.canBecomeKey) (文本输入需要，点击才成为 key)")
        print("[selftest] panel.level = \(panel.level.rawValue)")
        print("[selftest] panel.size = \(panel.frame.size)")

        let manager = HotKeyManager()
        let status = manager.register(keyCode: 49, carbonModifiers: HotKeyManager.commandShift)
        print("[selftest] hotkey register status = \(status)")
        manager.unregister()

        print("[selftest] accessibility trusted = \(Permissions.isAccessibilityTrusted)")
        print("[selftest] templates = \(PasteStore().templates.count)")
        print("[selftest] themes = \(ThemeKind.allCases.map(\.displayName).joined(separator: ", "))")
        var weeklyAlarm = Alarm(title: "test", mode: .scheduled, scheduledDate: Date().addingTimeInterval(60), repeatWeekdays: [2, 3, 4, 5, 6])
        weeklyAlarm.isEnabled = true
        weeklyAlarm.refreshFireDate()
        print("[selftest] alarm weekday next fire = \(weeklyAlarm.fireDate.map { "\($0)" } ?? "nil")")
        print("[selftest] alarm repeat text = \(AlarmWeekday.repeatText(weeklyAlarm.repeatWeekdays))")

        hosting.layoutSubtreeIfNeeded()
        print("[selftest] hosting size = \(hosting.frame.size)")
        check("hosting size", hosting.frame.size == size)
        check("module drag and click", testModuleDrag(panel, model: model, actions: actions))
        model.home = HomeLayout()
        model.activeModule = nil

        check("ai conversation isolation", testAIConversationIsolation())
        check("ai retry isolation", testRetryIsolation())
        check("ai stream completion", testStreamCompletion())
        check("chat message migration", testChatMessageMigration())
        check("alarm past time", testAlarmPastTime())
        check("alarm update reschedule", testAlarmUpdateRescheduling())
        check("panel height range", testPanelHeightRange())
        check("paste outcome text", testPasteOutcomeText())
        check("baseURL validation", testBaseURLValidation())
        check("provider detection", testProviderDetection())
        check("keychain update policy", testKeychainUpdatePolicy())
        check("store schema migration", testStoreSchemaMigration())
        check("search endpoint normalization", testSearchEndpointNormalization())
        let prefs = IsolatedDefaults("layout")
        prefs.defaults?.set(["bad", "com.toolbox.ai", "com.toolbox.ai"], forKey: "module.home.order")
        var layout = HomeLayout(prefs.defaults)
        layout.togglePin(ModuleKind.timer.moduleID)
        layout.colors[ModuleKind.paste.moduleID] = "F0568C"
        let moved = layout.move(ModuleKind.paste.moduleID, to: ModuleKind.ai.moduleID)
        layout.save(prefs.defaults, notify: false)
        check("home layout", moved && layout == HomeLayout(prefs.defaults) &&
              layout.modules.prefix(3) == [.timer, .paste, .ai] &&
              layout.modules.count == ModuleKind.allCases.count &&
              !layout.move(ModuleKind.timer.moduleID, to: ModuleKind.ai.moduleID))
        var example = TextTemplate(title: "Test", content: "{{input:X}} {{input:X}} {{clipboard}} {{other}}")
        let old = try? JSONDecoder().decode(TextTemplate.self, from: JSONEncoder().encode(example))
        check("literal templates", old == example && TemplatePlan(example)?.render(values: [:], clipboard: nil) == example.content)
        example.isDynamic = true
        let plan = TemplatePlan(example)
        check("template expansion", plan?.fields == ["X"] && plan?.needsClipboard == true &&
              plan?.render(values: ["X": "{{time}}"], clipboard: "{{date}}") == "{{time}} {{time}} {{date}} {{other}}" &&
              plan?.render(values: ["X": "x"], clipboard: nil) == nil &&
              plan?.render(values: ["X": "x"], clipboard: String(repeating: "a", count: 1_048_576)) == nil)
        let screen = CGRect(x: -1440, y: 20, width: 1440, height: 880)
        let ball = CGRect(x: -66, y: 200, width: 56, height: 56)
        check("ball docking", BallDock.snapped(ball, in: screen)?.maxX == 0 &&
              BallDock.snapped(ball.offsetBy(dx: -1370, dy: 0), in: screen)?.minX == -1440 &&
              BallDock.snapped(ball.offsetBy(dx: -100, dy: 0), in: screen) == nil &&
              BallDock.next(.paste, in: [.paste, .ai], forward: false) == .ai &&
              BallDock.next(nil, in: [], forward: true) == nil)
        check("unit conversion", ConversionKind.length.convert(1, from: 3, to: 0) == 1000 &&
              ConversionKind.temperature.convert(32, from: 1, to: 0) == 0 &&
              ConversionKind.temperature.convert(0, from: 0, to: 1) == 32 &&
              ConversionKind.data.convert(1, from: 3, to: 1) == 1_048_576 &&
              ConversionKind.length.convert(.infinity, from: 1, to: 0) == nil)
        let recent = CalculationHistory()
        for n in 1...51 { recent.append(.init(expression: String(n), result: String(n))) }
        check("calculator history", recent.entries.count == 50 && recent.entries.first?.expression == "2")
        check("calculator percentage", testCalculatorPercentage())
        check("height migration", testHeightMigration())
        check("export excludes key", testExportExcludesKey())
        check("plugin protocol", testPluginProtocol())
        check("plugin layout and script", testPluginLayoutAndScript())
        check("plugin network policy", testPluginNetworkPolicy())
        check("plugin flow and upgrade", testPluginFlowAndUpgrade())
        check("plugin upgrade preserves values", testPluginUpgradePreservesValues())
        check("plugin export excludes values", testPluginExportExcludesValues())
        check("plugin archive extracted bytes", testArchiveExtractedByteCounts())
        check("open_path policy", testOpenPathPolicy())
        check("example plugins", testExamplePlugins())
        check("plugin package", testPluginPackage())
        check("native plugin runtime", testNativePluginRuntime())
        check("native restart detection", testNativeRestartDetection())
        check("update system", testUpdateSystem())
        check("update plugins/trust", testUpdatePlugins())
        check("update rollback missing snapshot", testUpdateRollbackMissingSnapshot())
        check("update rollback transaction", testUpdateRollbackTransaction())
        check("update rollback undo stages", testUpdateRollbackUndoStages())
        check("migration path conflicts", testMigrationPathConflicts())
        check("migration value safety", testMigrationValues())
        check("update transaction isolation", testTransactionIsolation())
        check("update signed bundle", testUpdateSignedBundle())
        check("github update parsing", testGitHubUpdateParsing())
        check("github update hardening", testGitHubUpdateHardening())
        check("beta update channel", testBetaUpdateChannel())
        check("github update fallback", testGitHubUpdateFallback())
        check("app log store", testAppLogStore())
        check("agent localization", testAgentLocalization())
        check("diagnostic privacy", testLogPrivacy())
        check("diagnostic switch and native events", testTraceSwitch())
        check("diagnostic nonblocking write", testAsyncTrace())
        check("diagnostic legacy lines", testLegacyLog())
        check("plugin HTTP deadline", testHTTPDeadline())
        check("diagnostic filters and copy", testLogFiltering())
        check("diagnostic concurrent requests", testDiagnosticConcurrency())
        check("shell executor", testShellExecutor())

        let previewFailures = renderPreviews()

        let skipped = skippedTests
        if !failedChecks.isEmpty {
            print("[selftest] failed checks: \(failedChecks.joined(separator: ", "))")
        }
        if !skipped.isEmpty {
            let detail = skipped.map { "\($0.name): \($0.reason)" }.joined(separator: "; ")
            if allowSkip {
                print("[selftest] SKIP allowed by --allow-skip (\(skipped.count)): \(detail)")
            } else {
                print("[selftest] FAIL: \(skipped.count) 个关键测试被跳过：\(detail)；如环境确实不具备条件，请显式加 --allow-skip")
            }
        }
        if !failedChecks.isEmpty || previewFailures > 0 || (!skipped.isEmpty && !allowSkip) {
            passed = false
        }
        let passedCount = max(0, checkCount - failedChecks.count - skipped.count)
        print("[selftest] summary: passed=\(passedCount) failed=\(failedChecks.count) skipped=\(skipped.count) previewsFailed=\(previewFailures) allowSkip=\(allowSkip)")
        return passed
    }
    @MainActor
    private static func testRetryIsolation() -> Bool {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = AIChatStore(fileURL: file)
        guard let b = store.activeID else { return false }
        store.append(role: .user, text: "B?", in: b)
        store.append(role: .assistant, text: "B!", in: b)
        let saved = store.active?.messages
        store.newConversation()
        guard let a = store.activeID else { return false }
        store.append(role: .user, text: "A?", in: a)
        guard let question = store.active?.messages.last,
              let partial = store.beginAssistantMessage(in: a) else { return false }
        store.updateMessage(in: a, id: partial, text: "half")
        store.finishMessage(in: a, id: partial, status: .failed)
        store.recordFailure(in: a, questionID: question.id, partialID: partial, message: "EOF")
        guard let retry = store.retryableFailure else { return false }
        store.select(b)
        guard store.retryableFailure == nil, !store.prepareRetry(retry),
              store.active?.messages == saved else { return false }
        store.select(a)
        guard store.prepareRetry(retry), !store.prepareRetry(retry),
              store.active?.messages == [question] else { return false }
        store.recordFailure(in: a, questionID: question.id, partialID: nil, message: "503")
        guard let noReply = store.retryableFailure else { return false }
        store.append(role: .user, text: "next", in: a)
        return !store.prepareRetry(noReply) && AIChatStore(fileURL: file).conversation(b)?.messages == saved
    }

    private static func testStreamCompletion() -> Bool {
        var progress = AIService.StreamProgress()
        let delta = progress.consume(#"data: {"choices":[{"delta":{"content":"partial"}}]}"#)
        guard delta?.0 == "partial" else { return false }
        do { try progress.validateEnd(); return false }
        catch AIError.incompleteStream {} catch { return false }
        var finishOnly = progress
        _ = finishOnly.consume(#"data: {"choices":[{"finish_reason":"stop"}]}"#)
        _ = progress.consume("data: [DONE]")
        do {
            try finishOnly.validateEnd()
            try progress.validateEnd()
            return progress.sawDone && !finishOnly.sawDone
        } catch { return false }
    }

    @MainActor
    private static func testAIConversationIsolation() -> Bool {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-selftest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = AIChatStore(fileURL: tmp)
        store.newConversation()
        guard let conversationA = store.activeID else {
            print("[selftest] AI isolation: no conversation")
            return false
        }

        store.newConversation()
        guard let conversationB = store.activeID else {
            print("[selftest] AI isolation: no second conversation")
            return false
        }

        store.append(role: .user, text: "在 A 里提问", in: conversationA)
        guard let assistantID = store.beginAssistantMessage(in: conversationA) else {
            print("[selftest] AI isolation: begin message failed")
            return false
        }

        // 模拟发送后立刻切到 B，再继续往 A 写流式内容
        store.select(conversationB)
        store.updateMessage(in: conversationA, id: assistantID, text: "A 的回复")
        store.finishMessage(in: conversationA, id: assistantID, status: .completed)

        let aText = store.conversation(conversationA)?.messages.last?.text ?? ""
        let bCount = store.conversation(conversationB)?.messages.count ?? -1
        let ok = aText == "A 的回复" && bCount == 0
        print("[selftest] AI isolation: A.last = \(aText), B.count = \(bCount) -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testChatMessageMigration() -> Bool {
        // 旧版本 JSON 没有 status 字段，解码后应补成 completed
        let legacy = #"{"id":"11111111-1111-1111-1111-111111111111","role":"assistant","text":"旧消息","date":700000000.0}"#
        guard let data = legacy.data(using: .utf8),
              let message = try? JSONDecoder().decode(ChatMessage.self, from: data)
        else {
            print("[selftest] chat migration: decode failed")
            return false
        }
        let ok = message.status == .completed && message.text == "旧消息"
        print("[selftest] chat migration: status = \(message.status.rawValue) -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testAlarmPastTime() -> Bool {
        var alarm = Alarm(
            title: "past",
            mode: .scheduled,
            scheduledDate: Date().addingTimeInterval(-3600),
            repeatWeekdays: []
        )
        alarm.isEnabled = true
        alarm.refreshFireDate()
        let ok = alarm.fireDate == nil
        print("[selftest] alarm past time: fireDate = \(String(describing: alarm.fireDate)) -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testAlarmUpdateRescheduling() -> Bool {
        // P1-01：调度字段（scheduledDate / repeatWeekdays / countdownSeconds）变化必须重算 fireDate；
        // 只改标题 / 背景 / 提示音时保留原 fireDate。
        let store = AlarmStore(loadsFromDisk: false)
        let now = Date()
        let calendar = Calendar.current

        // 1) 未来单次闹钟：改时间后 fireDate 必须跟到新时间
        var single = Alarm(
            title: "single",
            mode: .scheduled,
            scheduledDate: now.addingTimeInterval(3600),
            repeatWeekdays: []
        )
        single.isEnabled = true
        single.refreshFireDate(from: now)
        let originalSingleFire = single.fireDate
        store.add(single)
        let addedSingleFire = store.alarms.first { $0.id == single.id }?.fireDate
        let newSingleDate = now.addingTimeInterval(7200)
        var editedSingle = single
        editedSingle.scheduledDate = newSingleDate
        store.update(editedSingle)
        let updatedSingleFire = store.alarms.first { $0.id == single.id }?.fireDate
        let singleOK = originalSingleFire != nil
            && addedSingleFire == originalSingleFire
            && updatedSingleFire == newSingleDate
            && updatedSingleFire != originalSingleFire

        // 2) 重复闹钟：只改重复星期后 fireDate 必须重算到新星期
        //    选两个不同的未来星期几，避免“旧 fireDate 仍在未来”掩盖问题。
        let baseDay = calendar.startOfDay(for: now)
        let dayA = calendar.date(byAdding: .day, value: 2, to: baseDay) ?? baseDay
        let dayB = calendar.date(byAdding: .day, value: 4, to: baseDay) ?? baseDay
        var time = calendar.dateComponents([.year, .month, .day], from: baseDay)
        time.hour = 9
        time.minute = 30
        time.second = 0
        let nineThirty = calendar.date(from: time) ?? baseDay.addingTimeInterval(9 * 3600 + 30 * 60)
        let weekdayA = calendar.component(.weekday, from: dayA)
        let weekdayB = calendar.component(.weekday, from: dayB)
        var weekly = Alarm(
            title: "weekly",
            mode: .scheduled,
            scheduledDate: nineThirty,
            repeatWeekdays: [weekdayA]
        )
        weekly.isEnabled = true
        weekly.refreshFireDate(from: now)
        let expectedA = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: dayA)
        let expectedB = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: dayB)
        store.add(weekly)
        let oldWeeklyFire = store.alarms.first { $0.id == weekly.id }?.fireDate
        var editedWeekly = weekly
        editedWeekly.repeatWeekdays = [weekdayB]
        store.update(editedWeekly)
        let updatedWeeklyFire = store.alarms.first { $0.id == weekly.id }?.fireDate
        func near(_ a: Date?, _ b: Date?) -> Bool {
            guard let a, let b else { return false }
            return abs(a.timeIntervalSince(b)) < 2
        }
        let weeklyOK = oldWeeklyFire != nil
            && expectedA != nil
            && expectedB != nil
            && expectedA != expectedB
            && near(oldWeeklyFire, expectedA)
            && near(updatedWeeklyFire, expectedB)
            && updatedWeeklyFire != oldWeeklyFire

        // 3) 只改标题：fireDate 保留（不重排）
        guard let currentSingle = store.alarms.first(where: { $0.id == single.id }) else {
            print("[selftest] alarm update reschedule -> FAIL (missing single)")
            return false
        }
        var titleEdit = currentSingle
        titleEdit.title = "renamed"
        let fireBeforeTitleEdit = currentSingle.fireDate
        store.update(titleEdit)
        let afterTitleEdit = store.alarms.first { $0.id == single.id }
        let titleOK = fireBeforeTitleEdit != nil
            && afterTitleEdit?.title == "renamed"
            && afterTitleEdit?.fireDate == fireBeforeTitleEdit

        // 4) 倒计时：只改时长才重算；只改标题保留剩余时间
        var countdown = Alarm(title: "countdown", mode: .countdown, scheduledDate: now, repeatWeekdays: [])
        countdown.countdownSeconds = 300
        countdown.isEnabled = true
        store.add(countdown)
        let countdownFire = store.alarms.first { $0.id == countdown.id }?.fireDate
        var countdownTitleEdit = countdown
        countdownTitleEdit.title = "countdown renamed"
        store.update(countdownTitleEdit)
        let countdownAfterTitle = store.alarms.first { $0.id == countdown.id }?.fireDate
        let countdownTitleOK = countdownFire != nil && countdownAfterTitle == countdownFire
        var countdownLonger = countdown
        countdownLonger.countdownSeconds = 600
        let beforeLonger = Date()
        store.update(countdownLonger)
        let countdownAfterLonger = store.alarms.first { $0.id == countdown.id }?.fireDate
        let countdownLongerOK: Bool = {
            guard let fire = countdownAfterLonger, let oldFire = countdownFire else { return false }
            return abs(fire.timeIntervalSince(beforeLonger.addingTimeInterval(600))) < 5
                && fire.timeIntervalSince(oldFire) > 200
        }()

        let ok = singleOK && weeklyOK && titleOK && countdownTitleOK && countdownLongerOK
        print("[selftest] alarm update reschedule -> \(ok ? "OK" : "FAIL") (single=\(singleOK), weekly=\(weeklyOK), title=\(titleOK), countdownTitle=\(countdownTitleOK), countdownLonger=\(countdownLongerOK))")
        return ok
    }

    @MainActor
    private static func testPanelHeightRange() -> Bool {
        let defaultTheme = ThemeTokens.tokens(for: .frosted)
        let low = ThemeTokens.tokens(for: .frosted, panelHeight: 100)
        let high = ThemeTokens.tokens(for: .frosted, panelHeight: 2000)
        let ok = defaultTheme.panelSize.height == PanelMetrics.defaultHeight
            && low.panelSize.height == PanelMetrics.minHeight
            && high.panelSize.height == PanelMetrics.maxHeight
        print("[selftest] panel height: default = \(defaultTheme.panelSize.height), low = \(low.panelSize.height), high = \(high.panelSize.height) -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testPasteOutcomeText() -> Bool {
        let ok = PasteOutcome.pasted.statusText == "已粘贴"
            && PasteOutcome.copiedNoAccessibility.statusText.contains("已复制")
            && PasteOutcome.copiedEventFailed.statusText.contains("⌘V")
            && PasteOutcome.pasted.isPasted
            && !PasteOutcome.copiedNoAccessibility.isPasted
        print("[selftest] paste outcome texts -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testBaseURLValidation() -> Bool {
        let ok = AIConfig.normalizedBaseURL("api.deepseek.com") == "https://api.deepseek.com"
            && AIConfig.normalizedBaseURL("http://api.deepseek.com") == nil
            && AIConfig.normalizedBaseURL("http://localhost:11434/v1") != nil
            && AIConfig.isDeepSeekHost("https://api.deepseek.com/v1")
            && !AIConfig.isDeepSeekHost("https://evil-deepseek.com")
        print("[selftest] baseURL validation -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testStoreSchemaMigration() -> Bool {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-store-migration-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 旧格式：裸数组
        let legacy = [Conversation(title: "旧对话")]
        guard let legacyData = try? JSONEncoder().encode(legacy) else { return false }
        try? legacyData.write(to: tmp)

        let store = AIChatStore(fileURL: tmp)
        guard store.conversations.count == 1 else {
            print("[selftest] store migration: legacy load failed")
            return false
        }

        guard let raw = try? Data(contentsOf: tmp),
              let text = String(data: raw, encoding: .utf8)
        else {
            print("[selftest] store migration: migrate write failed")
            return false
        }
        let ok = text.contains("\"schemaVersion\"")

        // 再读一次，确认信封格式可回读
        let reloaded = AIChatStore(fileURL: tmp)
        let ok2 = reloaded.conversations.count == 1
        print("[selftest] store migration: envelope = \(ok), reload = \(ok2) -> \((ok && ok2) ? "OK" : "FAIL")")
        return ok && ok2
    }

    @MainActor
    private static func testSearchEndpointNormalization() -> Bool {
        let plain = WebSearchService.searchURLString(baseURL: "https://api.deepseek.com")
        let withV1 = WebSearchService.searchURLString(baseURL: "https://api.deepseek.com/v1")
        let ok = plain == withV1
            && plain == "https://api.deepseek.com/v1/tools/search"
        print("[selftest] search endpoint: plain = \(plain ?? "nil"), withV1 = \(withV1 ?? "nil") -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    /// 仅向自检自己的离屏窗口发送事件，不移动系统指针，不改共享偏好。
    @MainActor
    private static func testModuleDrag(_ panel: FloatingPanel, model: PanelModel, actions: PanelActions) -> Bool {
        panel.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        func flush() {
            panel.contentView?.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
        }
        flush()
        func surfaces(_ view: NSView) -> [ModuleDragSurface] {
            if let surface = view as? ModuleDragSurface { return [surface] }
            return view.subviews.flatMap(surfaces)
        }
        guard let content = panel.contentView else { return false }
        let views = surfaces(content)
        func center(_ kind: ModuleKind) -> NSPoint? {
            guard let view = views.first(where: { $0.kind == kind }) else { return nil }
            return view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        }
        guard let start = center(.paste), let end = center(.calculator) else {
            print("[selftest] missing module drag surfaces: \(views.count)")
            return false
        }
        var moves = 0
        actions.moveModule = { from, to in
            if model.home.move(from.moduleID, to: to.moduleID) { moves += 1 }
        }
        defer { actions.moveModule = { _, _ in } }
        func send(_ type: NSEvent.EventType, _ p: NSPoint) {
            if let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.sendEvent(event)
            }
        }
        send(.leftMouseDown, start)
        send(.leftMouseDragged, end)
        flush()
        send(.leftMouseUp, end)
        flush()
        let moved = moves == 1 && model.activeModule == nil && model.home.modules[2] == .paste
        send(.leftMouseDown, start)
        send(.leftMouseDragged, NSPoint(x: -8, y: 0))
        send(.leftMouseUp, NSPoint(x: -8, y: 0))
        flush()
        let cancelled = moves == 1 && model.activeModule == nil
        send(.leftMouseDown, start)
        send(.leftMouseUp, start)
        flush()
        let opened = model.activeModule == .launcher
        print("[selftest] module drag moved=\(moved) cancel=\(cancelled) click=\(opened) slots=\(views.count)")
        return moved && cancelled && opened
    }

    private static func testCalculatorPercentage() -> Bool {
        func value(_ expression: String) -> Double? {
            if case .value(let value) = Calc.evaluate(expression) { return value }
            return nil
        }
        let cases: [(String, Double)] = [
            ("sin(π/2)+cos(0)", 2), ("sqrt(9)+ln(e)+log(100)", 6),
            ("2^3^2", 512), ("-2^2", -4), ("2^-2", 0.25),
            ("50%", 0.5),
            ("200+10%", 220),
            ("200-10%", 180),
            ("200*10%", 20),
            ("200/10%", 2000),
            ("(1+2)*3", 9),
        ]
        var ok = true
        for (expression, expected) in cases {
            let actual = value(expression) ?? .nan
            let matched = abs(actual - expected) < 0.0001
            if !matched {
                ok = false
                print("[selftest] calc \(expression): \(actual) expected \(expected) -> FAIL")
            }
        }
        for invalid in ["ln(0)", "sqrt(-1)", "tan(π/2)", "2^", String(repeating: "2^", count: 100) + "1"] {
            if value(invalid) != nil { ok = false }
        }
        print("[selftest] calc percentage -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testHeightMigration() -> Bool {
        let legacy = PanelMetrics.resolvedHeight(saved: 428, customized: false)
        let customized = PanelMetrics.resolvedHeight(saved: 428, customized: true)
        let missing = PanelMetrics.resolvedHeight(saved: nil, customized: true)
        let square = ThemeTokens.tokens(for: .frosted).panelSize
        let isSquare = abs(square.width - square.height) < 0.5
        let ok = legacy == PanelMetrics.defaultHeight
            && customized == 428
            && missing == PanelMetrics.defaultHeight
            && isSquare
        print("[selftest] height migration: legacy = \(legacy), customized = \(customized), missing = \(missing) -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testExportExcludesKey() -> Bool {
        let export = ToolboxExport(
            templates: [TextTemplate(title: "t", content: "c")],
            launchers: [],
            alarms: [],
            conversations: []
        )
        guard let data = try? JSONEncoder().encode(export),
              let text = String(data: data, encoding: .utf8)
        else {
            print("[selftest] export excludes key: encode failed")
            return false
        }
        let ok = !text.lowercased().contains("apikey")
            && !text.lowercased().contains("\"key\"")
            && text.contains("schemaVersion")
        print("[selftest] export excludes key -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testProviderDetection() -> Bool {
        // C13-03：用纯函数验证服务商识别，不读写真实共享 defaults 的 ai.baseURL。
        let deepseek = AIConfig.detectedProviderID(forBaseURL: "https://api.deepseek.com/v1")
        let ollama = AIConfig.detectedProviderID(forBaseURL: "http://localhost:11434/v1")
        let openai = AIConfig.detectedProviderID(forBaseURL: "https://api.openai.com/v1")
        let ok = deepseek == "deepseek" && ollama == "ollama" && openai == "openai"
        print("[selftest] provider detection: \(deepseek)/\(ollama)/\(openai) -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testKeychainUpdatePolicy() -> Bool {
        // R2-01：data-protection 已有旧 Key 且更新失败时，不得静默回退到默认钥匙串；
        // 仅“DP 无旧条目 / DP 不可用”才允许回退；成功更新后清掉另一副本。
        // 全程使用 Keychain.testBackend 内存后端，不触碰真实 Keychain。
        let account = "selftest.r2-01.\(UUID().uuidString)"
        var dp: [String: String] = [:]
        var legacy: [String: String] = [:]
        var dpUpdateStatus: OSStatus = errSecSuccess
        var dpAddStatus: OSStatus = errSecSuccess
        var calls: [String] = []

        Keychain.testBackend = Keychain.TestBackend(
            update: { acc, data, useDP in
                calls.append("update:\(useDP ? "dp" : "default")")
                if useDP {
                    if dp[acc] != nil {
                        if dpUpdateStatus == errSecSuccess {
                            dp[acc] = String(data: data, encoding: .utf8)
                            return errSecSuccess
                        }
                        return dpUpdateStatus
                    }
                    return errSecItemNotFound
                }
                if legacy[acc] != nil {
                    legacy[acc] = String(data: data, encoding: .utf8)
                    return errSecSuccess
                }
                return errSecItemNotFound
            },
            add: { acc, data, useDP in
                calls.append("add:\(useDP ? "dp" : "default")")
                if useDP {
                    if dpAddStatus != errSecSuccess { return dpAddStatus }
                    dp[acc] = String(data: data, encoding: .utf8)
                    return errSecSuccess
                }
                legacy[acc] = String(data: data, encoding: .utf8)
                return errSecSuccess
            },
            read: { acc, useDP in
                calls.append("read:\(useDP ? "dp" : "default")")
                return useDP ? dp[acc] : legacy[acc]
            },
            delete: { acc, useDP in
                calls.append("delete:\(useDP ? "dp" : "default")")
                if useDP { dp.removeValue(forKey: acc) } else { legacy.removeValue(forKey: acc) }
                return errSecSuccess
            }
        )
        defer { Keychain.testBackend = nil }

        // 1) DP 已有旧 Key，update 返回“不允许交互/ACL 失败”：set 必须失败，不回退默认钥匙串，get 仍读旧值。
        dp[account] = "old-key"
        dpUpdateStatus = errSecInteractionNotAllowed
        let updateFailedSet = Keychain.set("new-key", account: account)
        let afterFailedUpdate = Keychain.get(account: account)
        let failedUpdateOK = !updateFailedSet
            && afterFailedUpdate == "old-key"
            && legacy[account] == nil
            && !calls.contains("add:default")

        // 2) DP 无旧条目且不可用（缺 entitlement）：允许回退默认钥匙串，读到新 Key。
        dp.removeAll()
        legacy.removeAll()
        calls.removeAll()
        dpUpdateStatus = errSecSuccess
        dpAddStatus = errSecMissingEntitlement
        let fallbackSet = Keychain.set("fallback-key", account: account)
        let fallbackRead = Keychain.get(account: account)
        let fallbackOK = fallbackSet
            && fallbackRead == "fallback-key"
            && legacy[account] == "fallback-key"
            && calls.contains("add:default")

        // 3) DP 更新成功：清掉默认钥匙串里的旧副本，读取新值。
        dp.removeAll()
        legacy.removeAll()
        calls.removeAll()
        dpUpdateStatus = errSecSuccess
        dpAddStatus = errSecSuccess
        dp[account] = "old-dp"
        legacy[account] = "old-default"
        let updatedSet = Keychain.set("new-dp", account: account)
        let updatedRead = Keychain.get(account: account)
        let updateSuccessOK = updatedSet
            && updatedRead == "new-dp"
            && dp[account] == "new-dp"
            && legacy[account] == nil

        let ok = failedUpdateOK && fallbackOK && updateSuccessOK
        print("[selftest] keychain update policy -> \(ok ? "OK" : "FAIL") (failedUpdate=\(failedUpdateOK), fallback=\(fallbackOK), updateSuccess=\(updateSuccessOK))")
        return ok
    }

    @MainActor
    private static func installTestPackage(json: String, store: PluginStore) throws -> PluginManifest {
        guard let data = json.data(using: .utf8),
              let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) else {
            throw PluginValidationError.unreadable
        }
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-test-package-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let content = staging.appendingPathComponent("content", isDirectory: true)
        try FileManager.default.createDirectory(at: content, withIntermediateDirectories: true)
        try data.write(to: content.appendingPathComponent("plugin.json"), options: .atomic)
        let prepared = PreparedPluginPackage(
            manifest: manifest,
            stagingRoot: staging,
            contentRoot: content,
            fileCount: 1,
            totalBytes: data.count
        )
        return try store.installPreparedPackage(prepared)
    }

    @MainActor
    private static func testPluginProtocol() -> Bool {
        let json = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.hello",
          "name": "示例插件",
          "version": "1.0.0",
          "description": "测试用",
          "permissions": ["clipboard"],
          "fields": [{"id": "name", "label": "名字", "defaultValue": "世界"}],
          "actions": [
            {"id": "copy", "title": "复制问候", "kind": "copy", "text": "你好，{{name}}"}
          ]
        }
        """#
        guard let data = json.data(using: .utf8),
              let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data),
              (try? manifest.validate()) != nil
        else {
            print("[selftest] plugin protocol: decode/validate failed")
            return false
        }

        let rendered = PluginTemplate.render(
            "你好，{{name}}",
            values: ["name": "测试"]
        )
        let unknownKept = PluginTemplate.render("{{unknown}}", values: [:]) == "{{unknown}}"

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let isolated = IsolatedDefaults("plugin-protocol")
        let store = PluginStore(directory: dir, observesChanges: false, defaults: isolated.defaults)
        var installed = true
        do {
            _ = try installTestPackage(json: json, store: store)
            installed = store.plugins.count == 1 && !store.isEnabled(manifest.id)
            store.setEnabled(manifest.id, true)
            installed = installed && store.isEnabled(manifest.id)
            store.setEnabled(manifest.id, false)
            installed = installed && !store.isEnabled(manifest.id)
            try store.uninstall(id: manifest.id)
            installed = installed && store.plugins.isEmpty
        } catch {
            print("[selftest] plugin protocol: install failed \(error)")
            installed = false
        }

        let expandedJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.expanded",
          "name": "扩展示例",
          "version": "1.0.0",
          "permissions": ["notifications", "clipboard"],
          "fields": [
            {"id": "style", "label": "风格", "kind": "select", "options": ["A", "B"]},
            {"id": "flag", "label": "开关", "kind": "toggle"}
          ],
          "actions": [
            {"id": "n", "title": "通知", "kind": "notify", "text": "hi"},
            {"id": "t", "title": "转换", "kind": "transform", "mode": "uppercase", "text": "x"}
          ]
        }
        """#

        var expandedOK = false
        if let expandedData = expandedJSON.data(using: .utf8),
           let expanded = try? JSONDecoder().decode(PluginManifest.self, from: expandedData),
           (try? expanded.validate()) != nil,
           expanded.fields.first?.resolvedKind == .select,
           expanded.fields.last?.resolvedKind == .toggle {
            expandedOK = true
        }

        let missingPermissionJSON = expandedJSON.replacingOccurrences(
            of: #""permissions": ["notifications", "clipboard"]"#,
            with: #""permissions": ["clipboard"]"#
        )
        var missingPermissionThrows = false
        if let missingData = missingPermissionJSON.data(using: .utf8),
           let missingManifest = try? JSONDecoder().decode(PluginManifest.self, from: missingData) {
            missingPermissionThrows = (try? missingManifest.validate()) == nil
        }

        let badTransformJSON = expandedJSON.replacingOccurrences(
            of: #""mode": "uppercase""#,
            with: #""mode": "nonsense""#
        )
        var badTransformThrows = false
        if let badData = badTransformJSON.data(using: .utf8),
           let badManifest = try? JSONDecoder().decode(PluginManifest.self, from: badData) {
            badTransformThrows = (try? badManifest.validate()) == nil
        }

        print("[selftest] plugin base: installed=\(installed) rendered=\(rendered) unknown=\(unknownKept)")
        let ok = rendered == "你好，测试"
            && unknownKept
            && installed
            && expandedOK
            && missingPermissionThrows
            && badTransformThrows
        print("[selftest] plugin protocol -> \(ok ? "OK" : "FAIL") (expanded=\(expandedOK), permission=\(missingPermissionThrows), transform=\(badTransformThrows))")
        return ok
    }

    @MainActor
    private static func testPluginLayoutAndScript() -> Bool {
        // 脚本链：json_get / base64 / regex_replace
        let opsJSON = #"""
        [
          {"op": "json_get", "path": "a.b"},
          {"op": "uppercase"}
        ]
        """#
        var scriptOK = false
        if let data = opsJSON.data(using: .utf8),
           let ops = try? JSONDecoder().decode([PluginOp].self, from: data),
           let result = PluginScript.apply(#"{"a":{"b":"hello"}}"#, ops: ops) {
            scriptOK = result == "HELLO"
        }

        let layoutJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.layout",
          "name": "布局示例",
          "version": "1.0.0",
          "permissions": ["clipboard"],
          "fields": [{"id": "name", "label": "名字"}],
          "actions": [{"id": "copy", "title": "复制", "kind": "copy", "text": "{{name}}"}],
          "layout": {
            "type": "vstack",
            "spacing": 8,
            "children": [
              {"type": "text", "text": "标题", "style": "title"},
              {"type": "hstack", "children": [
                {"type": "field", "field": "name"},
                {"type": "button", "action": "copy"}
              ]},
              {"type": "output"}
            ]
          }
        }
        """#
        var layoutOK = false
        if let data = layoutJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data),
           (try? manifest.validate()) != nil {
            layoutOK = manifest.layout?.type == .vstack
        }

        // 布局引用不存在的字段应拒绝
        let badLayoutJSON = layoutJSON.replacingOccurrences(
            of: #""field": "name""#,
            with: #""field": "missing""#
        )
        var badLayoutRejected = false
        if let data = badLayoutJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            badLayoutRejected = (try? manifest.validate()) == nil
        }

        // sequence 里包含 shell 但未声明权限，应拒绝
        let nestedPermissionJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.flow",
          "name": "流程示例",
          "version": "1.0.0",
          "permissions": [],
          "fields": [],
          "actions": [{
            "id": "seq",
            "title": "流程",
            "kind": "sequence",
            "steps": [{"id": "run", "title": "命令", "kind": "shell", "command": "echo hi"}]
          }]
        }
        """#
        var nestedPermissionRejected = false
        if let data = nestedPermissionJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            nestedPermissionRejected = (try? manifest.validate()) == nil
        }

        // 深层 sequence 应在导入时被拒绝（最多 5 层）
        func nestedSequence(depth: Int) -> String {
            var action = #"{"id": "leaf", "title": "叶子", "kind": "copy", "text": "x"}"#
            for index in 0..<depth {
                action = "{\"id\": \"n\(index)\", \"title\": \"层\", \"kind\": \"sequence\", \"steps\": [\(action)]}"
            }
            return """
            {
              "schemaVersion": 1,
              "id": "com.example.deep",
              "name": "深层",
              "version": "1.0.0",
              "permissions": ["clipboard"],
              "fields": [],
              "actions": [\(action)]
            }
            """
        }
        var deepRejected = false
        if let data = nestedSequence(depth: 8).data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            deepRejected = (try? manifest.validate()) == nil
        }

        // run_shortcut 需要 shortcuts 权限
        let shortcutJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.shortcut",
          "name": "快捷指令",
          "version": "1.0.0",
          "permissions": [],
          "fields": [],
          "actions": [{"id": "run", "title": "运行", "kind": "run_shortcut", "shortcut": "测试"}]
        }
        """#
        var shortcutRejected = false
        if let data = shortcutJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            shortcutRejected = (try? manifest.validate()) == nil
        }

        // P2-1 slice 溢出、P3-1 json_get 布尔、P3-2 url_encode 严格编码
        var scriptEdgeOK = true
        if let opsData = #"[{"op": "slice", "index": 1, "length": 9223372036854775807}]"#.data(using: .utf8),
           let sliceOps = try? JSONDecoder().decode([PluginOp].self, from: opsData) {
            scriptEdgeOK = scriptEdgeOK && PluginScript.apply("abc", ops: sliceOps) == "bc"
        } else {
            scriptEdgeOK = false
        }
        if let boolData = #"[{"op": "json_get", "path": "ok"}]"#.data(using: .utf8),
           let boolOps = try? JSONDecoder().decode([PluginOp].self, from: boolData) {
            scriptEdgeOK = scriptEdgeOK && PluginScript.apply(#"{"ok": true}"#, ops: boolOps) == "true"
        } else {
            scriptEdgeOK = false
        }
        if let urlData = #"[{"op": "url_encode"}]"#.data(using: .utf8),
           let urlOps = try? JSONDecoder().decode([PluginOp].self, from: urlData) {
            scriptEdgeOK = scriptEdgeOK && PluginScript.apply("a&b=c+d?e", ops: urlOps) == "a%26b%3Dc%2Bd%3Fe"
        } else {
            scriptEdgeOK = false
        }

        let ok = scriptOK
            && layoutOK
            && badLayoutRejected
            && nestedPermissionRejected
            && deepRejected
            && shortcutRejected
            && scriptEdgeOK
        print("[selftest] plugin layout/script -> \(ok ? "OK" : "FAIL") (script=\(scriptOK), layout=\(layoutOK), badLayout=\(badLayoutRejected), nested=\(nestedPermissionRejected), deep=\(deepRejected), shortcut=\(shortcutRejected), edge=\(scriptEdgeOK))")
        return ok
    }

    @MainActor
    private static func testPluginNetworkPolicy() -> Bool {
        let safe = [
            "https://example.com",
            "http://api.example.com/path",
        ]
        let unsafe = [
            "http://127.0.0.1",
            "http://10.0.0.1",
            "http://192.168.1.1",
            "http://172.16.0.1",
            "http://169.254.1.1",
            "http://0.0.0.0",
            "http://100.64.0.1",
            "http://198.18.0.1",
            "http://224.0.0.1",
            "http://localhost",
            "http://router.local",
            "http://[::1]",
            "http://[::ffff:127.0.0.1]",
            "http://[fe80::1]",
            "http://[fc00::1]",
            "http://[ff00::1]",
            "http://[::ffff:7f00:1]",
            "http://[::ffff:0a00:1]",
            "http://[::ffff:c0a8:101]",
            "http://2130706433",
            "http://0x7f000001",
            "http://127.1",
            "http://1.2.3.4.5",
            "http://127.0.0.1.nip.io",
            "http://foo.localhost.localdomain",
            "http://localtest.me",
            "http://metadata.google.internal",
            "file:///tmp/x",
        ]
        var ok = true
        for raw in safe {
            if let url = URL(string: raw), !PluginNetworkPolicy.isSafeRemoteURL(url) {
                ok = false
                print("[selftest] network policy: \(raw) 应放行")
            }
        }
        for raw in unsafe {
            if let url = URL(string: raw), PluginNetworkPolicy.isSafeRemoteURL(url) {
                ok = false
                print("[selftest] network policy: \(raw) 应拒绝")
            }
        }
        print("[selftest] plugin network policy -> \(ok ? "OK" : "FAIL")")
        return ok
    }

    @MainActor
    private static func testPluginFlowAndUpgrade() -> Bool {
        let isolated = IsolatedDefaults("plugin-flow")
        // 展平嵌套动作：确认导入确认能扫描到 sequence 里的 http / shortcut
        let nestedJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.flowscan",
          "name": "嵌套扫描",
          "version": "1.0.0",
          "permissions": ["network", "shortcuts"],
          "fields": [],
          "actions": [{
            "id": "seq",
            "title": "流程",
            "kind": "sequence",
            "steps": [
              {"id": "h", "title": "请求", "kind": "http", "url": "https://example.com/api"},
              {"id": "s", "title": "快捷指令", "kind": "run_shortcut", "shortcut": "测试指令"}
            ]
          }]
        }
        """#
        var flattenOK = false
        if let data = nestedJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data),
           (try? manifest.validate()) != nil {
            let all = manifest.allActions
            flattenOK = all.contains { $0.kind == .http }
                && all.contains { $0.kind == .runShortcut }
                && all.count >= 3
        }

        // 覆盖安装新增高危权限：强制停用
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-upgrade-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PluginStore(directory: dir, observesChanges: false, defaults: isolated.defaults)

        let v1 = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.upgrade",
          "name": "升级测试",
          "version": "1.0.0",
          "permissions": ["clipboard"],
          "fields": [],
          "actions": [{"id": "c", "title": "复制", "kind": "copy", "text": "hi"}]
        }
        """#
        let v2 = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.upgrade",
          "name": "升级测试",
          "version": "2.0.0",
          "permissions": ["clipboard", "shell"],
          "fields": [],
          "actions": [
            {"id": "c", "title": "复制", "kind": "copy", "text": "hi"},
            {"id": "s", "title": "命令", "kind": "shell", "command": "echo hi"}
          ]
        }
        """#
        var upgradeOK = false
        do {
            _ = try installTestPackage(json: v1, store: store)
            store.setEnabled("com.example.upgrade", true)
            _ = try installTestPackage(json: v2, store: store)
            upgradeOK = !store.isEnabled("com.example.upgrade")
                && store.plugin(id: "com.example.upgrade")?.manifest.permissions.contains(.shell) == true
        } catch {
            print("[selftest] plugin upgrade failed: \(error)")
        }

        // branch 条件允许 __output__
        let branchJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.branchout",
          "name": "输出分支",
          "version": "1.0.0",
          "permissions": [],
          "fields": [],
          "actions": [{
            "id": "b", "title": "分支", "kind": "branch",
            "condition": { "field": "__output__", "op": "contains", "value": "ok" },
            "then": [{ "id": "t", "title": "显示", "kind": "show_text", "text": "ok" }]
          }]
        }
        """#
        var outputConditionOK = false
        if let data = branchJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            outputConditionOK = (try? manifest.validate()) != nil
        }

        // 保留字段 id 应被拒绝
        let reservedFieldJSON = branchJSON
            .replacingOccurrences(of: #""fields": []"#, with: #""fields": [{"id": "output", "label": "输出"}]"#)
        var reservedFieldRejected = false
        if let data = reservedFieldJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            reservedFieldRejected = (try? manifest.validate()) == nil
        }

        // 卸载清理置顶 / 最近使用
        let cleanupDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-cleanup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cleanupDir) }
        let cleanupStore = PluginStore(directory: cleanupDir, observesChanges: false, defaults: isolated.defaults)
        let cleanupID = "com.example.cleanup"
        let cleanupJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.cleanup",
          "name": "清理测试",
          "version": "1.0.0",
          "permissions": [],
          "fields": [],
          "actions": [{"id": "s", "title": "显示", "kind": "show_text", "text": "hi"}]
        }
        """#
        var cleanupOK = false
        do {
            _ = try installTestPackage(json: cleanupJSON, store: cleanupStore)
            cleanupStore.setEnabled(cleanupID, true)
            cleanupStore.togglePinned(cleanupID)
            cleanupStore.markUsed(cleanupID)
            try cleanupStore.uninstall(id: cleanupID)
            _ = try installTestPackage(json: cleanupJSON, store: cleanupStore)
            cleanupOK = !cleanupStore.isEnabled(cleanupID)
                && !cleanupStore.isPinned(cleanupID)
                && cleanupStore.lastUsed[cleanupID] == nil
        } catch {
            print("[selftest] cleanup failed: \(error)")
        }

        // 加载失败目录可通过 uninstallFailed 删除
        let failedDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-failed-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: failedDir) }
        let failedStore = PluginStore(directory: failedDir, observesChanges: false, defaults: isolated.defaults)
        let badDirName = "com.example.broken"
        let badDir = failedDir.appendingPathComponent(badDirName, isDirectory: true)
        try? FileManager.default.createDirectory(at: badDir, withIntermediateDirectories: true)
        try? Data("not json".utf8).write(to: badDir.appendingPathComponent("plugin.json"))
        failedStore.load()
        let detectedFailure = failedStore.loadFailures.contains(badDirName)
        try? failedStore.uninstallFailed(directoryName: badDirName)
        let failedRemoved = failedStore.loadFailures.isEmpty
            && !FileManager.default.fileExists(atPath: badDir.path)

        // 嵌套动作 id 重复应拒绝
        let duplicateNestedJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.dupnested",
          "name": "重复嵌套",
          "version": "1.0.0",
          "permissions": [],
          "fields": [],
          "actions": [{
            "id": "seq", "title": "流程", "kind": "sequence",
            "steps": [
              {"id": "same", "title": "A", "kind": "show_text", "text": "a"},
              {"id": "same", "title": "B", "kind": "show_text", "text": "b"}
            ]
          }]
        }
        """#
        var nestedDuplicateRejected = false
        if let data = duplicateNestedJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            nestedDuplicateRejected = (try? manifest.validate()) == nil
        }

        // layout 漏字段应拒绝
        let missingLayoutJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.missingfield",
          "name": "漏字段",
          "version": "1.0.0",
          "permissions": [],
          "fields": [{"id": "a", "label": "A"}, {"id": "b", "label": "B"}],
          "actions": [{"id": "s", "title": "显示", "kind": "show_text", "text": "x"}],
          "layout": {"type": "vstack", "children": [{"type": "field", "field": "a"}]}
        }
        """#
        var missingFieldRejected = false
        if let data = missingLayoutJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            missingFieldRejected = (try? manifest.validate()) == nil
        }

        // 目录名与插件 id 不一致应进入 loadFailures
        let mismatchDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-mismatch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: mismatchDir) }
        let wrongDir = mismatchDir.appendingPathComponent("wrong-name", isDirectory: true)
        try? FileManager.default.createDirectory(at: wrongDir, withIntermediateDirectories: true)
        let mismatchManifest = #"""
        {"schemaVersion": 1, "id": "com.example.mismatch", "name": "目录不匹配", "version": "1.0.0", "permissions": [], "fields": [], "actions": [{"id": "s", "title": "显示", "kind": "show_text", "text": "x"}]}
        """#
        if let data = mismatchManifest.data(using: .utf8) {
            try? data.write(to: wrongDir.appendingPathComponent("plugin.json"))
        }
        let mismatchStore = PluginStore(directory: mismatchDir, observesChanges: false, defaults: isolated.defaults)
        let mismatchRejected = mismatchStore.loadFailures.contains("wrong-name")
            && mismatchStore.plugins.isEmpty

        // run_script / postInstall 路径校验
        let badScriptJSON = #"""
        {
          "schemaVersion": 1, "id": "com.example.badscript", "name": "坏脚本",
          "version": "1.0.0", "permissions": ["shell"], "fields": [],
          "actions": [{"id": "r", "title": "运行", "kind": "run_script", "script": "../escape.sh"}]
        }
        """#
        let badPostInstallJSON = #"""
        {
          "schemaVersion": 1, "id": "com.example.badpost", "name": "坏安装",
          "version": "1.0.0", "permissions": [], "fields": [],
          "actions": [{"id": "s", "title": "显示", "kind": "show_text", "text": "x"}],
          "postInstall": "/tmp/evil.sh"
        }
        """#
        var scriptPathRejected = false
        var postInstallPathRejected = false
        if let data = badScriptJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            scriptPathRejected = (try? manifest.validate()) == nil
        }
        if let data = badPostInstallJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            postInstallPathRejected = (try? manifest.validate()) == nil
        }

        // 插件自带模块：校验通过、重复 id 被拒
        let modulesJSON = #"""
        {
          "schemaVersion": 1, "id": "com.example.modules", "name": "模块插件",
          "version": "1.0.0", "permissions": [], "fields": [],
          "actions": [{"id": "main", "title": "主页面", "kind": "show_text", "text": "main"}],
          "modules": [{
            "id": "dashboard", "title": "Dashboard", "subtitle": "自定义页面",
            "fields": [],
            "actions": [{"id": "show", "title": "显示", "kind": "show_text", "text": "module"}],
            "layout": {"type": "vstack", "children": [
              {"type": "text", "text": "自定义模块", "style": "title"},
              {"type": "button", "action": "show"},
              {"type": "output"}
            ]}
          }]
        }
        """#
        var modulesOK = false
        if let data = modulesJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            modulesOK = (try? manifest.validate()) != nil
                && manifest.modules?.first?.id == "dashboard"
        }
        let duplicateModulesJSON = #"""
        {
          "schemaVersion": 1, "id": "com.example.dupmodules", "name": "重复模块",
          "version": "1.0.0", "permissions": [], "fields": [],
          "actions": [{"id": "main", "title": "主页", "kind": "show_text", "text": "main"}],
          "modules": [
            {"id": "same", "title": "A", "fields": [],
             "actions": [{"id": "a", "title": "A", "kind": "show_text", "text": "a"}],
             "layout": {"type": "vstack", "children": [{"type": "button", "action": "a"}]}},
            {"id": "same", "title": "B", "fields": [],
             "actions": [{"id": "b", "title": "B", "kind": "show_text", "text": "b"}],
             "layout": {"type": "vstack", "children": [{"type": "button", "action": "b"}]}}
          ]
        }
        """#
        var duplicateModulesRejected = false
        if let data = duplicateModulesJSON.data(using: .utf8),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) {
            duplicateModulesRejected = (try? manifest.validate()) == nil
        }

        // 完全信任：持久化、重新导入清除、卸载清除
        let trustDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-trust-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: trustDir) }
        let trustJSON = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.trust",
          "name": "信任测试",
          "version": "1.0.0",
          "permissions": [],
          "fields": [],
          "actions": [{"id": "s", "title": "显示", "kind": "show_text", "text": "hi"}]
        }
        """#
        var trustOK = false
        do {
            let trustStore = PluginStore(directory: trustDir, observesChanges: false, defaults: isolated.defaults)
            _ = try installTestPackage(json: trustJSON, store: trustStore)
            trustStore.setTrusted("com.example.trust", true)
            let reloaded = PluginStore(directory: trustDir, observesChanges: false, defaults: isolated.defaults)
            trustOK = reloaded.isTrusted("com.example.trust")
            // 重新导入必须清空信任，防止新版本静默继承
            _ = try installTestPackage(json: trustJSON, store: trustStore)
            trustOK = trustOK && !trustStore.isTrusted("com.example.trust")
            trustStore.setTrusted("com.example.trust", true)
            try trustStore.uninstall(id: "com.example.trust")
            trustOK = trustOK && !trustStore.isTrusted("com.example.trust")
        } catch {
            print("[selftest] trust failed: \(error)")
        }

        // 完全信任路径：相对路径锚定插件 output，绝对路径/~ 保持
        let trustedRelative = PluginStore.resolveTrustedPath(
            "notes/today.md",
            pluginID: "com.example.trust",
            pluginDirectory: URL(fileURLWithPath: "/tmp/plugin-trust", isDirectory: true)
        )
        let trustedAbsolute = PluginStore.resolveTrustedPath(
            "/tmp/absolute.md",
            pluginID: "com.example.trust",
            pluginDirectory: nil
        )
        let trustPathOK = trustedRelative == "/tmp/plugin-trust/output/notes/today.md"
            && trustedAbsolute == "/tmp/absolute.md"

        let ok = flattenOK
            && upgradeOK
            && outputConditionOK
            && reservedFieldRejected
            && cleanupOK
            && detectedFailure
            && failedRemoved
            && nestedDuplicateRejected
            && missingFieldRejected
            && mismatchRejected
            && trustOK
            && trustPathOK
            && scriptPathRejected
            && postInstallPathRejected
            && modulesOK
            && duplicateModulesRejected
        print("[selftest] plugin flow/upgrade -> \(ok ? "OK" : "FAIL") (flatten=\(flattenOK), upgrade=\(upgradeOK), outputCond=\(outputConditionOK), reserved=\(reservedFieldRejected), cleanup=\(cleanupOK), failedDelete=\(failedRemoved), nestedId=\(nestedDuplicateRejected), layoutFields=\(missingFieldRejected), dirMismatch=\(mismatchRejected), trust=\(trustOK), trustPath=\(trustPathOK), scriptPath=\(scriptPathRejected), postPath=\(postInstallPathRejected), modules=\(modulesOK), dupModule=\(duplicateModulesRejected))")
        return ok
    }

    /// P1-02 / P1-03 用：带主页面 + 两个模块页面的插件清单。
    private static func pluginValuesFixture(version: String) -> String {
        """
        {
          "schemaVersion": 1,
          "id": "com.example.values",
          "name": "Values Test",
          "version": "\(version)",
          "permissions": [],
          "fields": [{"id": "main", "label": "Main"}],
          "actions": [{"id": "show", "title": "Show", "kind": "show_text", "text": "{{main}}"}],
          "modules": [
            {
              "id": "dashboard",
              "title": "Dashboard",
              "fields": [{"id": "name", "label": "Name"}],
              "actions": [{"id": "show", "title": "Show", "kind": "show_text", "text": "{{name}}"}],
              "layout": {"type": "vstack", "children": [
                {"type": "field", "field": "name"},
                {"type": "button", "action": "show"},
                {"type": "output"}
              ]}
            },
            {
              "id": "notes",
              "title": "Notes",
              "fields": [{"id": "note", "label": "Note"}],
              "actions": [{"id": "show", "title": "Show", "kind": "show_text", "text": "{{note}}"}],
              "layout": {"type": "vstack", "children": [
                {"type": "field", "field": "note"},
                {"type": "button", "action": "show"},
                {"type": "output"}
              ]}
            }
          ]
        }
        """
    }

    @MainActor
    private static func testPluginUpgradePreservesValues() -> Bool {
        // P1-02：升级 / 重装保留旧目录的 values.json、所有 values-<module>.json 与 output/。
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-values-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let isolated = IsolatedDefaults("plugin-values")
        guard let defaults = isolated.defaults else {
            print("[selftest] plugin upgrade preserves values -> FAIL (isolated defaults)")
            return false
        }
        let store = PluginStore(directory: dir, observesChanges: false, defaults: defaults)
        let id = "com.example.values"
        do {
            _ = try installTestPackage(json: pluginValuesFixture(version: "1.0.0"), store: store)
            let target = dir.appendingPathComponent(id, isDirectory: true)
            let mainValues = #"{"main":"主页面输入"}"#
            let dashboardValues = #"{"name":"仪表盘输入"}"#
            let notesValues = #"{"note":"笔记输入"}"#
            try mainValues.write(to: target.appendingPathComponent("values.json"), atomically: true, encoding: .utf8)
            try dashboardValues.write(to: target.appendingPathComponent("values-dashboard.json"), atomically: true, encoding: .utf8)
            try notesValues.write(to: target.appendingPathComponent("values-notes.json"), atomically: true, encoding: .utf8)
            let outputDir = target.appendingPathComponent("output", isDirectory: true)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            try "保留输出".write(to: outputDir.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)

            _ = try installTestPackage(json: pluginValuesFixture(version: "2.0.0"), store: store)
            let upgraded = store.plugin(id: id)?.manifest.version == "2.0.0"
            let mainKept = (try? String(contentsOf: target.appendingPathComponent("values.json"), encoding: .utf8)) == mainValues
            let dashboardKept = (try? String(contentsOf: target.appendingPathComponent("values-dashboard.json"), encoding: .utf8)) == dashboardValues
            let notesKept = (try? String(contentsOf: target.appendingPathComponent("values-notes.json"), encoding: .utf8)) == notesValues
            let outputKept = (try? String(contentsOf: outputDir.appendingPathComponent("result.txt"), encoding: .utf8)) == "保留输出"
            let ok = upgraded && mainKept && dashboardKept && notesKept && outputKept
            print("[selftest] plugin upgrade preserves values -> \(ok ? "OK" : "FAIL") (upgraded=\(upgraded), main=\(mainKept), dashboard=\(dashboardKept), notes=\(notesKept), output=\(outputKept))")
            return ok
        } catch {
            print("[selftest] plugin upgrade preserves values -> FAIL \(error)")
            return false
        }
    }

    @MainActor
    private static func testPluginExportExcludesValues() -> Bool {
        // P1-03：导出包默认排除 values.json / values-*.json / output；显式 includeUserData 才带上。
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let isolated = IsolatedDefaults("plugin-export")
        guard let defaults = isolated.defaults else {
            print("[selftest] plugin export excludes values -> FAIL (isolated defaults)")
            return false
        }
        let dir = root.appendingPathComponent("plugins", isDirectory: true)
        let store = PluginStore(directory: dir, observesChanges: false, defaults: defaults)
        let id = "com.example.values"
        do {
            _ = try installTestPackage(json: pluginValuesFixture(version: "1.0.0"), store: store)
            let target = dir.appendingPathComponent(id, isDirectory: true)
            try #"{"main":"主页面私有文本"}"#.write(to: target.appendingPathComponent("values.json"), atomically: true, encoding: .utf8)
            try #"{"name":"模块页面私有文本"}"#.write(to: target.appendingPathComponent("values-dashboard.json"), atomically: true, encoding: .utf8)
            try #"{"note":"另一模块私有文本"}"#.write(to: target.appendingPathComponent("values-notes.json"), atomically: true, encoding: .utf8)
            let outputDir = target.appendingPathComponent("output", isDirectory: true)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            try "用户输出".write(to: outputDir.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            let assetsDir = target.appendingPathComponent("assets", isDirectory: true)
            try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
            try "插件资源".write(to: assetsDir.appendingPathComponent("data.txt"), atomically: true, encoding: .utf8)

            let exportURL = root.appendingPathComponent("export-default.zip")
            try store.exportPackageData(for: id).write(to: exportURL)
            let prepared = try PluginPackage.prepare(from: exportURL)
            defer { PluginPackage.cleanup(prepared) }
            let files = relativeFiles(under: prepared.contentRoot)
            let hasValues = files.contains { $0 == "values.json" || $0.hasPrefix("values-") }
            let hasOutput = files.contains { $0.hasPrefix("output/") }
            let hasAsset = files.contains("assets/data.txt")
            let hasManifest = files.contains("plugin.json")
            let defaultExcluded = !hasValues && !hasOutput && hasAsset && hasManifest

            // 显式勾选 includeUserData 时才带用户数据
            let withDataURL = root.appendingPathComponent("export-with-data.zip")
            try store.exportPackageData(for: id, includeUserData: true).write(to: withDataURL)
            let preparedWithData = try PluginPackage.prepare(from: withDataURL)
            defer { PluginPackage.cleanup(preparedWithData) }
            let filesWithData = relativeFiles(under: preparedWithData.contentRoot)
            let includedValues = filesWithData.contains("values.json")
                && filesWithData.contains("values-dashboard.json")
                && filesWithData.contains("values-notes.json")
                && filesWithData.contains("output/result.txt")

            let ok = defaultExcluded && includedValues
            print("[selftest] plugin export excludes values -> \(ok ? "OK" : "FAIL") (defaultExcluded=\(defaultExcluded), values=\(hasValues), output=\(hasOutput), asset=\(hasAsset), includeUserData=\(includedValues))")
            return ok
        } catch {
            print("[selftest] plugin export excludes values -> FAIL \(error)")
            return false
        }
    }

    @MainActor
    private static func testOpenPathPolicy() -> Bool {
        // C04-01：标准模式下 open_path 必须让用户明确选择普通文档/文件夹；
        // App / .command / 脚本 / 可执行文件 / 包必须走对应权限与确认，不能直接打开。
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-openpath-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let doc = tmp.appendingPathComponent("notes.txt")
            try "hello".write(to: doc, atomically: true, encoding: .utf8)
            let folder = tmp.appendingPathComponent("folder", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let script = tmp.appendingPathComponent("run.command")
            try "#!/bin/sh\necho hi\n".write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let executable = tmp.appendingPathComponent("tool")
            try "#!/bin/sh\necho hi\n".write(to: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            let app = tmp.appendingPathComponent("Fake.app", isDirectory: true)
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)

            let standardNeedsSelection = PluginOpenPathPolicy.requiresUserSelection(isTrusted: false)
            let trustedNeedsSelection = PluginOpenPathPolicy.requiresUserSelection(isTrusted: true)
            let docAllowed = PluginOpenPathPolicy.isAllowedStandardSelection(doc)
            let folderAllowed = PluginOpenPathPolicy.isAllowedStandardSelection(folder)
            let appRejected = !PluginOpenPathPolicy.isAllowedStandardSelection(app)
            let commandRejected = !PluginOpenPathPolicy.isAllowedStandardSelection(script)
            let executableRejected = !PluginOpenPathPolicy.isAllowedStandardSelection(executable)
            let executableFlag = PluginOpenPathPolicy.isExecutableOrBundle(app)
                && PluginOpenPathPolicy.isExecutableOrBundle(script)
                && PluginOpenPathPolicy.isExecutableOrBundle(executable)
                && !PluginOpenPathPolicy.isExecutableOrBundle(doc)
            let ok = standardNeedsSelection && !trustedNeedsSelection
                && docAllowed && folderAllowed
                && appRejected && commandRejected && executableRejected
                && executableFlag
            print("[selftest] open_path policy -> \(ok ? "OK" : "FAIL") (standardSelect=\(standardNeedsSelection), trustedSelect=\(trustedNeedsSelection), doc=\(docAllowed), folder=\(folderAllowed), appRejected=\(appRejected), commandRejected=\(commandRejected), executableRejected=\(executableRejected), flag=\(executableFlag))")
            return ok
        } catch {
            print("[selftest] open_path policy -> FAIL \(error)")
            return false
        }
    }

    @MainActor
    private static func testExamplePlugins() -> Bool {
        guard let root = projectRoot() else {
            return recordSkip("example plugins", reason: "不在项目目录，找不到 docs/plugins")
        }
        let directory = root.appendingPathComponent("docs/plugins", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return recordSkip("example plugins", reason: "缺少 docs/plugins")
        }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        let packageFiles = files.filter { $0.pathExtension == "zip" }
        var ok = packageFiles.count >= 10
        for file in packageFiles {
            do {
                let prepared = try PluginPackage.prepare(from: file)
                try prepared.manifest.validate()
                PluginPackage.cleanup(prepared)
            } catch {
                print("[selftest] example package invalid: \(file.lastPathComponent) \(error)")
                ok = false
            }
        }
        print("[selftest] example plugins -> \(ok ? "OK" : "FAIL") (\(packageFiles.count) 个 zip 包)")
        return ok
    }

    @MainActor
    private static func testNativePluginRuntime() -> Bool {
        guard let root = projectRoot() else {
            return recordSkip("native plugin runtime", reason: "不在项目目录，找不到 Apps/Shared/NativePluginSDK.swift")
        }
        let sdkURL = root.appendingPathComponent("Apps/Shared/NativePluginSDK.swift")
        guard FileManager.default.fileExists(atPath: sdkURL.path) else {
            return recordSkip("native plugin runtime", reason: "缺少 Apps/Shared/NativePluginSDK.swift")
        }

        let workRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-native-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workRoot) }
        do {
            try FileManager.default.createDirectory(at: workRoot, withIntermediateDirectories: true)
            let sourceURL = workRoot.appendingPathComponent("TestPlugin.swift")
            let dylibURL = workRoot.appendingPathComponent("TestPlugin.dylib")
            let source = #"""
            import AppKit
            import SwiftUI

            @objc(TestNativePlugin)
            final class TestNativePlugin: NSObject, ToolboxNativePlugin {
                func makeViewController(moduleID: String, context: ToolboxPluginContextProtocol) -> NSViewController? {
                    context.setStatus("native-context-ok")
                    context.log("native test")
                    let title = context.pluginName + ":" + moduleID
                    return NSHostingController(rootView: Text(title))
                }
            }
            """#
            try source.write(to: sourceURL, atomically: true, encoding: .utf8)

            let sdkProcess = Process()
            sdkProcess.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            sdkProcess.arguments = ["--show-sdk-path"]
            let sdkPipe = Pipe()
            sdkProcess.standardOutput = sdkPipe
            sdkProcess.standardError = FileHandle.nullDevice
            try sdkProcess.run()
            sdkProcess.waitUntilExit()
            let sdkData = sdkPipe.fileHandleForReading.readDataToEndOfFile()
            let sdkPath = String(decoding: sdkData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard sdkProcess.terminationStatus == 0, !sdkPath.isEmpty else {
                return recordSkip("native plugin runtime", reason: "xcrun 无法获取 SDK 路径")
            }

            let compile = Process()
            compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
            compile.arguments = [
                "-sdk", sdkPath,
                "-swift-version", "5",
                "-emit-library",
                "-o", dylibURL.path,
                sourceURL.path,
                sdkURL.path,
                "-framework", "AppKit",
                "-framework", "SwiftUI",
            ]
            let compilePipe = Pipe()
            compile.standardOutput = compilePipe
            compile.standardError = compilePipe
            try compile.run()
            compile.waitUntilExit()
            guard compile.terminationStatus == 0 else {
                let output = String(decoding: compilePipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                print("[selftest] native plugin -> FAIL (compile) \(output.prefix(500))")
                return false
            }

            let manifestJSON = #"""
            {
              "schemaVersion": 1,
              "id": "com.example.native-test",
              "name": "Native Test",
              "version": "1.0.0",
              "permissions": ["native"],
              "fields": [],
              "actions": [],
              "native": {
                "dylib": "TestPlugin.dylib",
                "entryClass": "TestNativePlugin",
                "apiVersion": 1,
                "modules": [{"id": "test", "title": "Test", "icon": "puzzlepiece"}]
              }
            }
            """#
            let data = Data(manifestJSON.utf8)
            try data.write(to: workRoot.appendingPathComponent("plugin.json"))
            let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
            try manifest.validate()
            let installed = PluginStore.InstalledPlugin(manifest: manifest, directory: workRoot)
            let model = PanelModel()
            let theme = ThemeTokens.tokens(for: .frosted)
            let trusted = NativePluginHost.shared.makeViewController(
                installed: installed,
                moduleID: "test",
                theme: theme,
                model: model,
                isTrusted: true
            )
            let untrusted = NativePluginHost.shared.makeViewController(
                installed: installed,
                moduleID: "test",
                theme: theme,
                model: model,
                isTrusted: false
            )
            var ok = false
            if case .success(let controller) = trusted {
                ok = controller is NSViewController && model.statusText == "native-context-ok"
            } else if case .failure(let error) = trusted {
                print("[selftest] native plugin load error: \(error.localizedDescription)")
            }
            if case .failure = untrusted { ok = ok && true } else { ok = false }
            print("[selftest] native plugin -> \(ok ? "OK" : "FAIL")")
            return ok
        } catch {
            print("[selftest] native plugin -> FAIL \(error)")
            return false
        }
    }

    @MainActor
    private static func testNativeRestartDetection() -> Bool {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-native-restart-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let isolated = IsolatedDefaults("native-restart")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let store = PluginStore(directory: dir, observesChanges: false, defaults: isolated.defaults)
            let json = #"""
            {
              "schemaVersion": 1,
              "id": "com.example.native-restart",
              "name": "Native Restart",
              "version": "1.0.0",
              "permissions": ["native"],
              "fields": [],
              "actions": [],
              "native": {
                "dylib": "native/Plugin.dylib",
                "entryClass": "NativeRestartPlugin",
                "apiVersion": 1,
                "modules": [{"id": "one", "title": "One"}]
              }
            }
            """#
            guard let data = json.data(using: .utf8),
                  let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) else {
                print("[selftest] native restart -> FAIL (decode)")
                return false
            }
            let staging = dir.appendingPathComponent("staging", isDirectory: true)
            let content = staging.appendingPathComponent("content", isDirectory: true)
            try FileManager.default.createDirectory(at: content.appendingPathComponent("native"), withIntermediateDirectories: true)
            try data.write(to: content.appendingPathComponent("plugin.json"))
            try Data("fake".utf8).write(to: content.appendingPathComponent("native/Plugin.dylib"))
            let prepared = PreparedPluginPackage(
                manifest: manifest,
                stagingRoot: staging,
                contentRoot: content,
                fileCount: 2,
                totalBytes: data.count + 4
            )
            _ = try store.installPreparedPackage(prepared)
            let detected = store.nativePluginChanged
            store.clearNativePluginChange()
            let cleared = !store.nativePluginChanged
            let ok = detected && cleared
            print("[selftest] native restart detection -> \(ok ? "OK" : "FAIL") (detected=\(detected), cleared=\(cleared))")
            return ok
        } catch {
            print("[selftest] native restart detection -> FAIL \(error)")
            return false
        }
    }

    // MARK: - 升级包 / 回滚测试

    private static func makeTestZip(directory: URL, output: URL) throws {
        try? FileManager.default.removeItem(at: output)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-qr", output.path, "."]
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw UpdateError.package("测试 zip 失败：\(message)")
        }
    }

    private static func writeTestInfoPlist(at url: URL, version: String, build: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "local.toolbox.update-test",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build,
            "CFBundleName": "Toolbox",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
    }

    private static func makeUpdatePackage(
        root: URL,
        appBundle: URL,
        version: String,
        marker: String,
        migrations: [UpdateMigration] = [],
        pluginZips: [URL] = [],
        removePlugins: [String]? = nil,
        minVersion: String? = nil,
        extraFiles: [UpdateFileSpec] = []
    ) throws -> (URL, UpdateManifest) {
        let name = "update-\(version)"
        let pkg = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: pkg)
        try FileManager.default.createDirectory(at: pkg.appendingPathComponent("payload"), withIntermediateDirectories: true)
        let markerURL = pkg.appendingPathComponent("payload/marker.txt")
        try marker.write(to: markerURL, atomically: true, encoding: .utf8)
        let markerHash = try UpdatePackage.sha256Hex(of: markerURL)
        var files = [UpdateFileSpec(source: "payload/marker.txt", target: "Contents/Resources/marker.txt", sha256: markerHash)]
        files.append(contentsOf: extraFiles)
        var plugins: [UpdatePluginSpec] = []
        if !pluginZips.isEmpty {
            try FileManager.default.createDirectory(at: pkg.appendingPathComponent("plugins"), withIntermediateDirectories: true)
            for (index, zip) in pluginZips.enumerated() {
                let destination = pkg.appendingPathComponent("plugins/p\(index).zip")
                try FileManager.default.copyItem(at: zip, to: destination)
                plugins.append(UpdatePluginSpec(source: "plugins/p\(index).zip", sha256: try UpdatePackage.sha256Hex(of: destination)))
            }
        }
        let manifest = UpdateManifest(
            format: UpdateManifest.formatName,
            formatVersion: 1,
            version: version,
            build: nil,
            name: "Toolbox \(version)",
            notes: "test",
            createdAt: "2026-12-18",
            minVersion: minVersion,
            files: files,
            plugins: plugins.isEmpty ? nil : plugins,
            removePlugins: removePlugins,
            migrations: migrations.isEmpty ? nil : migrations
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: pkg.appendingPathComponent("update.json"))
        let output = root.appendingPathComponent("\(name).toolboxupdate.zip")
        try makeTestZip(directory: pkg, output: output)
        return (output, manifest)
    }

    @MainActor
    private static func testUpdateSystem() -> Bool {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-update-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Toolbox.app", isDirectory: true)
        let suite = "toolbox.update.test.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }

        do {
            try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            try writeTestInfoPlist(
                at: app.appendingPathComponent("Contents/Info.plist"),
                version: "4.0.0",
                build: "400"
            )
            try "4.0.0".write(to: app.appendingPathComponent("Contents/Resources/marker.txt"), atomically: true, encoding: .utf8)
            let support = root.appendingPathComponent("support", isDirectory: true)
            let jsonURL = support.appendingPathComponent("modules/test/data.json")
            try FileManager.default.createDirectory(at: jsonURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try #"{"a":{"b":"old"},"keep":1}"#.write(to: jsonURL, atomically: true, encoding: .utf8)
            defaults.set("old", forKey: "update.testKey")
            let manager = UpdateManager(appBundle: app, supportDirectory: support, defaults: defaults, signApp: false)

            let migrations: [UpdateMigration] = [
                UpdateMigration(target: .defaults, op: .set, key: "update.testKey", path: nil, file: nil, from: nil, to: nil, value: .string("new")),
                UpdateMigration(target: .json, op: .set, key: nil, path: "a.b", file: "modules/test/data.json", from: nil, to: nil, value: .string("new")),
            ]

            var ok = manager.currentVersion == "4.0.0"
            let v401URL = try makeUpdatePackage(root: root, appBundle: app, version: "4.0.1", marker: "4.0.1", migrations: migrations).0
            let p401 = try UpdatePackage.prepare(from: v401URL)
            defer { UpdatePackage.cleanup(p401) }
            let plan = try manager.plan(for: p401.manifest)
            ok = ok && plan.rollbackable && !plan.isMajor && plan.currentVersion == "4.0.0" && plan.newVersion == "4.0.1"
            var state = try manager.apply(p401, installPlugin: { _ in }, removePlugin: { _ in })
            ok = ok && state.currentVersion == "4.0.1" && manager.currentVersion == "4.0.1"
                && (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/marker.txt"), encoding: .utf8)) == "4.0.1"
                && defaults.string(forKey: "update.testKey") == "new"
            if let data = try? Data(contentsOf: jsonURL),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let a = obj["a"] as? [String: Any] {
                ok = ok && (a["b"] as? String) == "new"
            } else { ok = false }
            ok = ok && state.rollback?.previousVersion == "4.0.0"
            let rollbackState = try manager.rollback()
            ok = ok && rollbackState.currentVersion == "4.0.0" && manager.currentVersion == "4.0.0"
                && rollbackState.rollback == nil
                && (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/marker.txt"), encoding: .utf8)) == "4.0.0"
                && defaults.string(forKey: "update.testKey") == "old"
            if let data = try? Data(contentsOf: jsonURL),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let a = obj["a"] as? [String: Any] {
                ok = ok && (a["b"] as? String) == "old" && (obj["keep"] as? Int) == 1
            } else { ok = false }
            var secondRollbackRejected = false
            do { _ = try manager.rollback() } catch { secondRollbackRejected = true }
            ok = ok && secondRollbackRejected

            // Beta 升级包：4.0.0 -> 4.0.2-beta.01 -> 回滚 4.0.0（SemVer 与 Info.plist 写入保持 Beta 字符串）
            let betaURL = try makeUpdatePackage(
                root: root, appBundle: app, version: "4.0.2-beta.01", marker: "4.0.2-beta.01"
            ).0
            let betaPrepared = try UpdatePackage.prepare(from: betaURL)
            defer { UpdatePackage.cleanup(betaPrepared) }
            let betaPlan = try manager.plan(for: betaPrepared.manifest)
            let betaState = try manager.apply(betaPrepared, installPlugin: { _ in }, removePlugin: { _ in })
            let betaAppliedOK = betaPlan.currentVersion == "4.0.0"
                && betaPlan.newVersion == "4.0.2-beta.01"
                && !betaPlan.isMajor
                && betaState.currentVersion == "4.0.2-beta.01"
                && betaState.rollback?.previousVersion == "4.0.0"
                && manager.currentVersion == "4.0.2-beta.01"
            let betaRollback = try manager.rollback()
            let betaRollbackOK = betaRollback.currentVersion == "4.0.0"
                && manager.currentVersion == "4.0.0"
                && betaRollback.rollback == nil
                && (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/marker.txt"), encoding: .utf8)) == "4.0.0"
            ok = ok && betaAppliedOK && betaRollbackOK
            print("[selftest] beta update package -> \(betaAppliedOK && betaRollbackOK ? "OK" : "FAIL") (apply=\(betaAppliedOK), rollback=\(betaRollbackOK))")

            // 迁移中途失败：自动恢复 app、默认值和 JSON 文件
            let failingMigrations: [UpdateMigration] = [
                UpdateMigration(target: .defaults, op: .set, key: "update.testKey", path: nil, file: nil, from: nil, to: nil, value: .string("broken")),
                UpdateMigration(target: .json, op: .remove, key: nil, path: "a", file: "modules/test/missing.json", from: nil, to: nil, value: nil),
            ]
            let badURL = try makeUpdatePackage(root: root, appBundle: app, version: "4.0.9", marker: "4.0.9", migrations: failingMigrations).0
            let badPrepared = try UpdatePackage.prepare(from: badURL)
            defer { UpdatePackage.cleanup(badPrepared) }
            var failedApplyRejected = false
            var failedApplyMessage = ""
            do { _ = try manager.apply(badPrepared, installPlugin: { _ in }, removePlugin: { _ in }) } catch {
                failedApplyRejected = true
                failedApplyMessage = error.localizedDescription
            }
            let badRolledBack = manager.currentVersion == "4.0.0"
                && (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/marker.txt"), encoding: .utf8)) == "4.0.0"
                && defaults.string(forKey: "update.testKey") == "old"
                && manager.loadState().rollback == nil
            // C25-01：恢复成功时展示原始更新错误，不应误报“自动恢复未完成”，也不得遗留事务日志。
            let recoveryMessageCorrect = !failedApplyMessage.contains("自动恢复未完成")
                && !failedApplyMessage.contains("恢复错误") && !failedApplyMessage.contains("Automatic recovery was incomplete")
            let pendingJournalGone = !FileManager.default.fileExists(
                atPath: manager.updatesDirectory.appendingPathComponent(".pending-update.json").path
            )
            ok = ok && failedApplyRejected && badRolledBack && recoveryMessageCorrect && pendingJournalGone
            print("[selftest] update recovery message -> \(recoveryMessageCorrect && pendingJournalGone ? "OK" : "FAIL") (message=\(failedApplyMessage), journalGone=\(pendingJournalGone))")

            // 4.0.1 -> 4.1.0 只保留 4.0.1 回滚点
            let p401b = try UpdatePackage.prepare(from: v401URL)
            defer { UpdatePackage.cleanup(p401b) }
            _ = try manager.apply(p401b, installPlugin: { _ in }, removePlugin: { _ in })
            let v410URL = try makeUpdatePackage(root: root, appBundle: app, version: "4.1.0", marker: "4.1.0").0
            let p410 = try UpdatePackage.prepare(from: v410URL)
            defer { UpdatePackage.cleanup(p410) }
            state = try manager.apply(p410, installPlugin: { _ in }, removePlugin: { _ in })
            ok = ok && state.rollback?.previousVersion == "4.0.1"
            let rb = try manager.rollback()
            ok = ok && rb.currentVersion == "4.0.1" && manager.currentVersion == "4.0.1"

            // C28-06：先保留一个有效回滚点（4.0.1 → 4.1.1 小版本），大版本成功后必须把它一并清掉。
            let v411URL = try makeUpdatePackage(root: root, appBundle: app, version: "4.1.1", marker: "4.1.1").0
            let p411 = try UpdatePackage.prepare(from: v411URL)
            defer { UpdatePackage.cleanup(p411) }
            _ = try manager.apply(p411, installPlugin: { _ in }, removePlugin: { _ in })
            ok = ok && FileManager.default.fileExists(atPath: manager.rollbackDirectory.path)

            // 5.0.0 大更新不可回滚
            let v500URL = try makeUpdatePackage(root: root, appBundle: app, version: "5.0.0", marker: "5.0.0").0
            let p500 = try UpdatePackage.prepare(from: v500URL)
            defer { UpdatePackage.cleanup(p500) }
            state = try manager.apply(p500, installPlugin: { _ in }, removePlugin: { _ in })
            ok = ok && state.rollback == nil && state.history.last?.major == true && manager.currentVersion == "5.0.0"
                && !FileManager.default.fileExists(atPath: manager.rollbackDirectory.path)
            var majorRollbackRejected = false
            do { _ = try manager.rollback() } catch { majorRollbackRejected = true }
            ok = ok && majorRollbackRejected

            var downgradeRejected = false
            do {
                let old = try UpdatePackage.prepare(from: v401URL)
                defer { UpdatePackage.cleanup(old) }
                _ = try manager.plan(for: old.manifest)
            } catch { downgradeRejected = true }
            ok = ok && downgradeRejected

            // 哈希篡改 / 路径越界
            let tamperedURL = try makeUpdatePackage(root: root, appBundle: app, version: "5.0.1", marker: "x").0
            let tamperedPkg = root.appendingPathComponent("update-5.0.1")
            try "tampered".write(to: tamperedPkg.appendingPathComponent("payload/marker.txt"), atomically: true, encoding: .utf8)
            try makeTestZip(directory: tamperedPkg, output: tamperedURL)
            var hashRejected = false
            do { _ = try UpdatePackage.prepare(from: tamperedURL) } catch { hashRejected = true }
            ok = ok && hashRejected
            ok = ok && !UpdatePackage.isSafeRelative("../evil") && !UpdatePackage.isSafeRelative("/tmp/x")
            ok = ok && UpdatePackage.isSafeRelative("payload/marker.txt")

            print("[selftest] update system -> \(ok ? "OK" : "FAIL") (rollback=\(rollbackState.currentVersion), majorNoRollback=\(majorRollbackRejected), hash=\(hashRejected))")
            return ok
        } catch {
            print("[selftest] update system -> FAIL \(error)")
            return false
        }
    }

    private static func makeSimplePluginPackage(root: URL, version: String, title: String) throws -> URL {
        let dir = root.appendingPathComponent("plugin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifest = """
        {
          "schemaVersion": 1,
          "id": "com.example.update-test",
          "name": "\(title)",
          "version": "\(version)",
          "permissions": [],
          "fields": [],
          "actions": [{"id": "s", "title": "Show", "kind": "show_text", "text": "\(title)"}]
        }
        """
        try manifest.write(to: dir.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
        let out = root.appendingPathComponent("plugin-\(UUID().uuidString).zip")
        try makeTestZip(directory: dir, output: out)
        return out
    }

    @MainActor
    private static func testUpdatePlugins() -> Bool {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-update-plugin-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Toolbox.app", isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        // C13-03：使用独立 suite 注入 PluginStore / UpdateManager，绝不读写真实共享 defaults。
        let isolated = IsolatedDefaults("update-plugins")
        guard let pluginDefaults = isolated.defaults else { return false }
        let pluginStore = PluginStore(
            directory: support.appendingPathComponent("plugins", isDirectory: true),
            observesChanges: false,
            defaults: pluginDefaults
        )
        do {
            try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            try writeTestInfoPlist(at: app.appendingPathComponent("Contents/Info.plist"), version: "4.0.0", build: "400")
            try "4.0.0".write(to: app.appendingPathComponent("Contents/Resources/marker.txt"), atomically: true, encoding: .utf8)
            let manager = UpdateManager(appBundle: app, supportDirectory: support, defaults: pluginDefaults, signApp: false)

            let pluginV1 = try makeSimplePluginPackage(root: root, version: "1.0.0", title: "Update Plugin v1")
            let p1 = try PluginPackage.prepare(from: pluginV1)
            defer { PluginPackage.cleanup(p1) }
            _ = try pluginStore.installPreparedPackage(p1)
            pluginStore.setTrusted("com.example.update-test", true)
            let pluginV2 = try makeSimplePluginPackage(root: root, version: "1.1.0", title: "Update Plugin v2")
            let updateURL = try makeUpdatePackage(root: root, appBundle: app, version: "4.0.2", marker: "4.0.2", pluginZips: [pluginV2]).0
            let prepared = try UpdatePackage.prepare(from: updateURL)
            defer { UpdatePackage.cleanup(prepared) }
            let state = try manager.apply(
                prepared,
                installPlugin: { package in
                    _ = try pluginStore.installPreparedPackage(package, preserveTrust: true)
                },
                removePlugin: { id in
                    try pluginStore.uninstall(id: id)
                },
                refreshPlugins: { pluginStore.load() }
            )
            var ok = pluginStore.plugin(id: "com.example.update-test")?.manifest.version == "1.1.0"
                && pluginStore.isTrusted("com.example.update-test")
                && state.rollback?.previousVersion == "4.0.0"
            _ = try manager.rollback { pluginStore.load() }
            ok = ok && pluginStore.plugin(id: "com.example.update-test")?.manifest.version == "1.0.0"
                && pluginStore.isTrusted("com.example.update-test")

            // 升级移除插件 + 回滚恢复（插件数据与信任状态）
            let removeURL = try makeUpdatePackage(
                root: root, appBundle: app, version: "4.0.3", marker: "4.0.3",
                removePlugins: ["com.example.update-test"]
            ).0
            let removePrepared = try UpdatePackage.prepare(from: removeURL)
            defer { UpdatePackage.cleanup(removePrepared) }
            _ = try manager.apply(
                removePrepared,
                installPlugin: { _ in },
                removePlugin: { id in try pluginStore.removeForUpdate(id: id) },
                refreshPlugins: { pluginStore.load() }
            )
            let removed = pluginStore.plugin(id: "com.example.update-test") == nil
            _ = try manager.rollback { pluginStore.load() }
            let restoredVersion = pluginStore.plugin(id: "com.example.update-test")?.manifest.version
            let restoredTrust = pluginStore.isTrusted("com.example.update-test")
            let restored = restoredVersion == "1.0.0" && restoredTrust
            ok = ok && removed && restored
            print("[selftest] update plugins/trust -> \(ok ? "OK" : "FAIL") (remove=\(removed), restore=\(restored), version=\(restoredVersion ?? "nil"), trust=\(restoredTrust))")
            return ok
        } catch {
            print("[selftest] update plugins/trust -> FAIL \(error)")
            return false
        }
    }

    @MainActor
    private static func testUpdateRollbackMissingSnapshot() -> Bool {
        // R3-03：回滚快照缺失某个 JSON 时，rollback 必须报错且不得删除现网同名 JSON。
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-update-r303-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Toolbox.app", isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let suite = "toolbox.selftest.r303.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }

        do {
            try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            try writeTestInfoPlist(at: app.appendingPathComponent("Contents/Info.plist"), version: "4.0.0", build: "400")
            try "4.0.0".write(to: app.appendingPathComponent("Contents/Resources/marker.txt"), atomically: true, encoding: .utf8)
            let jsonURL = support.appendingPathComponent("modules/test/data.json")
            try FileManager.default.createDirectory(at: jsonURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try #"{"a":{"b":"old"},"keep":1}"#.write(to: jsonURL, atomically: true, encoding: .utf8)
            let manager = UpdateManager(appBundle: app, supportDirectory: support, defaults: defaults, signApp: false)

            let migrations: [UpdateMigration] = [
                UpdateMigration(target: .json, op: .set, key: nil, path: "a.b", file: "modules/test/data.json", from: nil, to: nil, value: .string("new")),
            ]
            let url = try makeUpdatePackage(root: root, appBundle: app, version: "4.0.1", marker: "4.0.1", migrations: migrations).0
            let prepared = try UpdatePackage.prepare(from: url)
            defer { UpdatePackage.cleanup(prepared) }
            _ = try manager.apply(prepared, installPlugin: { _ in }, removePlugin: { _ in })

            // 删除回滚快照里的 JSON，模拟快照不完整
            let snapshotJSON = manager.rollbackDirectory
                .appendingPathComponent("migrations/files/modules/test/data.json")
            let snapshotExisted = FileManager.default.fileExists(atPath: snapshotJSON.path)
            if snapshotExisted { try FileManager.default.removeItem(at: snapshotJSON) }

            var rollbackThrew = false
            do { _ = try manager.rollback() } catch { rollbackThrew = true }
            let liveExists = FileManager.default.fileExists(atPath: jsonURL.path)
            let liveContent = (try? String(contentsOf: jsonURL, encoding: .utf8)) ?? ""
            let liveIntact = liveExists && liveContent.contains("\"new\"") && liveContent.contains("\"keep\"")
            let ok = snapshotExisted && rollbackThrew && liveIntact
            print("[selftest] update rollback missing snapshot -> \(ok ? "OK" : "FAIL") (snapshotExisted=\(snapshotExisted), rollbackThrew=\(rollbackThrew), liveExists=\(liveExists), liveIntact=\(liveIntact))")
            return ok
        } catch {
            print("[selftest] update rollback missing snapshot -> FAIL \(error)")
            return false
        }
    }

    private static func testGitHubUpdateParsing() -> Bool {
        let json = """
        {"tag_name":"v4.0.5","name":"Toolbox v4.0.5","body":"更新说明","draft":false,"prerelease":false,"assets":[
          {"name":"Toolbox-4.0.5-macOS-arm64.zip","browser_download_url":"https://github.com/sxbdgrjm/toolbox/releases/download/v4.0.5/Toolbox-4.0.5-macOS-arm64.zip","size":5000000},
          {"name":"Toolbox-4.0.5.toolboxupdate.zip","browser_download_url":"https://github.com/sxbdgrjm/toolbox/releases/download/v4.0.5/Toolbox-4.0.5.toolboxupdate.zip","size":2400000}
        ]}
        """
        var update: GitHubUpdate?
        var sameVersion: GitHubUpdate?
        do {
            update = try GitHubUpdateService.parseLatestRelease(Data(json.utf8), currentVersion: "4.0.4")
            sameVersion = try GitHubUpdateService.parseLatestRelease(Data(json.utf8), currentVersion: "4.0.5")
        } catch {
            print("[selftest] github update parse: unexpected error \(error) -> FAIL")
            return false
        }
        let badURL: Bool
        do {
            _ = try GitHubUpdateService.parseLatestRelease(
                Data(json.replacingOccurrences(of: "https://github.com/", with: "https://evil.example/").utf8),
                currentVersion: "4.0.4"
            )
            badURL = false
        } catch {
            badURL = true
        }
        let ok = update?.version.description == "4.0.5"
            && update?.assetName == "Toolbox-4.0.5.toolboxupdate.zip"
            && update?.downloadURL.host == "github.com"
            && update?.notes == "更新说明"
            && sameVersion == nil
            && badURL
        print("[selftest] github update parse: \(ok ? "OK" : "FAIL")")
        return ok
    }

    private static func testGitHubUpdateHardening() -> Bool {
        // R3-04：资产名必须严格匹配 Toolbox-<version>.toolboxupdate.zip；
        // 重定向只允许官方 GitHub 域名；下载大小必须等于 Release 声明。
        let json = """
        {"tag_name":"v4.0.1","name":"Toolbox v4.0.1","body":"","draft":false,"prerelease":false,"assets":[
          {"name":"Toolbox-4.0.10.toolboxupdate.zip","browser_download_url":"https://github.com/sxbdgrjm/toolbox/releases/download/v4.0.1/Toolbox-4.0.10.toolboxupdate.zip","size":2400000}
        ]}
        """
        var wrongVersionRejected = false
        do {
            _ = try GitHubUpdateService.parseLatestRelease(Data(json.utf8), currentVersion: "4.0.0")
        } catch {
            wrongVersionRejected = true
        }
        // 严格同名资产仍应匹配
        let goodJSON = json.replacingOccurrences(of: "Toolbox-4.0.10.toolboxupdate.zip", with: "Toolbox-4.0.1.toolboxupdate.zip")
        var exactMatched = false
        if let update = try? GitHubUpdateService.parseLatestRelease(Data(goodJSON.utf8), currentVersion: "4.0.0") {
            exactMatched = update.version.description == "4.0.1"
                && update.assetName == "Toolbox-4.0.1.toolboxupdate.zip"
        }

        // 重定向白名单：只允许 github.com / *.githubusercontent.com 的 https 地址。
        let redirectOK: Bool = {
            let allowedDownload = URL(string: "https://objects.githubusercontent.com/github-production-release-asset/1/2")!
            let allowedGitHub = URL(string: "https://github.com/sxbdgrjm/toolbox/releases/download/v4.0.1/x.zip")!
            let evil = URL(string: "https://evil.example/x.zip")!
            let lookalike = URL(string: "https://github.com.evil.example/x.zip")!
            let insecure = URL(string: "http://github.com/x.zip")!
            let api = URL(string: "https://api.github.com/repos/sxbdgrjm/toolbox/releases/latest")!
            return GitHubUpdateService.isAllowedRedirect(allowedDownload, for: .download)
                && GitHubUpdateService.isAllowedRedirect(allowedGitHub, for: .download)
                && !GitHubUpdateService.isAllowedRedirect(evil, for: .download)
                && !GitHubUpdateService.isAllowedRedirect(lookalike, for: .download)
                && !GitHubUpdateService.isAllowedRedirect(insecure, for: .download)
                && GitHubUpdateService.isAllowedRedirect(api, for: .releaseAPI)
                && !GitHubUpdateService.isAllowedRedirect(api, for: .download)
        }()

        // 声明大小不一致：拒绝并清理落盘文件；一致时正常落盘。
        var sizeMismatchRejected = false
        var mismatchCleaned = false
        var matchedOK = false
        let finalizeDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-gh-finalize-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: finalizeDir) }
        do {
            let downloadURL = URL(string: "https://github.com/sxbdgrjm/toolbox/releases/download/v4.0.1/Toolbox-4.0.1.toolboxupdate.zip")!
            guard let version = SemVer("4.0.1") else { return false }
            func makeUpdate(size: Int) -> GitHubUpdate {
                GitHubUpdate(
                    version: version,
                    tag: "v4.0.1",
                    name: "Toolbox 4.0.1",
                    notes: "",
                    assetName: "Toolbox-4.0.1.toolboxupdate.zip",
                    downloadURL: downloadURL,
                    size: size
                )
            }
            guard let response = HTTPURLResponse(
                url: downloadURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            ) else { return false }
            let tempBytes = Data("hello".utf8)
            let mismatchedTemp = FileManager.default.temporaryDirectory
                .appendingPathComponent("toolbox-gh-temp-\(UUID().uuidString).zip")
            defer { try? FileManager.default.removeItem(at: mismatchedTemp) }
            try tempBytes.write(to: mismatchedTemp)
            do {
                _ = try GitHubUpdateService.finalizeDownload(
                    temporaryURL: mismatchedTemp,
                    response: response,
                    update: makeUpdate(size: tempBytes.count - 1),
                    assetName: "Toolbox-4.0.1.toolboxupdate.zip",
                    redirectGuard: GitHubRedirectGuard(policy: .download),
                    directory: finalizeDir
                )
            } catch {
                sizeMismatchRejected = true
            }
            mismatchCleaned = relativeFiles(under: finalizeDir).isEmpty

            let matchedTemp = FileManager.default.temporaryDirectory
                .appendingPathComponent("toolbox-gh-temp-\(UUID().uuidString).zip")
            defer { try? FileManager.default.removeItem(at: matchedTemp) }
            try tempBytes.write(to: matchedTemp)
            if let finalized = try? GitHubUpdateService.finalizeDownload(
                temporaryURL: matchedTemp,
                response: response,
                update: makeUpdate(size: tempBytes.count),
                assetName: "Toolbox-4.0.1.toolboxupdate.zip",
                redirectGuard: GitHubRedirectGuard(policy: .download),
                directory: finalizeDir
            ) {
                matchedOK = FileManager.default.fileExists(atPath: finalized.path)
                    && finalized.lastPathComponent == "Toolbox-4.0.1.toolboxupdate.zip"
            }
        } catch {
            print("[selftest] github update hardening setup error: \(error)")
        }

        let ok = wrongVersionRejected && exactMatched && redirectOK
            && sizeMismatchRejected && mismatchCleaned && matchedOK
        print("[selftest] github update hardening -> \(ok ? "OK" : "FAIL") (wrongVersionRejected=\(wrongVersionRejected), exactMatched=\(exactMatched), redirect=\(redirectOK), sizeMismatch=\(sizeMismatchRejected), cleaned=\(mismatchCleaned), matched=\(matchedOK))")
        return ok
    }

    private static func testBetaUpdateChannel() -> Bool {
        // Beta 版本规则：x.y.z-beta.xx；同核心版本稳定版高于 Beta，Beta 序号递增。
        guard let beta1 = SemVer("4.2.0-beta.01"),
              let beta2 = SemVer("4.2.0-beta.02"),
              let stable420 = SemVer("4.2.0"),
              let stable410 = SemVer("4.1.0") else {
            print("[selftest] beta update channel: SemVer parse failed -> FAIL")
            return false
        }
        let semverOK = beta1.description == "4.2.0-beta.01"
            && beta1.isBeta && !stable420.isBeta
            && stable410 < beta1 && beta1 < beta2 && beta2 < stable420
            && !(stable420 < beta2)
            && SemVer("4.2.0-beta.99") != nil
        let invalidVersions = [
            "4.2.0-beta.1", "4.2.0-beta.001", "4.2.0-beta.00",
            "4.2.0-beta.100", "4.2.0-rc.01", "4.2.0-beta", "4.2.0.1",
        ]
        let invalidRejected = invalidVersions.allSatisfy { SemVer($0) == nil }

        func release(
            tag: String,
            version: String,
            prerelease: Bool,
            draft: Bool = false,
            assetTag: String? = nil
        ) -> String {
            let asset = "Toolbox-\(version).toolboxupdate.zip"
            let pathTag = assetTag ?? tag
            return """
            {"tag_name":"\(tag)","name":"Toolbox \(tag)","body":"beta notes","draft":\(draft),"prerelease":\(prerelease),"assets":[
              {"name":"\(asset)","browser_download_url":"https://github.com/sxbdgrjm/toolbox/releases/download/\(pathTag)/\(asset)","size":12345}
            ]}
            """
        }

        let listJSON = "[" + [
            release(tag: "v4.3.0-beta.01", version: "4.3.0-beta.01", prerelease: true, draft: true),
            release(tag: "v4.3.0-beta.02", version: "4.3.0-beta.02", prerelease: false),
            release(tag: "v4.2.0-beta.01", version: "4.2.0-beta.01", prerelease: true),
            release(tag: "v4.1.0", version: "4.1.0", prerelease: false),
        ].joined(separator: ",") + "]"

        var selected: GitHubUpdate?
        var parseError: Error?
        do {
            selected = try GitHubUpdateService.parseBetaReleases(Data(listJSON.utf8), currentVersion: "4.1.0")
        } catch {
            parseError = error
        }
        let betaSelected = parseError == nil
            && selected?.version.description == "4.2.0-beta.01"
            && selected?.tag == "v4.2.0-beta.01"
            && selected?.assetName == "Toolbox-4.2.0-beta.01.toolboxupdate.zip"
            && selected?.downloadURL.path == "/sxbdgrjm/toolbox/releases/download/v4.2.0-beta.01/Toolbox-4.2.0-beta.01.toolboxupdate.zip"

        let noUpdateAtSameBeta: Bool
        do {
            noUpdateAtSameBeta = try GitHubUpdateService.parseBetaReleases(
                Data(listJSON.utf8), currentVersion: "4.2.0-beta.01"
            ) == nil
        } catch {
            noUpdateAtSameBeta = false
        }

        // 正式版 4.2.0 高于所有 4.2.0-beta.xx；正式版发布后 Beta 通道应升级到正式版，且正式版用户不应看到更低/同核心 Beta。
        let stableListJSON = "[" + [
            release(tag: "v4.2.0-beta.01", version: "4.2.0-beta.01", prerelease: true),
            release(tag: "v4.2.0-beta.02", version: "4.2.0-beta.02", prerelease: true),
            release(tag: "v4.2.0", version: "4.2.0", prerelease: false),
        ].joined(separator: ",") + "]"
        var stableSelected: GitHubUpdate?
        var stableSelectError: Error?
        do {
            stableSelected = try GitHubUpdateService.parseBetaReleases(Data(stableListJSON.utf8), currentVersion: "4.2.0-beta.01")
        } catch {
            stableSelectError = error
        }
        let stableBeatsBeta = stableSelectError == nil && stableSelected?.version.description == "4.2.0"
        let stableUserNoBeta: Bool
        do {
            stableUserNoBeta = try GitHubUpdateService.parseBetaReleases(
                Data(stableListJSON.utf8), currentVersion: "4.2.0"
            ) == nil
        } catch {
            stableUserNoBeta = false
        }

        // 正式通道（/releases/latest）必须拒绝 Beta：标记 prerelease 的直接忽略；误标为正式版则报错。
        let prereleaseIgnored: Bool
        do {
            prereleaseIgnored = try GitHubUpdateService.parseLatestRelease(
                Data(release(tag: "v4.2.0-beta.01", version: "4.2.0-beta.01", prerelease: true).utf8),
                currentVersion: "4.1.0"
            ) == nil
        } catch {
            prereleaseIgnored = true
        }
        var betaMarkedStableRejected = false
        do {
            _ = try GitHubUpdateService.parseLatestRelease(
                Data(release(tag: "v4.2.0-beta.01", version: "4.2.0-beta.01", prerelease: false).utf8),
                currentVersion: "4.1.0"
            )
        } catch {
            betaMarkedStableRejected = true
        }

        // 资产下载地址的 tag 路径必须与 Release tag 一致。
        let badPathJSON = "[" + release(
            tag: "v4.2.0-beta.01", version: "4.2.0-beta.01", prerelease: true, assetTag: "v4.2.0-beta.00"
        ) + "]"
        var badPathRejected = false
        do {
            _ = try GitHubUpdateService.parseBetaReleases(Data(badPathJSON.utf8), currentVersion: "4.1.0")
        } catch {
            badPathRejected = true
        }

        let ok = semverOK && invalidRejected && betaSelected && noUpdateAtSameBeta
            && stableBeatsBeta && stableUserNoBeta
            && prereleaseIgnored && betaMarkedStableRejected && badPathRejected
        print("[selftest] beta update channel -> \(ok ? "OK" : "FAIL") (semver=\(semverOK), invalid=\(invalidRejected), selected=\(betaSelected), sameBeta=\(noUpdateAtSameBeta), stableBeatsBeta=\(stableBeatsBeta), stableUserNoBeta=\(stableUserNoBeta), stableReject=\(prereleaseIgnored && betaMarkedStableRejected), badPath=\(badPathRejected), parseError=\(String(describing: parseError)))")
        return ok
    }

    /// Beta 5 回归：GitHub API 限流/不可达时，用 Release Atom 源确认“已是最新版”或提示手动下载。
    private static func testGitHubUpdateFallback() -> Bool {
        guard let beta04 = SemVer("4.2.0-beta.04") else { return false }
        let atom = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Release notes from toolbox</title>
          <entry>
            <id>tag:github.com,2008:Repository/1/v4.2.0-beta.04</id>
            <link rel="alternate" type="text/html" href="https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0-beta.04"/>
            <title>Toolbox v4.2.0-beta.04</title>
          </entry>
          <entry>
            <link rel="alternate" type="text/html" href="https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0-beta.03"/>
            <title>Toolbox v4.2.0-beta.03</title>
          </entry>
          <entry>
            <link rel="alternate" type="text/html" href="https://github.com/sxbdgrjm/toolbox/releases/tag/v4.1.0"/>
            <title>Toolbox v4.1.0</title>
          </entry>
          <entry>
            <link rel="alternate" type="text/html" href="https://github.com/other/toolbox/releases/tag/v9.9.9"/>
            <title>Other v9.9.9</title>
          </entry>
        </feed>
        """
        var parsedTags: [String] = []
        var atomParseOK = false
        do {
            parsedTags = try GitHubUpdateService.parseReleaseTagsFromAtom(Data(atom.utf8))
            atomParseOK = parsedTags == ["v4.2.0-beta.04", "v4.2.0-beta.03", "v4.1.0"]
        } catch {
            atomParseOK = false
        }
        var malformedRejected = false
        do { _ = try GitHubUpdateService.parseReleaseTagsFromAtom(Data("not xml".utf8)) } catch { malformedRejected = true }
        var foreignFeedRejected = false
        do {
            _ = try GitHubUpdateService.parseReleaseTagsFromAtom(
                Data("<feed><entry><link href=\"https://github.com/other/toolbox/releases/tag/v1.0.0\"/></entry></feed>".utf8)
            )
        } catch { foreignFeedRejected = true }

        func fallback(_ current: String, _ beta: Bool) -> GitHubUpdateCheckResult? {
            try? GitHubUpdateService.fallbackResult(
                tags: parsedTags,
                currentVersion: current,
                includeBeta: beta,
                reason: "rate limited"
            )
        }
        let betaLatest = fallback("4.2.0-beta.04", true) == .upToDate(viaFallback: true)
        let betaLatestNoBeta = fallback("4.2.0-beta.04", false) == .upToDate(viaFallback: true)
        let betaOlderManual = fallback("4.2.0-beta.03", true) == .manualUpdate(
            version: beta04,
            tag: "v4.2.0-beta.04",
            reason: "rate limited"
        )
        let stableUserNoBeta = fallback("4.1.0", false) == .upToDate(viaFallback: true)
        let stableUserBeta = fallback("4.1.0", true) == .manualUpdate(
            version: beta04,
            tag: "v4.2.0-beta.04",
            reason: "rate limited"
        )
        let fallbackErrors = GitHubUpdateService.shouldUseAtomFallback(GitHubUpdateError.rateLimited)
            && GitHubUpdateService.shouldUseAtomFallback(GitHubUpdateError.network("offline"))
            && GitHubUpdateService.shouldUseAtomFallback(GitHubUpdateError.httpStatus(503))
            && !GitHubUpdateService.shouldUseAtomFallback(GitHubUpdateError.invalidRelease("bad"))
            && !GitHubUpdateService.shouldUseAtomFallback(GitHubUpdateError.invalidCurrentVersion)
        let page = GitHubUpdateService.releasePageURL(forTag: "v4.2.0-beta.04")?.absoluteString
                == "https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0-beta.04"
            && GitHubUpdateService.releasePageURL(forTag: "v4.2.0-beta.04/../../evil") == nil
        let ok = atomParseOK && malformedRejected && foreignFeedRejected && betaLatest && betaLatestNoBeta
            && betaOlderManual && stableUserNoBeta && stableUserBeta && fallbackErrors && page
        print("[selftest] github update fallback -> \(ok ? "OK" : "FAIL") (parse=\(atomParseOK), malformed=\(malformedRejected), foreign=\(foreignFeedRejected), latest=\(betaLatest && betaLatestNoBeta), manual=\(betaOlderManual), stable=\(stableUserNoBeta && stableUserBeta), errors=\(fallbackErrors), page=\(page))")
        return ok
    }

    /// 01/02 回归：回滚预检失败不消耗 JSON 快照；失败后当前插件与 JSON 完整保留，补快照后可重试成功。
    private static func testUpdateRollbackTransaction() -> Bool {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("toolbox-rollback-tx-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Toolbox.app", isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let rollback = support.appendingPathComponent("updates/rollback", isDirectory: true)
        let pluginMarker = support.appendingPathComponent("plugins/user/marker.txt")
        let jsonA = support.appendingPathComponent("a.json")
        let jsonB = support.appendingPathComponent("b.json")
        let snapA = rollback.appendingPathComponent("migrations/files/a.json")
        let snapB = rollback.appendingPathComponent("migrations/files/b.json")
        let snapBlocked = rollback.appendingPathComponent("migrations/files/blocked/b.json")
        let blockedTarget = support.appendingPathComponent("blocked")
        do {
            try fm.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            try writeTestInfoPlist(at: app.appendingPathComponent("Contents/Info.plist"), version: "4.2.0", build: "4.2.0")
            try "new".write(to: app.appendingPathComponent("Contents/Resources/marker.txt"), atomically: true, encoding: .utf8)
            // 回滚快照 App（旧版本）与迁移快照
            try fm.createDirectory(at: rollback.appendingPathComponent("app/Contents/Resources"), withIntermediateDirectories: true)
            try writeTestInfoPlist(at: rollback.appendingPathComponent("app/Contents/Info.plist"), version: "4.1.0", build: "4.1.0")
            try fm.createDirectory(at: snapA.deletingLastPathComponent(), withIntermediateDirectories: true)
            try #"{"old":"a"}"#.write(to: snapA, atomically: true, encoding: .utf8)
            // 当前状态：升级后新增的插件数据、当前 JSON
            try fm.createDirectory(at: pluginMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "current-plugin-marker".write(to: pluginMarker, atomically: true, encoding: .utf8)
            try #"{"cur":"a"}"#.write(to: jsonA, atomically: true, encoding: .utf8)
            try #"{"cur":"b"}"#.write(to: jsonB, atomically: true, encoding: .utf8)
            // b.json 快照暂缺（故障夹具）
            let record = UpdateRollbackRecord(
                previousVersion: "4.1.0", appliedVersion: "4.2.0", appliedAt: 0,
                defaultsKeys: [], jsonFiles: ["a.json", "b.json", "blocked/b.json"], existedFiles: ["a.json", "b.json", "blocked/b.json"],
                hadPluginsDirectory: false
            )
            let state = UpdateState(currentVersion: "4.2.0", rollback: record, history: [])
            try fm.createDirectory(at: support.appendingPathComponent("updates"), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: support.appendingPathComponent("updates/state.json"))
            let manager = UpdateManager(appBundle: app, supportDirectory: support, defaults: nil, signApp: false)

            var firstThrew = false
            do { _ = try manager.rollback() } catch { firstThrew = true }
            let snapshotIntact = (try? String(contentsOf: snapA, encoding: .utf8)) == #"{"old":"a"}"#
            let pluginIntact = (try? String(contentsOf: pluginMarker, encoding: .utf8)) == "current-plugin-marker"
            let currentAIntact = (try? String(contentsOf: jsonA, encoding: .utf8)) == #"{"cur":"a"}"#
            let currentBIntact = (try? String(contentsOf: jsonB, encoding: .utf8)) == #"{"cur":"b"}"#
            let rollbackStillThere = fm.fileExists(atPath: rollback.path)

            // 补齐 b 快照，并在迁移阶段注入“第三份目标父路径被文件占用”的写入失败，
            // 验证已恢复的插件/JSON/当前 App 会被撤销回滚前，且原回滚点仍可重试。
            try #"{"old":"b"}"#.write(to: snapB, atomically: true, encoding: .utf8)
            try fm.createDirectory(at: snapBlocked.deletingLastPathComponent(), withIntermediateDirectories: true)
            try #"{"old":"blocked"}"#.write(to: snapBlocked, atomically: true, encoding: .utf8)
            try "not-a-directory".write(to: blockedTarget, atomically: true, encoding: .utf8)
            let snapAIntactBeforeRetry = (try? String(contentsOf: snapA, encoding: .utf8)) == #"{"old":"a"}"#
            var signFailureThrew = false
            do { _ = try manager.rollback() } catch { signFailureThrew = true }
            try? fm.removeItem(at: blockedTarget)
            let undoRestored = signFailureThrew
                && (try? String(contentsOf: pluginMarker, encoding: .utf8)) == "current-plugin-marker"
                && (try? String(contentsOf: jsonA, encoding: .utf8)) == #"{"cur":"a"}"#
                && (try? String(contentsOf: jsonB, encoding: .utf8)) == #"{"cur":"b"}"#
                && fm.fileExists(atPath: rollback.path)
                && (try? String(contentsOf: snapA, encoding: .utf8)) == #"{"old":"a"}"#
                && (try? String(contentsOf: snapB, encoding: .utf8)) == #"{"old":"b"}"#
                && manager.currentVersion == "4.2.0"
            var retryError = ""
            var rolled: UpdateState?
            do { rolled = try manager.rollback() } catch { retryError = error.localizedDescription }
            let retryOK = rolled?.currentVersion == "4.1.0" && manager.currentVersion == "4.1.0"
                && snapAIntactBeforeRetry
                && (try? String(contentsOf: jsonA, encoding: .utf8)) == #"{"old":"a"}"#
                && (try? String(contentsOf: jsonB, encoding: .utf8)) == #"{"old":"b"}"#
                && !fm.fileExists(atPath: rollback.path)
                && !fm.fileExists(atPath: pluginMarker.path)
            if !retryOK {
                print("[selftest] rollback retry detail: err=\(retryError) rolled=\(rolled?.currentVersion ?? "nil") current=\(manager.currentVersion) a=\((try? String(contentsOf: jsonA, encoding: .utf8)) ?? "nil") b=\((try? String(contentsOf: jsonB, encoding: .utf8)) ?? "nil") rollbackExists=\(fm.fileExists(atPath: rollback.path)) pluginExists=\(fm.fileExists(atPath: pluginMarker.path))")
            }
            let ok = firstThrew && snapshotIntact && pluginIntact && currentAIntact && currentBIntact
                && rollbackStillThere && undoRestored && retryOK
            print("[selftest] update rollback transaction -> \(ok ? "OK" : "FAIL") (firstThrew=\(firstThrew), snapshotIntact=\(snapshotIntact), pluginIntact=\(pluginIntact), currentA=\(currentAIntact), currentB=\(currentBIntact), undo=\(undoRestored), retry=\(retryOK))")
            return ok
        } catch {
            print("[selftest] update rollback transaction -> FAIL \(error)")
            return false
        }
    }

    /// 02 回归：旧版有插件目录，且涉及 defaults/JSON 迁移；在重签阶段注入失败。
    /// 失败后插件、JSON、偏好、当前 App 与回滚点必须与回滚前一致；移除故障后原回滚点仍可重试成功。
    private static func testUpdateRollbackUndoStages() -> Bool {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("toolbox-rollback-stages-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Toolbox.app", isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let rollback = support.appendingPathComponent("updates/rollback", isDirectory: true)
        let currentPlugin = support.appendingPathComponent("plugins/user/current.txt")
        let oldPlugin = support.appendingPathComponent("plugins/old/old.txt")
        let oldPluginSnapshot = rollback.appendingPathComponent("plugins/old/old.txt")
        let jsonCurrent = support.appendingPathComponent("modules/test/data.json")
        let jsonSnapshot = rollback.appendingPathComponent("migrations/files/modules/test/data.json")
        let snapshotApp = rollback.appendingPathComponent("app", isDirectory: true)
        let badHelper = snapshotApp.appendingPathComponent("Contents/Library/Helper/ToolboxAgent.app")
        let suite = "toolbox.rollback.stage.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        do {
            // 当前 App（4.2.0）与旧版 App 快照（4.1.0）。
            try fm.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            try writeTestInfoPlist(at: app.appendingPathComponent("Contents/Info.plist"), version: "4.2.0", build: "4.2.0")
            try "new".write(to: app.appendingPathComponent("Contents/Resources/marker.txt"), atomically: true, encoding: .utf8)
            try fm.createDirectory(at: snapshotApp.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            try writeTestInfoPlist(at: snapshotApp.appendingPathComponent("Contents/Info.plist"), version: "4.1.0", build: "4.1.0")
            // helper 的 Info.plist 是目录：codesign 报 bundle format unrecognized，用来注入重签失败。
            try fm.createDirectory(at: badHelper.appendingPathComponent("Contents/Info.plist"), withIntermediateDirectories: true)

            // 回滚前有插件目录（hadPluginsDirectory=true），旧版快照也有插件目录。
            try fm.createDirectory(at: currentPlugin.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "current-plugin".write(to: currentPlugin, atomically: true, encoding: .utf8)
            try fm.createDirectory(at: oldPluginSnapshot.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "old-plugin".write(to: oldPluginSnapshot, atomically: true, encoding: .utf8)

            // 当前 JSON 与旧 JSON 快照。
            try fm.createDirectory(at: jsonCurrent.deletingLastPathComponent(), withIntermediateDirectories: true)
            try #"{"v":"current"}"#.write(to: jsonCurrent, atomically: true, encoding: .utf8)
            try fm.createDirectory(at: jsonSnapshot.deletingLastPathComponent(), withIntermediateDirectories: true)
            try #"{"v":"old"}"#.write(to: jsonSnapshot, atomically: true, encoding: .utf8)

            // 当前 defaults 与旧 defaults 快照。
            defaults.set("current-pref", forKey: "update.demo")
            let defaultsSnapshot: [String: Any] = [
                "present": ["update.demo"],
                "values": ["update.demo": "old-pref"],
            ]
            let plist = try PropertyListSerialization.data(fromPropertyList: defaultsSnapshot, format: .binary, options: 0)
            try fm.createDirectory(at: rollback.appendingPathComponent("migrations"), withIntermediateDirectories: true)
            try plist.write(to: rollback.appendingPathComponent("migrations/defaults.plist"), options: .atomic)

            let record = UpdateRollbackRecord(
                previousVersion: "4.1.0",
                appliedVersion: "4.2.0",
                appliedAt: 0,
                defaultsKeys: ["update.demo"],
                jsonFiles: ["modules/test/data.json"],
                existedFiles: ["modules/test/data.json"],
                hadPluginsDirectory: true
            )
            let state = UpdateState(currentVersion: "4.2.0", rollback: record, history: [])
            try fm.createDirectory(at: support.appendingPathComponent("updates"), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: support.appendingPathComponent("updates/state.json"))

            let manager = UpdateManager(appBundle: app, supportDirectory: support, defaults: defaults, signApp: true)
            var signThrew = false
            do { _ = try manager.rollback() } catch { signThrew = true }

            let undoOK = signThrew
                && manager.currentVersion == "4.2.0"
                && (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/marker.txt"), encoding: .utf8)) == "new"
                && (try? String(contentsOf: currentPlugin, encoding: .utf8)) == "current-plugin"
                && !fm.fileExists(atPath: oldPlugin.path)
                && (try? String(contentsOf: oldPluginSnapshot, encoding: .utf8)) == "old-plugin"
                && defaults.string(forKey: "update.demo") == "current-pref"
                && (try? String(contentsOf: jsonCurrent, encoding: .utf8)) == #"{"v":"current"}"#
                && fm.fileExists(atPath: rollback.path)
                && manager.loadState().rollback?.previousVersion == "4.1.0"

            // 移除坏 helper 后重试：成功回滚仍恢复旧 App / 插件 / JSON / 偏好，并清理回滚点。
            try? fm.removeItem(at: badHelper)
            var retryError = ""
            var rolled: UpdateState?
            do { rolled = try manager.rollback() } catch { retryError = error.localizedDescription }
            let retryOK = rolled?.currentVersion == "4.1.0"
                && manager.currentVersion == "4.1.0"
                && !fm.fileExists(atPath: app.appendingPathComponent("Contents/Resources/marker.txt").path)
                && (try? String(contentsOf: oldPlugin, encoding: .utf8)) == "old-plugin"
                && !fm.fileExists(atPath: currentPlugin.path)
                && (try? String(contentsOf: jsonCurrent, encoding: .utf8)) == #"{"v":"old"}"#
                && defaults.string(forKey: "update.demo") == "old-pref"
                && !fm.fileExists(atPath: rollback.path)
                && manager.loadState().rollback == nil

            let ok = undoOK && retryOK
            if !ok {
                print("[selftest] rollback undo stages detail: signThrew=\(signThrew) retryError=\(retryError) current=\(manager.currentVersion) defaults=\(defaults.string(forKey: "update.demo") ?? "nil")")
            }
            print("[selftest] update rollback undo stages -> \(ok ? "OK" : "FAIL") (signThrew=\(signThrew), undo=\(undoOK), retry=\(retryOK))")
            return ok
        } catch {
            print("[selftest] update rollback undo stages -> FAIL \(error)")
            return false
        }
    }

    /// 04 回归：rename 源/目标同名或祖先-后代重叠必须在校验阶段拒绝；仅字符串前缀相同的独立键仍允许，
    /// 且正常跨路径 rename 应实际迁移成功。
    @MainActor
    private static func testMigrationPathConflicts() -> Bool {
        func rejected(_ m: UpdateMigration) -> Bool {
            do { try UpdatePackage.validate(m); return false } catch { return true }
        }
        let d = { (from: String, to: String) in
            UpdateMigration(target: .defaults, op: .rename, key: nil, path: nil, file: nil, from: from, to: to, value: nil)
        }
        let j = { (file: String, from: String, to: String) in
            UpdateMigration(target: .json, op: .rename, key: nil, path: nil, file: file, from: from, to: to, value: nil)
        }
        let conflicts = [
            rejected(d("update.demo", "update.demo")),
            rejected(j("m.json", "a.b", "a.b")),
            rejected(j("m.json", "a", "a.c")),
            rejected(j("m.json", "a.c", "a")),
        ]
        let allowed = !rejected(d("update.a", "update.ab"))
            && !rejected(j("m.json", "a", "ab"))

        var renameOK = false
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("toolbox-rename-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let suite = "toolbox.rename.test.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        do {
            let app = root.appendingPathComponent("Toolbox.app", isDirectory: true)
            let support = root.appendingPathComponent("support", isDirectory: true)
            try fm.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            try writeTestInfoPlist(at: app.appendingPathComponent("Contents/Info.plist"), version: "4.0.0", build: "400")
            try "4.0.0".write(to: app.appendingPathComponent("Contents/Resources/marker.txt"), atomically: true, encoding: .utf8)
            let moduleDir = support.appendingPathComponent("modules/test", isDirectory: true)
            try fm.createDirectory(at: moduleDir, withIntermediateDirectories: true)
            let mURL = moduleDir.appendingPathComponent("m.json")
            let nURL = moduleDir.appendingPathComponent("n.json")
            try #"{"a":{"b":1},"ab":2}"#.write(to: mURL, atomically: true, encoding: .utf8)
            try #"{"a":1,"ab":2}"#.write(to: nURL, atomically: true, encoding: .utf8)
            defaults.set("A", forKey: "update.a")
            defaults.set("AB", forKey: "update.ab")
            let manager = UpdateManager(appBundle: app, supportDirectory: support, defaults: defaults, signApp: false)
            let migrations: [UpdateMigration] = [
                UpdateMigration(target: .defaults, op: .rename, key: nil, path: nil, file: nil, from: "update.a", to: "update.ab", value: nil),
                UpdateMigration(target: .json, op: .rename, key: nil, path: nil, file: "modules/test/m.json", from: "a.b", to: "a.c", value: nil),
                UpdateMigration(target: .json, op: .rename, key: nil, path: nil, file: "modules/test/n.json", from: "a", to: "ab", value: nil),
            ]
            let updateURL = try makeUpdatePackage(root: root, appBundle: app, version: "4.0.1", marker: "4.0.1", migrations: migrations).0
            let prepared = try UpdatePackage.prepare(from: updateURL)
            defer { UpdatePackage.cleanup(prepared) }
            let state = try manager.apply(prepared, installPlugin: { _ in }, removePlugin: { _ in })
            let mObj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: mURL))) as? [String: Any]
            let mA = mObj?["a"] as? [String: Any]
            let nObj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: nURL))) as? [String: Any]
            renameOK = state.currentVersion == "4.0.1"
                && mA?["b"] == nil && (mA?["c"] as? Int) == 1
                && (mObj?["ab"] as? Int) == 2
                && nObj?["a"] == nil && (nObj?["ab"] as? Int) == 1
                && defaults.string(forKey: "update.ab") == "A"
                && defaults.object(forKey: "update.a") == nil
        } catch {
            print("[selftest] migration path conflicts: rename apply error \(error)")
            renameOK = false
        }
        let ok = conflicts.allSatisfy { $0 } && allowed && renameOK
        print("[selftest] migration path conflicts -> \(ok ? "OK" : "FAIL") (conflicts=\(conflicts), allowed=\(allowed), renameApply=\(renameOK))")
        return ok
    }

    @MainActor
    private static func testMigrationValues() -> Bool {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Toolbox.app")
        let support = root.appendingPathComponent("support")
        let file = support.appendingPathComponent("test.json")
        let manager = UpdateManager(appBundle: app, supportDirectory: support, defaults: nil, signApp: false)
        do {
            try fm.createDirectory(at: support, withIntermediateDirectories: true)
            try writeTestInfoPlist(at: manager.appInfoURL, version: "4.0.0", build: "400")
            var pref = UpdateMigration(target: .defaults, op: .set, key: "update.options",
                                       value: .object(["v": .array([.null])]))
            do { try UpdatePackage.validate(pref); return false } catch UpdateError.invalidManifest {}
            pref.value = .object(["v": .array([.string("ok")])])
            try UpdatePackage.validate(pref)
            let original = Data(#"{"legacy":1,"profile":[2],"nested":{"count":3},"empty":null}"#.utf8)
            try original.write(to: file)
            for migration in [
                UpdateMigration(target: .json, op: .rename, file: "test.json", from: "legacy", to: "profile.name"),
                UpdateMigration(target: .json, op: .set, path: "nested.count.name", file: "test.json", value: .bool(true)),
                UpdateMigration(target: .json, op: .set, path: "empty.name", file: "test.json", value: .bool(true)),
            ] {
                let url = try makeUpdatePackage(root: root, appBundle: app, version: "4.0.1",
                                                marker: "new", migrations: [migration]).0
                let package = try UpdatePackage.prepare(from: url)
                defer { UpdatePackage.cleanup(package) }
                do {
                    try manager.apply(package, installPlugin: { _ in }, removePlugin: { _ in })
                    return false
                } catch UpdateError.applyFailed(let detail) {
                    guard detail.contains(L10n.effectiveLanguage == .en ? "intermediate node" : "中间节点"), try Data(contentsOf: file) == original,
                          manager.currentVersion == "4.0.0" else { return false }
                }
            }
            return true
        } catch {
            print("[selftest] migration value safety: \(error)")
            return false
        }
    }

    @MainActor
    private static func testTransactionIsolation() -> Bool {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Toolbox.app")
        let support = root.appendingPathComponent("support")
        let manager = UpdateManager(appBundle: app, supportDirectory: support, defaults: nil, signApp: false)
        let other = UpdateManager(appBundle: app, supportDirectory: support, defaults: nil, signApp: false)
        do {
            try writeTestInfoPlist(at: manager.appInfoURL, version: "4.0.0", build: "400")
            let url = try makeUpdatePackage(root: root, appBundle: app, version: "4.0.1", marker: "new").0
            let package = try UpdatePackage.prepare(from: url)
            defer { UpdatePackage.cleanup(package) }
            var retained = false
            let journal = manager.updatesDirectory.appendingPathComponent(".pending-update.json")
            try manager.apply(package, installPlugin: { _ in }, removePlugin: { _ in }, refreshPlugins: {
                _ = manager.loadState()
                _ = other.loadState()
                do { _ = try other.rollback() }
                catch UpdateError.incompatible { retained = fm.fileExists(atPath: journal.path) }
                catch {}
            })
            guard retained, !fm.fileExists(atPath: journal.path) else { return false }
            let old = manager.rollbackDirectory.appendingPathComponent("app/Contents/Info.plist")
            try writeTestInfoPlist(at: old, version: "4.0.9", build: "409")
            do { _ = try manager.rollback(); return false } catch UpdateError.rollbackFailed {}
            guard manager.currentVersion == "4.0.1", fm.fileExists(atPath: old.path) else { return false }
            try writeTestInfoPlist(at: old, version: "4.0.0", build: "400")
            var committed = false
            _ = try manager.rollback {
                committed = other.loadState().rollback == nil && Thread.isMainThread
            }
            return committed && manager.currentVersion == "4.0.0"
        } catch {
            print("[selftest] update transaction isolation: \(error)")
            return false
        }
    }

    @MainActor
    private static func testUpdateSignedBundle() -> Bool {
        let fm = FileManager.default
        let sourceApp = HostPaths.appBundle
        guard fm.fileExists(atPath: sourceApp.appendingPathComponent("Contents/Info.plist").path) else {
            return recordSkip("update signed bundle", reason: "宿主 App 缺少 Contents/Info.plist")
        }
        let current = (try? PropertyListSerialization.propertyList(
            from: Data(contentsOf: sourceApp.appendingPathComponent("Contents/Info.plist")),
            format: nil
        ) as? [String: Any])?["CFBundleShortVersionString"] as? String ?? "4.0.0"
        guard let semver = SemVer(current) else { return false }
        // Beta 宿主用下一个 Beta 验证 Beta 版本写入 + 重签；正式宿主继续验证下一个正式版。
        let next = semver.isBeta
            ? "\(semver.major).\(semver.minor).\(semver.patch + 1)-beta.01"
            : "\(semver.major).\(semver.minor).\(semver.patch + 1)"
        let root = fm.temporaryDirectory.appendingPathComponent("toolbox-update-sign-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        // 03：干净包 / 仅外层带 FinderInfo / 仅内嵌 helper 带 FinderInfo，分别验证升级与回滚。
        let scenarios: [(name: String, outer: Bool, helper: Bool)] = [
            ("clean", false, false),
            ("outerFinderInfo", true, false),
            ("helperFinderInfo", false, true),
        ]
        var results: [String: Bool] = [:]
        var details: [String] = []
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            for scenario in scenarios {
                let scenarioRoot = root.appendingPathComponent(scenario.name, isDirectory: true)
                try fm.createDirectory(at: scenarioRoot, withIntermediateDirectories: true)
                let app = scenarioRoot.appendingPathComponent("Toolbox.app", isDirectory: true)
                try fm.copyItem(at: sourceApp, to: app)
                let helper = app.appendingPathComponent("Contents/Library/Helper/ToolboxAgent.app")
                guard fm.fileExists(atPath: helper.path) else {
                    print("[selftest] update signed bundle: 宿主 App 缺少 helper -> FAIL")
                    return false
                }
                // 无关扩展属性在升级与回滚后都必须保留。
                let keepFile = app.appendingPathComponent("Contents/Resources/keep.dat")
                try fm.createDirectory(at: keepFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("keep".utf8).write(to: keepFile)
                var injected = setExtendedAttributeForSelfTest(keepFile, name: "com.toolbox.selftest", hex: "6e6f74652d76616c7565")
                if scenario.outer { injected = setFinderInfoForSelfTest(app) && injected }
                if scenario.helper { injected = setFinderInfoForSelfTest(helper) && injected }
                guard injected else {
                    details.append("\(scenario.name):injectFailed")
                    results[scenario.name] = false
                    continue
                }
                let suite = "toolbox.update.sign.\(scenario.name).\(UUID().uuidString)"
                guard let defaults = UserDefaults(suiteName: suite) else { return false }
                defer { defaults.removePersistentDomain(forName: suite) }
                let manager = UpdateManager(
                    appBundle: app,
                    supportDirectory: scenarioRoot.appendingPathComponent("support", isDirectory: true),
                    defaults: defaults,
                    signApp: true
                )
                let pkgRoot = scenarioRoot.appendingPathComponent("pkg", isDirectory: true)
                try fm.createDirectory(at: pkgRoot, withIntermediateDirectories: true)
                let updateURL = try makeUpdatePackage(root: pkgRoot, appBundle: app, version: next, marker: "signed-\(next)").0
                let prepared = try UpdatePackage.prepare(from: updateURL)
                defer { UpdatePackage.cleanup(prepared) }

                let state = try manager.apply(prepared, installPlugin: { _ in }, removePlugin: { _ in })
                let appliedOK = state.currentVersion == next && manager.currentVersion == next
                    && verifyCodesign(app)
                    && verifyDesignatedRequirement(app, identifier: "local.toolbox.main")
                    && verifyDesignatedRequirement(helper, identifier: "local.toolbox.agent")
                    && signedBundleMetadataOK(app: app, helper: helper, keepFile: keepFile)
                let rolled = try manager.rollback()
                let rollbackOK = rolled.currentVersion == current && manager.currentVersion == current
                    && verifyCodesign(app)
                    && verifyDesignatedRequirement(app, identifier: "local.toolbox.main")
                    && verifyDesignatedRequirement(helper, identifier: "local.toolbox.agent")
                    && signedBundleMetadataOK(app: app, helper: helper, keepFile: keepFile)
                results[scenario.name] = appliedOK && rollbackOK
                details.append("\(scenario.name):apply=\(appliedOK),rollback=\(rollbackOK)")
            }
            let ok = results.count == scenarios.count && results.values.allSatisfy { $0 }
            print("[selftest] update signed bundle -> \(ok ? "OK" : "FAIL") (\(details.joined(separator: "; ")))")
            return ok
        } catch {
            print("[selftest] update signed bundle -> FAIL \(error)")
            return false
        }
    }

    /// 03：FinderInfo 在两层都应被定向清理；自定义无关属性必须原样保留。
    private static func signedBundleMetadataOK(app: URL, helper: URL, keepFile: URL) -> Bool {
        let finderInfoGone = extendedAttributeData(path: app.path, name: "com.apple.FinderInfo") == nil
            && extendedAttributeData(path: helper.path, name: "com.apple.FinderInfo") == nil
        let customKept = extendedAttributeData(path: keepFile.path, name: "com.toolbox.selftest") == Data("note-value".utf8)
        return finderInfoGone && customKept
    }

    /// 03 回归：注入非零 FinderInfo（全 0 会被系统忽略），并回读确认属性真实存在。
    private static func setFinderInfoForSelfTest(_ path: URL) -> Bool {
        let hex = "54455854" + String(repeating: "0", count: 56)
        guard runXattr(["-wx", "com.apple.FinderInfo", hex, path.path]) else { return false }
        return extendedAttributeData(path: path.path, name: "com.apple.FinderInfo") != nil
    }

    private static func setExtendedAttributeForSelfTest(_ path: URL, name: String, hex: String) -> Bool {
        guard runXattr(["-wx", name, hex, path.path]) else { return false }
        return extendedAttributeData(path: path.path, name: name) != nil
    }

    private static func runXattr(_ arguments: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        p.arguments = arguments
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 } catch { return false }
    }

    private static func extendedAttributeData(path: String, name: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return -1 }
            return getxattr(path, name, base, size, 0, 0)
        }
        return read == size ? data : nil
    }

    /// 03：两层签名后都必须是固定的 designated requirement 标识规则。
    private static func verifyDesignatedRequirement(_ bundle: URL, identifier: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-d", "-r-", bundle.path]
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return false }
            return String(decoding: data, as: UTF8.self).contains("designated => identifier \"\(identifier)\"")
        } catch { return false }
    }

    private static func verifyCodesign(_ app: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--verify", "--deep", "--strict", app.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch { return false }
    }

    /// 在 @MainActor 的同步自检里运行后台 Shell：用主 runloop 泵等待（不拿 semaphore 卡死主线程），
    /// 结果经加锁盒子传回；超时显式打印 TIMEOUT 并返回 nil，由调用方记为 FAIL。
    @MainActor
    private static func runDetachedShell(
        _ command: String,
        workingDirectory: URL,
        timeout: TimeInterval,
        label: String
    ) -> PluginShellResult? {
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var result: PluginShellResult?
            func store(_ value: PluginShellResult) {
                lock.lock()
                result = value
                lock.unlock()
            }
            func load() -> PluginShellResult? {
                lock.lock()
                defer { lock.unlock() }
                return result
            }
        }
        let box = Box()
        Task.detached(priority: .userInitiated) {
            let result = await PluginShellRunner.execute(command, workingDirectory: workingDirectory)
            box.store(result)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let result = box.load() { return result }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
            usleep(5_000)
        }
        if let result = box.load() { return result }
        print("[selftest] TIMEOUT: \(label) 超过 \(Int(timeout))s 未完成 -> FAIL")
        return nil
    }

    @MainActor
    private static func testShellExecutor() -> Bool {
        let result = runDetachedShell(
            "echo toolbox-shell-ok",
            workingDirectory: URL(fileURLWithPath: NSTemporaryDirectory()),
            timeout: 10,
            label: "shell executor"
        )
        let ok = result?.status == 0 && result?.output.contains("toolbox-shell-ok") == true
        print("[selftest] shell executor -> \(ok ? "OK" : "FAIL") (status=\(result?.status ?? -1), timedOut=\(result == nil), output=\(String((result?.output ?? "").prefix(120))))")
        return ok
    }

    @MainActor
    private static func testArchiveExtractedByteCounts() -> Bool {
        // R3-01：压缩包解压体积上限必须取 unzip -l 汇总的“字节数”，不是文件数。
        // 3 个 1000 字节文件 → 返回 3000；旧实现误取倒数第二列（文件数 3），会使解压前上限失效。
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-zip-bytes-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let payload = root.appendingPathComponent("payload", isDirectory: true)
            try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
            let sizes = [1000, 1000, 1000]
            for (index, size) in sizes.enumerated() {
                try Data(repeating: UInt8(65 + index), count: size)
                    .write(to: payload.appendingPathComponent("f\(index).txt"))
            }
            let zipURL = root.appendingPathComponent("three-files.zip")
            try makeTestZip(directory: payload, output: zipURL)

            let pluginBytes = try PluginPackage.extractedTotalBytes(of: zipURL)
            let updateBytes = try UpdatePackage.unzipTotalBytes(zipURL)
            let expected = sizes.reduce(0, +)
            let fileCount = sizes.count
            let ok = pluginBytes == expected
                && updateBytes == expected
                && pluginBytes != fileCount
                && updateBytes != fileCount
            print("[selftest] archive extracted bytes -> \(ok ? "OK" : "FAIL") (plugin=\(pluginBytes), update=\(updateBytes), expected=\(expected), files=\(fileCount))")
            return ok
        } catch {
            print("[selftest] archive extracted bytes -> FAIL \(error)")
            return false
        }
    }

    @MainActor
    private static func testPluginPackage() -> Bool {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-package-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let manifestJSON = #"""
            {
              "schemaVersion": 1,
              "id": "com.example.package",
              "name": "包测试",
              "version": "1.0.0",
              "permissions": ["shell"],
              "fields": [],
              "actions": [{"id": "s", "title": "显示", "kind": "show_text", "text": "hi"}],
              "postInstall": "install.sh"
            }
            """#
            try Data(manifestJSON.utf8).write(to: root.appendingPathComponent("plugin.json"))
            try "echo installed > \"$TOOLBOX_PLUGIN_OUTPUT/install.log\"\n".write(to: root.appendingPathComponent("install.sh"), atomically: true, encoding: .utf8)
            let assets = root.appendingPathComponent("assets", isDirectory: true)
            try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
            try "hello asset".write(to: assets.appendingPathComponent("data.txt"), atomically: true, encoding: .utf8)
            let chineseAssets = root.appendingPathComponent("任意资源", isDirectory: true)
            try FileManager.default.createDirectory(at: chineseAssets, withIntermediateDirectories: true)
            try "中文资源".write(to: chineseAssets.appendingPathComponent("问候.txt"), atomically: true, encoding: .utf8)

            let zipURL = root.appendingPathComponent("com.example.package.toolboxplugin.zip")
            let zip = Process()
            zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            zip.arguments = ["-qr", zipURL.path, "plugin.json", "install.sh", "assets", "任意资源"]
            zip.currentDirectoryURL = root
            try zip.run()
            zip.waitUntilExit()

            guard zip.terminationStatus == 0, PluginPackage.isZip(zipURL) else {
                print("[selftest] plugin package -> FAIL (zip)")
                return false
            }
            let prepared = try PluginPackage.prepare(from: zipURL)
            defer { PluginPackage.cleanup(prepared) }
            guard prepared.fileCount >= 3,
                  prepared.hasPostInstall,
                  prepared.manifest.postInstall == "install.sh" else {
                print("[selftest] plugin package -> FAIL (prepare)")
                return false
            }

            let installDir = root.appendingPathComponent("installed", isDirectory: true)
            let isolated = IsolatedDefaults("plugin-package")
            let store = PluginStore(directory: installDir, observesChanges: false, defaults: isolated.defaults)
            let installed = try store.installPreparedPackage(prepared)
            let target = installDir.appendingPathComponent(installed.id, isDirectory: true)
            var ok = FileManager.default.fileExists(atPath: target.appendingPathComponent("assets/data.txt").path)
                && FileManager.default.fileExists(atPath: target.appendingPathComponent("任意资源/问候.txt").path)
                && FileManager.default.fileExists(atPath: target.appendingPathComponent("install.sh").path)
                && store.plugin(id: installed.id) != nil

            // 带资源导出应重新打成 zip，并再次可安装
            let exportedURL = root.appendingPathComponent("exported.zip")
            let exportedData = try store.exportPackageData(for: installed.id)
            try exportedData.write(to: exportedURL)
            if let rePrepared = try? PluginPackage.prepare(from: exportedURL) {
                ok = ok && rePrepared.fileCount >= 3
                PluginPackage.cleanup(rePrepared)
            } else {
                ok = false
            }

            // 安装脚本实际执行（与 postInstall 同一条 shell runner 路径）
            let outputDir = target.appendingPathComponent("output", isDirectory: true)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            let command = "TOOLBOX_PLUGIN_OUTPUT=\(PluginPackage.shellQuote(outputDir.path)) /usr/bin/env sh \(PluginPackage.shellQuote(target.appendingPathComponent("install.sh").path))"
            let shellResult = runDetachedShell(
                command,
                workingDirectory: outputDir,
                timeout: 15,
                label: "plugin postInstall"
            )
            ok = ok && shellResult?.status == 0
                && FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("install.log").path)

            // zip-slip 路径必须被拒绝
            let slipRoot = root.appendingPathComponent("slip-root", isDirectory: true)
            try FileManager.default.createDirectory(at: slipRoot, withIntermediateDirectories: true)
            try Data(manifestJSON.utf8).write(to: slipRoot.appendingPathComponent("plugin.json"))
            try Data("evil".utf8).write(to: root.appendingPathComponent("evil.txt"))
            let slipZipURL = root.appendingPathComponent("slip.zip")
            let slipZip = Process()
            slipZip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            slipZip.arguments = ["-q", slipZipURL.path, "../evil.txt"]
            slipZip.currentDirectoryURL = slipRoot
            try slipZip.run()
            slipZip.waitUntilExit()
            var slipRejected = false
            if slipZip.terminationStatus == 0 {
                do {
                    let bad = try PluginPackage.prepare(from: slipZipURL)
                    PluginPackage.cleanup(bad)
                } catch {
                    slipRejected = true
                }
            }

            // 包内符号链接必须被拒绝
            let linkRoot = root.appendingPathComponent("link-root", isDirectory: true)
            try FileManager.default.createDirectory(at: linkRoot, withIntermediateDirectories: true)
            try Data(manifestJSON.utf8).write(to: linkRoot.appendingPathComponent("plugin.json"))
            try FileManager.default.createSymbolicLink(
                at: linkRoot.appendingPathComponent("escape"),
                withDestinationURL: URL(fileURLWithPath: "/etc/passwd")
            )
            let linkZipURL = root.appendingPathComponent("link.zip")
            let linkZip = Process()
            linkZip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            linkZip.arguments = ["-qry", linkZipURL.path, "plugin.json", "escape"]
            linkZip.currentDirectoryURL = linkRoot
            try linkZip.run()
            linkZip.waitUntilExit()
            var symlinkRejected = false
            do {
                let bad = try PluginPackage.prepare(from: linkZipURL)
                PluginPackage.cleanup(bad)
            } catch {
                symlinkRejected = true
            }

            let finalOK = ok && linkZip.terminationStatus == 0 && symlinkRejected && slipRejected
            print("[selftest] plugin package -> \(finalOK ? "OK" : "FAIL") (symlink=\(symlinkRejected), slip=\(slipRejected))")
            return finalOK
        } catch {
            print("[selftest] plugin package -> FAIL (\(error))")
            return false
        }
    }

    /// 渲染全部预览图；返回失败张数（渲染 / 编码 / 写盘失败均计入，由 run() 计入 passed）。
    @MainActor
    private static func renderPreviews() -> Int {
        var failures = 0

        // 首页：三套主题 + 深色 + 加高
        failures += renderPreview(theme: .flat, name: "preview-flat.png")
        failures += renderPreview(theme: .frosted, name: "preview-frosted.png")
        failures += renderPreview(theme: .frosted, name: "preview-frosted-dark.png", dark: true)
        failures += renderPreview(theme: .frosted, name: "preview-frosted-tall.png", height: 560)
        failures += renderPreview(theme: .frosted, name: "preview-small.png", height: 360)
        failures += renderPreview(theme: .custom, name: "preview-custom.png")
        failures += renderPreview(theme: .frosted, name: "preview-search.png", searching: true, query: "git")

        // 管理态
        failures += renderPreview(theme: .flat, name: "preview-manage-flat.png", managing: true)

        // 四个模块详情：三套主题
        for kind in ThemeKind.allCases {
            for module in ModuleKind.allCases {
                failures += renderPreview(
                    theme: kind,
                    name: "preview-\(module.rawValue)-\(kind.rawValue).png",
                    module: module
                )
            }
        }

        // 对照四个模式在玻璃/扁平表面的选中态和键盘空间。
        for mode in [CalculatorView.Mode.science, .units, .recent] {
            let theme = ThemeTokens.tokens(for: .frosted)
            let size = CGSize(width: theme.panelSize.width, height: theme.panelSize.height - 90)
            let view = ZStack {
                Color(white: 0.93)
                CalculatorView(theme: theme, history: CalculationHistory(), mode: mode)
                    .environment(\.locale, L10n.locale)
            }
            if !writePNG(view.frame(width: size.width, height: size.height),
                         name: "preview-calc-\(String(describing: mode)).png", size: size) {
                failures += 1
            }
        }

        // 收起态窗口徽标
        failures += renderBallPreview(theme: .flat, name: "preview-ball-flat.png", shadow: true)
        failures += renderBallPreview(theme: .frosted, name: "preview-ball.png", shadow: true)
        failures += renderBallPreview(theme: .custom, name: "preview-ball-custom.png", shadow: true)

        failures += renderMarkdownPreview()
        failures += renderPluginPreview()
        failures += renderAlarmPopupPreview()
        failures += renderAlarmEditorPreview()

        // 旧文件名兼容（README / 已有脚本可能引用）
        failures += renderPreview(theme: .flat, name: "preview-apple.png")
        failures += renderPreview(theme: .custom, name: "preview-anime.png")
        failures += renderPreview(theme: .flat, name: "preview-apple-dark.png", dark: true)

        print("[selftest] previews -> \(failures == 0 ? "OK" : "FAIL") (failed=\(failures))")
        return failures
    }

    @MainActor
    private static func previewStores() -> (directory: URL, isolated: IsolatedDefaults, paste: PasteStore, launcher: LauncherStore, ai: AIChatStore, plugin: PluginStore) {
        // 预览只能用合成数据 + 临时目录，绝不读取用户真实数据（避免把对话/路径写进仓库图片）。
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-preview-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let paste = PasteStore(fileURL: dir.appendingPathComponent("paste.json"))
        paste.templates = [
            TextTemplate(title: "示例模板", content: "这是一段用于预览的示例文本。"),
            TextTemplate(title: "邮件签名", content: "祝好\n示例用户"),
        ]

        let launcher = LauncherStore(fileURL: dir.appendingPathComponent("launcher.json"))
        launcher.entries = [
            LauncherEntry(name: "示例文档", target: "https://example.com"),
            LauncherEntry(name: "示例文件夹", target: "~/Documents"),
        ]

        let ai = AIChatStore(fileURL: dir.appendingPathComponent("conversations.json"))
        ai.newConversation()
        if let id = ai.activeID {
            ai.conversations[0].title = "示例对话"
            ai.append(role: .user, text: "这是一条示例提问。", in: id)
            if let messageID = ai.beginAssistantMessage(in: id) {
                ai.updateMessage(in: id, id: messageID, text: "这是示例回答，用于文档预览。")
                ai.finishMessage(in: id, id: messageID, status: .completed)
            }
        }
        let isolated = IsolatedDefaults("preview")
        let plugin = PluginStore(
            directory: dir.appendingPathComponent("plugins", isDirectory: true),
            observesChanges: false,
            defaults: isolated.defaults
        )
        return (dir, isolated, paste, launcher, ai, plugin)
    }

    @MainActor
    private static func renderPreview(
        theme kind: ThemeKind,
        name: String,
        module: ModuleKind? = nil,
        managing: Bool = false,
        dark: Bool = false,
        height: CGFloat? = nil,
        custom: CustomThemeConfig = .default,
        searching: Bool = false,
        query: String = ""
    ) -> Int {
        let theme = ThemeTokens.tokens(
            for: kind,
            custom: custom,
            panelHeight: height
        )
        let model = PanelModel()
        model.themeKind = kind
        model.customConfig = custom
        model.panelHeight = height
        model.accessibilityGranted = true
        model.isCollapsed = false
        model.activeModule = module
        model.isManagingModules = managing
        model.isSearching = searching
        model.searchQuery = query

        let previewData = previewStores()
        defer { try? FileManager.default.removeItem(at: previewData.directory) }
        let (paste, launcher) = (previewData.paste, previewData.launcher)
        let aiStore = previewData.ai
        let pluginStore = previewData.plugin
        let alarmStore = AlarmStore(loadsFromDisk: false)
        alarmStore.fillSamplesForPreview()
        let content = ZStack {
            PreviewWallpaper(dark: dark)
            PanelView(
                model: model,
                store: paste,
                launcherStore: launcher,
                alarmStore: alarmStore,
                aiStore: aiStore,
                pluginStore: pluginStore,
                actions: PanelActions(),
                solidBackground: false,
                isPreview: true
            )
            .frame(width: theme.panelSize.width, height: theme.panelSize.height)
            .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(dark ? 0.45 : 0.24), radius: 18, y: 9)
        }
        .frame(width: theme.panelSize.width + 56, height: theme.panelSize.height + 56)
        .environment(\.colorScheme, dark ? .dark : .light)

        let written = writePNG(
            content,
            name: name,
            size: CGSize(width: theme.panelSize.width + 56, height: theme.panelSize.height + 56)
        )
        return written ? 0 : 1
    }


    @MainActor
    private static func renderPluginPreview() -> Int {
        let theme = ThemeTokens.tokens(for: .frosted)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-preview-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let isolated = IsolatedDefaults("plugin-preview")
        let store = PluginStore(directory: dir, observesChanges: false, defaults: isolated.defaults)
        let json = #"""
        {
          "schemaVersion": 1,
          "id": "com.example.hello",
          "name": "问候生成器",
          "version": "1.0.0",
          "author": "toolbox",
          "description": "输入名字，生成一句问候并复制到剪贴板。",
          "icon": "hand.wave",
          "tint": "F59E0B",
          "permissions": ["clipboard"],
          "fields": [
            { "id": "name", "label": "名字", "kind": "text", "placeholder": "输入名字", "defaultValue": "世界" }
          ],
          "actions": [
            { "id": "preview", "title": "预览问候", "kind": "show_text", "systemImage": "eye", "text": "你好，{{name}}！今天是 {{date}}。" },
            { "id": "copy", "title": "复制问候", "kind": "copy", "systemImage": "doc.on.doc", "text": "你好，{{name}}！—— 来自工具箱插件" }
          ]
        }
        """#
        guard (try? installTestPackage(json: json, store: store)) != nil else {
            print("[selftest] plugin preview: install failed -> FAIL")
            return 1
        }

        // 导入默认停用。只在隔离的预览仓库启用示例，否则运行器预览会退回首页。
        store.setEnabled("com.example.hello", true)
        guard store.enabledPlugins.contains(where: { $0.id == "com.example.hello" }) else { return 1 }

        let previewData = previewStores()
        defer { try? FileManager.default.removeItem(at: previewData.directory) }
        let alarmStore = AlarmStore(loadsFromDisk: false)
        var failures = 0

        func render(_ model: PanelModel, name: String) {
            let content = ZStack {
                PreviewWallpaper(dark: false)
                PanelView(
                    model: model,
                    store: previewData.paste,
                    launcherStore: previewData.launcher,
                    alarmStore: alarmStore,
                    aiStore: previewData.ai,
                    pluginStore: store,
                    actions: PanelActions(),
                    solidBackground: false,
                    isPreview: true
                )
                .frame(width: theme.panelSize.width, height: theme.panelSize.height)
                .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous))
                .shadow(color: .black.opacity(0.24), radius: 18, y: 9)
            }
            .frame(width: theme.panelSize.width + 56, height: theme.panelSize.height + 56)
            let written = writePNG(
                content,
                name: name,
                size: CGSize(width: theme.panelSize.width + 56, height: theme.panelSize.height + 56)
            )
            if !written { failures += 1 }
        }

        let home = PanelModel()
        home.themeKind = .frosted
        render(home, name: "preview-plugin-home.png")

        let runner = PanelModel()
        runner.themeKind = .frosted
        runner.activePluginID = "com.example.hello"
        render(runner, name: "preview-plugin-runner.png")
        return failures
    }
    @MainActor
    private static func renderMarkdownPreview() -> Int {
        let theme = ThemeTokens.tokens(for: .frosted)
        let sample = """
        ## 文本模板怎么用

        选中 **常用片段** 后一键粘贴，支持 `⌘⇧Space` 唤出。

        - 支持 **加粗**、*斜体*、`行内代码`
        - 列表与引用
        - [链接](https://example.com)

        1. 第一步：配置 API
        2. 第二步：发送消息

        ```swift
        let answer = 42
        print("hello")
        ```

        > 回复由模型生成，请自行核对。
        """

        let content = ZStack {
            PreviewWallpaper(dark: false)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    IconTile(symbol: "sparkles", tint: Color(hex: 0x8B5CF6), theme: theme, size: 20)
                    Text("Markdown 渲染")
                        .font(.system(size: 11, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                    Spacer(minLength: 0)
                }
                MarkdownView(text: sample, theme: theme, fontSize: 11.5)
            }
            .padding(12)
            .frame(width: 336)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.cardBorder, lineWidth: theme.cardBorderWidth)
            )
            .shadow(color: theme.cardShadow, radius: 8, x: 0, y: 4)
        }
        .frame(width: 420, height: 560)

        return writePNG(content, name: "preview-markdown.png", size: CGSize(width: 420, height: 560)) ? 0 : 1
    }

    @MainActor
    private static func renderAlarmPopupPreview() -> Int {
        var background = AlarmBackground(kind: .gradient, topHex: "FF9A7B", bottomHex: "F0568C")
        background.kind = .gradient
        let config = AlarmPopupConfiguration(
            title: "站会",
            content: "每日站会，同步进度。打开后 12 秒自动收起。",
            background: background,
            mainImagePath: nil
        )

        var imageBackground = AlarmBackground(kind: .gradient, topHex: "6FB8FF", bottomHex: "8B5CF6")
        imageBackground.kind = .gradient
        let imageConfig = AlarmPopupConfiguration(
            title: "喝水提醒",
            content: "起来活动一下，顺便接杯水。",
            background: imageBackground,
            mainImagePath: nil
        )

        let content = ZStack {
            PreviewWallpaper(dark: false)
            VStack(spacing: 18) {
                AlarmPopupView(config: config) {}
                    .shadow(color: .black.opacity(0.30), radius: 22, y: 10)
                AlarmPopupView(config: imageConfig) {}
                    .shadow(color: .black.opacity(0.30), radius: 22, y: 10)
            }
        }
        .frame(width: 460, height: 440)

        return writePNG(content, name: "preview-alarm-popup.png", size: CGSize(width: 460, height: 440)) ? 0 : 1
    }

    @MainActor
    private static func renderAlarmEditorPreview() -> Int {
        let store = AlarmStore(loadsFromDisk: false)
        store.fillSamplesForPreview()

        var scheduled = store.sortedAlarms.first ?? Alarm()
        scheduled.mode = .scheduled
        scheduled.repeatWeekdays = [2, 3, 4, 5, 6]
        scheduled.background = AlarmBackground(kind: .gradient, topHex: "FF9A7B", bottomHex: "F0568C")
        scheduled.soundMode = .periodic
        scheduled.soundPreset = "Glass"
        var failures = 0
        failures += renderAlarmEditor(sample: scheduled, height: 516, expandPresets: false, name: "preview-alarm-editor.png")
        failures += renderAlarmEditor(sample: scheduled, height: 900, expandPresets: false, name: "preview-alarm-editor-scheduled.png")

        var countdown = store.sortedAlarms.last ?? Alarm()
        countdown.mode = .countdown
        countdown.countdownSeconds = 300
        countdown.background = AlarmBackground(kind: .gradient, topHex: "6FB8FF", bottomHex: "8B5CF6")
        countdown.soundPreset = "Ping"
        failures += renderAlarmEditor(sample: countdown, height: 1240, expandPresets: true, name: "preview-alarm-editor-long.png")
        return failures
    }

    @MainActor
    private static func renderAlarmEditor(
        sample: Alarm,
        height: CGFloat,
        expandPresets: Bool,
        name: String
    ) -> Int {
        let theme = ThemeTokens.tokens(for: .frosted)
        let store = AlarmStore(loadsFromDisk: false)
        store.fillSamplesForPreview()

        let panelContent = VStack(spacing: 0) {
            HStack(spacing: 10) {
                IconActionButton(symbol: "chevron.left", theme: theme, size: 28, help: "返回") {}
                IconTile(symbol: "alarm", tint: Color(hex: 0xF97316), theme: theme, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("闹钟")
                        .font(.system(size: 14, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                    Text("倒计时 · 定时 · 每周循环")
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                }
                Spacer(minLength: 0)
                IconActionButton(symbol: "chevron.up", theme: theme, help: "收起") {}
            }
            .padding(.horizontal, 14)
            .frame(height: 56)

            HairlineDivider(theme: theme)

            AlarmView(
                store: store,
                theme: theme,
                previewEditing: true,
                previewAlarm: sample,
                previewExpandPresets: expandPresets
            )

            HairlineDivider(theme: theme)

            HStack(spacing: 7) {
                StatusDot(color: theme.accent)
                Text("拖动标题移动 · 到点从右上角滑入提醒")
                    .font(.system(size: 10.5, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                Spacer(minLength: 6)
                KeyCap(text: "⌘⇧Space", theme: theme)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 376, height: height)
        .background(SimulatedFrostedBackground())
        .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous)
                .strokeBorder(theme.borderColor, lineWidth: theme.borderWidth)
        )

        let content = ZStack {
            PreviewWallpaper(dark: false)
            panelContent
                .shadow(color: .black.opacity(0.24), radius: 18, y: 9)
        }
        .frame(width: 432, height: height + 56)

        return writePNG(content, name: name, size: CGSize(width: 432, height: height + 56)) ? 0 : 1
    }

    @MainActor
    private static func renderBallPreview(theme kind: ThemeKind, name: String, shadow: Bool) -> Int {
        let theme = ThemeTokens.tokens(for: kind)
        let ball = ZStack {
            PreviewWallpaper(dark: false)
                .frame(width: 140, height: 140)
            BallView(theme: theme, actions: PanelActions(), isPreview: true)
                .shadow(
                    color: shadow ? theme.accentShadow.opacity(0.8) : .clear,
                    radius: shadow ? 12 : 0,
                    y: shadow ? 6 : 0
                )
        }
        .frame(width: 140, height: 140)

        return writePNG(ball, name: name, size: CGSize(width: 140, height: 140)) ? 0 : 1
    }

    /// 预览壁纸：模拟桌面，让玻璃 / 半透明效果能看出来。
    struct PreviewWallpaper: View {
        let dark: Bool

        var body: some View {
            LinearGradient(
                colors: dark
                    ? [Color(hex: 0x17232E), Color(hex: 0x2C3B49), Color(hex: 0x192A32)]
                    : [Color(hex: 0xC1D6E7), Color(hex: 0xE4EAF1), Color(hex: 0xABCDC9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    // MARK: - 离屏渲染

    /// 用真实 NSWindow + NSHostingView 离屏渲染：TextField / ScrollView / 材质都能正确出图
    /// （ImageRenderer 会把 TextField 画成黄色占位块）。
    @MainActor
    private static func snapshot<Content: View>(_ content: Content, size: CGSize) -> NSImage? {
        let hosting = NSHostingView(rootView: content)
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView = hosting

        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.06))
        window.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            window.orderOut(nil)
            return nil
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.orderOut(nil)
        window.contentView = nil

        let image = NSImage(size: size)
        rep.size = size
        image.addRepresentation(rep)
        return image
    }

    private static func testAgentLocalization() -> Bool {
        let english = L10n.effectiveLanguage == .en
        let messages = [
            AlarmMediaError.unsupportedType.localizedDescription,
            AlarmMediaError.unreadable.localizedDescription,
            AIError.responseTooLarge.localizedDescription,
            WebSearchError.responseTooLarge.localizedDescription,
            PluginScriptError.invalidJSON.localizedDescription,
            PluginScriptError.unknownOp("demo%7").localizedDescription,
            GitHubUpdateError.httpStatus(429).localizedDescription,
            UpdateError.rollbackFailed("插件备份缺失，已中止回滚").localizedDescription,
            AlarmWeekday.repeatText([2, 5]),
            L10n.format("倒计时 %02d:%02d", 5, 9)
        ]
        let keys = [
            "复制", "复制代码", "已提交粘贴", "无法打开系统设置", "重启失败",
            "运行或暂停中不能改总时长，先重置", "内容为空，未保存", "仅 DeepSeek 官方地址支持联网搜索",
            "快捷方式数据文件异常，已回退为默认站点；未找到可恢复的原文件。"
        ]
        // 英文界面搜索内置模块/命令时要能按英文名命中，同时原文查询仍可用。
        let searchOK = SearchView.searchMatches("计算器", query: "calculator") == english
            && SearchView.searchMatches("切换主题", query: "theme") == english
            && SearchView.searchMatches("我的计算器", query: "计算器")
            && SearchView.searchMatches("我的模板", query: "")
        let valid = keys.allSatisfy { (L10n.t($0) != $0) == english }
            && messages.allSatisfy { ($0.range(of: #"\p{Han}"#, options: .regularExpression) == nil) == english }
            && messages[5].contains("demo%7") && messages[6].contains("429")
            && messages[8] == (english ? "Mon Thu" : "周一 周四")
            && messages[9] == (english ? "Countdown 05:09" : "倒计时 05:09")
            && searchOK
        print("[selftest] agent localization \(L10n.effectiveLanguage.rawValue) -> \(valid ? "OK" : "FAILED") (search=\(searchOK))")
        return valid
    }

    private static func testTraceSwitch() -> Bool {
        let name = "local.toolbox.selftest." + UUID().uuidString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard let defaults = UserDefaults(suiteName: name) else { return false }
        let store = AppLogStore(directoryURL: dir)
        defer {
            store.flush()
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: dir)
        }
        return AppLog.$testTarget.withValue((store, name)) {
            guard AppLog.trace(.chat) == nil else { return false }
            defaults.set(true, forKey: SharedKeys.detailedDiagnostics)
            guard let ok = AppLog.trace(.chat), let pending = AppLog.trace(.search) else { return false }
            ok.success = true
            ok.finish()
            AppLog.nativeEvent("toolbox.failed SECRET")
            AppLog.nativeEvent("SECRET")
            AppLog.nativeEvent("toolbox.ready")
            AppLog.nativeEvent("toolbox.failed")
            defaults.set(false, forKey: SharedKeys.detailedDiagnostics)
            pending.finish()
            AppLog.nativeEvent("toolbox.started")
            guard AppLog.trace(.fileRead) == nil else { return false }
            let text = store.recentText()
            let rows = LogEntry.parse(text)
            return rows.compactMap { $0.event?.operation } == ["ai.chat", "plugin.native.ready", "plugin.native.failed"]
                && rows.map(\.level) == [.info, .info, .error] && !text.contains("SECRET")
        }
    }

    private static func testAsyncTrace() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AppLogStore(directoryURL: dir)
        store.ensureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fd = open(dir.appendingPathComponent(".applog.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { return false }
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            DiagnosticTrace(.fileRead, store: store) { true }.finish()
            done.signal()
        }
        let queued = done.wait(timeout: .now() + 2) == .success
        _ = flock(fd, LOCK_UN)
        guard queued, store.recentText().contains("op=file.read") else { return false }
        DiagnosticTrace(.fileWrite, store: store) { true }.finish()
        store.clear()
        return store.totalBytes() == 0
    }

    private static func testLegacyLog() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AppLogStore(directoryURL: dir)
        store.ensureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        do {
            try Data("fragment SECRET".utf8).write(to: store.backupURL)
            try Data("2027-01-02 00:00:00.000 [INFO] [Test] normal\r\n2027-01-02 00:00:01.000 [WARN] [cut SECRET\n2027-01-02 00:00:02.000 [INFO] [Detail] op=file.write id=SECRET".utf8).write(to: store.fileURL)
        } catch { return false }
        let rows = LogEntry.parse(store.recentText())
        return rows.map(\.level) == [.warning, .info, .warning, .warning] && rows[1].detail == "[Test] normal"
            && !LogEntry.copyText(rows).contains("SECRET") && rows[0].time == "—"
    }

    private static func testHTTPDeadline() -> Bool {
        let success = PluginHTTPDeadline(), timeout = PluginHTTPDeadline(), cancel = PluginHTTPDeadline()
        let oversized = PluginHTTPDeadline()
        guard success.requestCancellation(), success.resolve(nil, limitExceeded: false) == nil,
              timeout.requestCancellation(), !timeout.requestCancellation(), oversized.requestCancellation() else { return false }
        let error = URLError(.cancelled)
        return (timeout.resolve(error, limitExceeded: false) as? URLError)?.code == .timedOut
            && (cancel.resolve(error, limitExceeded: false) as? URLError)?.code == .cancelled
            && !cancel.requestCancellation()
            && (oversized.resolve(error, limitExceeded: true) as? URLError)?.code == .cancelled
    }

    private static func testLogPrivacy() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AppLogStore(directoryURL: dir, maxMessageLength: 64)
        for value in ["accessKey=SECRET", "authKey=SECRET", "Access_Key: SECRET",
                      #"{"auth-key":"SECRET"}"#, "AUTH KEY = SECRET", "access-key=SECRET",
                      "secret_key=SECRET", "privateKey=SECRET", "key=SECRET",
                      #"{"private_key":"SECRET"}"#, "KEY : SECRET", "SECRET-KEY=SECRET", "API Key: SECRET", "X-API-Key=SECRET", "Authorization: Bearer SECRET",
                      "Cookie: sid=SECRET; other=SECRET", "set-cookie: SECRET", "token=SECRET",
                      #"{"access_token":"SECRET"}"#, "sk-proj-SECRET", "ghp_SECRET", "Bearer SECRET",
                      "/Users/SECRET/log file", "command: echo SECRET", "clipboard=SECRET",
                      "https://SECRET.example/path", "prompt=SECRET", String(repeating: " ", count: 50) + "api_key=SECRET"] {
            store.info("Test", value)
        }
        // 截断后才匹配会只留下可识别的密钥前缀，无法匹配完整 JWT。
        let prefix = String(repeating: "x", count: 48) + " "
        store.info("Boundary", prefix + "eyJLEAKEDPREFIX0123456789.payload.signature")
        let disabled = DiagnosticTrace(.chat, store: store) { false }
        disabled.finish()
        let shell = DiagnosticTrace(.postInstall, store: store) { true }
        shell.record(PluginShellResult(status: 1, output: "SECRET", timedOut: false, truncated: false, cancelled: false))
        shell.finish()
        store.flush()
        guard let raw = try? String(contentsOf: store.fileURL, encoding: .utf8),
              raw.contains("[Boundary] " + prefix + "[redacted]\n"), !raw.contains("LEAKED"),
              raw.contains("[redacted]"), !raw.contains("SECRET"), !raw.contains("ai.chat"),
              raw.contains("plugin.postInstall") else { return false }
        try? Data("2027-01-02 12:34:56.789 [WARN] [Legacy] Cookie: SECRET\n".utf8).write(to: store.backupURL)
        return !LogEntry.copyText(LogEntry.parse(store.recentText())).contains("SECRET")
    }

    private static func testLogFiltering() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AppLogStore(directoryURL: dir)
        let api = DiagnosticTrace(.githubAPI, store: store) { true }
        api.http = 429
        api.finish()
        let chat = DiagnosticTrace(.stream, store: store) { true }
        chat.record(URLError(.timedOut))
        chat.finish()
        let shell = DiagnosticTrace(.plugin(.shell), store: store) { true }
        shell.record(PluginShellResult(status: 15, output: "", timedOut: false, truncated: false, cancelled: true))
        shell.finish()
        store.info("Test", "ms=429")
        let rows = LogEntry.parse(store.recentText())
        guard rows.count == 4, rows[0].detail.contains("result=failed"),
              rows[0].event?.http == "429", rows[0].event?.operation == "github.api",
              rows[1].event?.resultTitle == "超时", rows[2].event?.exitCode == "15",
              rows[1].detail.contains("timeout=true"), rows[2].detail.contains("exit=15"),
              rows[2].detail.contains("cancelled=true"),
              let id = rows[0].detail.split(separator: " ").first(where: { $0.hasPrefix("id=") }) else { return false }
        let matches = LogEntry.filter(rows, level: .error, query: String(id.dropFirst(3)))
        // 三位数字搜索除 HTTP 状态码外，还应匹配请求编号与退出码；耗时仍不参与。
        let synthetic = LogEntry.parse("2027-01-02 12:00:00.000 [ERROR] [Detail] op=plugin.shell id=208BF1D2-BAE http=200 exit=127 ms=429 result=failed timeout=false cancelled=false")
        let numericSearchOK = LogEntry.filter(synthetic, level: nil, query: "208").count == 1
            && LogEntry.filter(synthetic, level: nil, query: "127").count == 1
            && LogEntry.filter(synthetic, level: nil, query: "429").isEmpty
        return numericSearchOK
            && LogEntry.copyText(matches) == rows[0].line
            && LogEntry.filter(rows, level: nil, query: "429").count == 1
            && LogEntry.filter(rows, level: .info, query: "429").isEmpty
            && LogEntry.filter(rows, level: .warning, query: " AI.Chat ").count == 1
            && LogEntry.filter(rows, level: .warning, query: "").count == 2
            && LogEntry.copyText([]).isEmpty
    }

    private static func testDiagnosticConcurrency() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stores = [AppLogStore(directoryURL: dir), AppLogStore(directoryURL: dir)]
        DispatchQueue.concurrentPerform(iterations: 400) { index in
            let store = stores[index % 2]
            let trace = DiagnosticTrace(.search, store: store) { true }
            trace.success = index.isMultiple(of: 2)
            trace.http = trace.success ? 200 : 503
            trace.finish()
            if index.isMultiple(of: 40) { _ = store.recentText() }
        }
        stores.forEach { $0.flush() }
        let rows = LogEntry.parse(stores[0].recentText())
        let ids = rows.compactMap { $0.detail.split(separator: " ").first { $0.hasPrefix("id=") } }
        return rows.count == 400 && Set(ids).count == 400
            && LogEntry.filter(rows, level: .info, query: "200").count == 200
            && LogEntry.filter(rows, level: .error, query: "503").count == 200
    }

    private static func testAppLogStore() -> Bool {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory
            .appendingPathComponent("toolbox-selftest-log-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: directory) }
        let store = AppLogStore(directoryURL: directory, maxFileBytes: 320, maxMessageLength: 64)

        store.info("Test", "line1\nline2\tend")
        store.warning("Test", String(repeating: "X", count: 120))
        store.error("Test", "boom")

        var ok = true
        let all = store.recentText(maxBytes: 4096)
        ok = ok && all.contains("[INFO] [Test] line1 ⏎ line2 end")
        ok = ok && all.contains("[WARN] [Test] " + String(repeating: "X", count: 64) + "…")
        ok = ok && all.contains("[ERROR] [Test] boom")
        ok = ok && !all.contains("line1\nline2")
        ok = ok && !all.contains(String(repeating: "X", count: 65) + "…")

        if let mode = (try? fm.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? NSNumber)?.intValue {
            ok = ok && mode == 0o600
        } else {
            ok = false
        }
        if let dirMode = (try? fm.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber)?.intValue {
            ok = ok && dirMode == 0o700
        } else {
            ok = false
        }

        for index in 0..<20 {
            store.info("Rotate", "rotation message \(index)")
        }
        store.info("Rotate", "latest-marker")
        let total = store.totalBytes()
        ok = ok && fm.fileExists(atPath: store.backupURL.path)
        ok = ok && total > 0 && total <= 640
        let currentSize = (try? fm.attributesOfItem(atPath: store.fileURL.path)[.size] as? NSNumber)?.intValue ?? 0
        ok = ok && currentSize <= 320
        let tail = store.recentText(maxBytes: 1024)
        ok = ok && tail.contains("latest-marker")
        if let backupMode = (try? fm.attributesOfItem(atPath: store.backupURL.path)[.posixPermissions] as? NSNumber)?.intValue {
            ok = ok && backupMode == 0o600
        } else {
            ok = false
        }

        store.clear()
        ok = ok && store.totalBytes() == 0
        ok = ok && store.recentText().isEmpty

        // 05 回归：两个 AppLogStore 实例并发写，每条编号必须恰好出现一次（轮转禁用，避免影响计数）。
        func concurrentEntries(_ text: String) -> [String] {
            text.split(whereSeparator: { $0 == "\n" }).compactMap { line in
                guard let range = line.range(of: "[Concurrent] ") else { return nil }
                return String(line[range.upperBound...])
            }
        }
        let concurrentDir = fm.temporaryDirectory.appendingPathComponent("toolbox-selftest-log-concurrent-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: concurrentDir) }
        let storeA = AppLogStore(directoryURL: concurrentDir, maxFileBytes: 524_288, maxMessageLength: 128)
        let storeB = AppLogStore(directoryURL: concurrentDir, maxFileBytes: 524_288, maxMessageLength: 128)
        let group = DispatchGroup()
        for worker in 0..<2 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let writer = worker == 0 ? storeA : storeB
                for i in 0..<1500 { writer.info("Concurrent", "entry-\(worker)-\(i)") }
                group.leave()
            }
        }
        group.wait()
        let combined = storeA.recentText(maxBytes: 1_048_576)
        let entries = concurrentEntries(combined)
        let unique = Set(entries)
        let concurrentOK = entries.count == 3000 && unique.count == 3000
        ok = ok && concurrentOK
        if !concurrentOK { print("[selftest] app log concurrent entries=\(entries.count) unique=\(unique.count)") }

        // 05 回归：两个独立进程同时通过 AppLogStore 追加，验证跨进程文件锁。
        let processDir = fm.temporaryDirectory.appendingPathComponent("toolbox-selftest-log-processes-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: processDir) }
        var processOK = true
        if let executable = Bundle.main.executableURL {
            var children: [Process] = []
            for worker in 0..<2 {
                let child = Process()
                child.executableURL = executable
                child.arguments = ["--log-concurrency-worker", processDir.path, "\(worker)", "1500"]
                child.standardInput = FileHandle.nullDevice
                child.standardOutput = FileHandle.nullDevice
                child.standardError = FileHandle.nullDevice
                do { try child.run(); children.append(child) } catch { processOK = false }
            }
            for child in children {
                child.waitUntilExit()
                if child.terminationStatus != 0 { processOK = false }
            }
            if processOK {
                let processStore = AppLogStore(directoryURL: processDir, maxFileBytes: 524_288, maxMessageLength: 128)
                let processEntries = concurrentEntries(processStore.recentText(maxBytes: 1_048_576))
                let processUnique = Set(processEntries)
                processOK = processEntries.count == 3000 && processUnique.count == 3000
                if !processOK { print("[selftest] app log cross-process entries=\(processEntries.count) unique=\(processUnique.count)") }
            }
        } else {
            processOK = false
        }
        ok = ok && processOK

        // 05 回归：轮转边界保留完整行、无重复编号；保留的是最新一段连续后缀。
        let boundaryDir = fm.temporaryDirectory.appendingPathComponent("toolbox-selftest-log-boundary-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: boundaryDir) }
        let boundaryStore = AppLogStore(directoryURL: boundaryDir, maxFileBytes: 700, maxMessageLength: 128)
        for index in 0..<100 { boundaryStore.info("Boundary", "boundary-\(index)-END-\(index)") }
        func boundaryIndexes(_ data: Data) -> [Int]? {
            let text = String(decoding: data, as: UTF8.self)
            var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if lines.last == "" { lines.removeLast() }
            var indexes: [Int] = []
            for line in lines {
                guard let category = line.range(of: "[Boundary] ") else { return nil }
                let message = line[category.upperBound...]
                guard message.hasPrefix("boundary-") else { return nil }
                let rest = message.dropFirst("boundary-".count)
                guard let endRange = rest.range(of: "-END-") else { return nil }
                guard let first = Int(rest[..<endRange.lowerBound]),
                      let second = Int(rest[endRange.upperBound...]),
                      first == second, (0..<100).contains(first) else { return nil }
                indexes.append(first)
            }
            return indexes
        }
        let boundaryCurrentData = (try? Data(contentsOf: boundaryStore.fileURL)) ?? Data()
        let boundaryBackupData = (try? Data(contentsOf: boundaryStore.backupURL)) ?? Data()
        let boundaryCurrent = boundaryIndexes(boundaryCurrentData)
        let boundaryBackup = boundaryIndexes(boundaryBackupData)
        let boundarySizes = boundaryCurrentData.count + boundaryBackupData.count
        var boundaryOK = boundaryCurrent != nil && boundaryBackup != nil && fm.fileExists(atPath: boundaryStore.backupURL.path)
        if let currentIndexes = boundaryCurrent, let backupIndexes = boundaryBackup, let minIndex = (backupIndexes + currentIndexes).min() {
            let merged = backupIndexes + currentIndexes
            boundaryOK = boundaryOK
                && !merged.isEmpty
                && boundaryCurrentData.count <= 700 && boundaryBackupData.count <= 700
                && boundarySizes <= 1400
                && Set(merged).count == merged.count
                && merged == Array(minIndex..<(minIndex + merged.count))
                && merged == Array((100 - merged.count)..<100)
                && (backupIndexes.isEmpty || currentIndexes.isEmpty || (backupIndexes.max() ?? -1) < (currentIndexes.min() ?? 0))
        } else {
            boundaryOK = false
        }
        ok = ok && boundaryOK
        if !boundaryOK { print("[selftest] app log rotation boundary currentCount=\(boundaryCurrent?.count ?? -1) backupCount=\(boundaryBackup?.count ?? -1) totalBytes=\(boundarySizes)") }
        print("[selftest] app log concurrency -> \(concurrentOK && processOK && boundaryOK ? "OK" : "FAIL") (instances=\(entries.count)/\(unique.count), processes=\(processOK), rotation=\(boundaryOK))")

        if !ok {
            print("[selftest] app log store check failed: \(all.replacingOccurrences(of: "\n", with: " | "))")
        }
        return ok
    }

    @MainActor
    @discardableResult
    private static func writeImage(_ image: NSImage, name: String) -> Bool {
        guard
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:])
        else {
            print("[selftest] preview encode failed for \(name) -> FAIL")
            return false
        }
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        do {
            try png.write(to: url)
            print("[selftest] preview written: \(url.lastPathComponent) \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
            return true
        } catch {
            print("[selftest] preview write failed: \(name): \(error) -> FAIL")
            return false
        }
    }

    @MainActor
    @discardableResult
    private static func writePNG<Content: View>(_ content: Content, name: String, size: CGSize) -> Bool {
        if let image = snapshot(content, size: size) {
            return writeImage(image, name: name)
        }

        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard
            let image = renderer.nsImage,
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:])
        else {
            print("[selftest] preview render failed for \(name) -> FAIL")
            return false
        }
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        do {
            try png.write(to: url)
            print("[selftest] preview written: \(url.lastPathComponent)")
            return true
        } catch {
            print("[selftest] preview write failed: \(name): \(error) -> FAIL")
            return false
        }
    }
}
