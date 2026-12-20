import AppKit
import SwiftUI

/// 无 GUI 冒烟测试：验证面板、主题、热键、权限查询，并离屏渲染预览图。
enum SelfTest {
    @MainActor
    static func run() -> Bool {
        // 自检不访问 Keychain：ad-hoc 重签后 ACL 授权弹窗会卡住无 GUI 进程
        setenv("TOOLBOX_DISABLE_KEYCHAIN", "1", 1)
        var passed = true

        let theme = ThemeTokens.tokens(for: .frosted)
        let size = theme.panelSize
        let panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size))
        let model = PanelModel()
        let actions = PanelActions()
        let previewData = previewStores()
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
        if runningInUnifiedHelper && hostAppName != "Toolbox.app" {
            passed = false
        }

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
        if hosting.frame.size != size { passed = false }

        if !testAIConversationIsolation() { passed = false }
        if !testChatMessageMigration() { passed = false }
        if !testAlarmPastTime() { passed = false }
        if !testPanelHeightRange() { passed = false }
        if !testPanelGridLayout() { passed = false }
        if !testPasteOutcomeText() { passed = false }
        if !testBaseURLValidation() { passed = false }
        if !testProviderDetection() { passed = false }
        if !testStoreSchemaMigration() { passed = false }
        if !testSearchEndpointNormalization() { passed = false }
        if !testCalculatorPercentage() { passed = false }
        if !testHeightMigration() { passed = false }
        if !testExportExcludesKey() { passed = false }
        if !testPluginProtocol() { passed = false }
        if !testPluginLayoutAndScript() { passed = false }
        if !testPluginNetworkPolicy() { passed = false }
        if !testPluginFlowAndUpgrade() { passed = false }
        if !testExamplePlugins() { passed = false }
        if !testPluginPackage() { passed = false }
        if !testNativePluginRuntime() { passed = false }
        if !testNativeRestartDetection() { passed = false }
        if !testUpdateSystem() { passed = false }
        if !testUpdatePlugins() { passed = false }
        if !testUpdateSignedBundle() { passed = false }
        if !testGitHubUpdateParsing() { passed = false }
        if !testShellExecutor() { passed = false }

        renderPreviews()
        return passed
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
    private static func testPanelGridLayout() -> Bool {
        // 9 项、412 高、3 列时必须三行完整落在可视区，不能第三行被 footer 裁掉。
        let height = PanelGridLayout.cardHeight(totalCount: 9, panelHeight: 412, columnCount: 3, spacing: 8, preferredHeight: 146)
        let rows = PanelGridLayout.rows(totalCount: 9, columnCount: 3)
        let needed = CGFloat(rows) * height + CGFloat(rows - 1) * 8
        let available: CGFloat = 412 - 100
        let ok = rows == 3 && needed <= available && height >= PanelGridLayout.minCardHeight
        print("[selftest] panel grid layout: 9 items @412 -> rows=\(rows), card=\(height), needed=\(needed), available=\(available) -> \(ok ? "OK" : "FAIL")")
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

    @MainActor
    private static func testCalculatorPercentage() -> Bool {
        func value(_ expression: String) -> Double? {
            if case .value(let value) = Calc.evaluate(expression) { return value }
            return nil
        }
        let cases: [(String, Double)] = [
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
        let old = AIConfig.baseURL
        defer { AIConfig.baseURL = old }
        AIConfig.baseURL = "https://api.deepseek.com/v1"
        let deepseek = AIConfig.detectedProviderID
        AIConfig.baseURL = "http://localhost:11434/v1"
        let ollama = AIConfig.detectedProviderID
        AIConfig.baseURL = "https://api.openai.com/v1"
        let openai = AIConfig.detectedProviderID
        let ok = deepseek == "deepseek" && ollama == "ollama" && openai == "openai"
        print("[selftest] provider detection: \(deepseek)/\(ollama)/\(openai) -> \(ok ? "OK" : "FAIL")")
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
        let store = PluginStore(directory: dir, observesChanges: false)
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
        let store = PluginStore(directory: dir, observesChanges: false)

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
        let cleanupStore = PluginStore(directory: cleanupDir, observesChanges: false)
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
        let failedStore = PluginStore(directory: failedDir, observesChanges: false)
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
        let mismatchStore = PluginStore(directory: mismatchDir, observesChanges: false)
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
            let trustStore = PluginStore(directory: trustDir, observesChanges: false)
            _ = try installTestPackage(json: trustJSON, store: trustStore)
            trustStore.setTrusted("com.example.trust", true)
            let reloaded = PluginStore(directory: trustDir, observesChanges: false)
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

    @MainActor
    private static func testExamplePlugins() -> Bool {
        let directory = URL(fileURLWithPath: "docs/plugins", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else {
            print("[selftest] example plugins -> SKIP (不在项目目录)")
            return true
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
        let sdkURL = URL(fileURLWithPath: "Apps/Shared/NativePluginSDK.swift")
        guard FileManager.default.fileExists(atPath: sdkURL.path) else {
            print("[selftest] native plugin -> SKIP (不在项目目录)")
            return true
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-native-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let sourceURL = root.appendingPathComponent("TestPlugin.swift")
            let dylibURL = root.appendingPathComponent("TestPlugin.dylib")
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
                print("[selftest] native plugin -> SKIP (xcrun sdk)")
                return true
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
            try data.write(to: root.appendingPathComponent("plugin.json"))
            let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
            try manifest.validate()
            let installed = PluginStore.InstalledPlugin(manifest: manifest, directory: root)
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
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let store = PluginStore(directory: dir, observesChanges: false)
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
            defaults.set("old", forKey: "updateTestKey")
            let manager = UpdateManager(appBundle: app, supportDirectory: support, defaults: defaults, signApp: false)

            let migrations: [UpdateMigration] = [
                UpdateMigration(target: .defaults, op: .set, key: "updateTestKey", path: nil, file: nil, from: nil, to: nil, value: .string("new")),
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
                && defaults.string(forKey: "updateTestKey") == "new"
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
                && defaults.string(forKey: "updateTestKey") == "old"
            if let data = try? Data(contentsOf: jsonURL),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let a = obj["a"] as? [String: Any] {
                ok = ok && (a["b"] as? String) == "old" && (obj["keep"] as? Int) == 1
            } else { ok = false }
            var secondRollbackRejected = false
            do { _ = try manager.rollback() } catch { secondRollbackRejected = true }
            ok = ok && secondRollbackRejected

            // 迁移中途失败：自动恢复 app、默认值和 JSON 文件
            let failingMigrations: [UpdateMigration] = [
                UpdateMigration(target: .defaults, op: .set, key: "updateTestKey", path: nil, file: nil, from: nil, to: nil, value: .string("broken")),
                UpdateMigration(target: .json, op: .remove, key: nil, path: "a", file: "modules/test/missing.json", from: nil, to: nil, value: nil),
            ]
            let badURL = try makeUpdatePackage(root: root, appBundle: app, version: "4.0.9", marker: "4.0.9", migrations: failingMigrations).0
            let badPrepared = try UpdatePackage.prepare(from: badURL)
            defer { UpdatePackage.cleanup(badPrepared) }
            var failedApplyRejected = false
            do { _ = try manager.apply(badPrepared, installPlugin: { _ in }, removePlugin: { _ in }) } catch { failedApplyRejected = true }
            let badRolledBack = manager.currentVersion == "4.0.0"
                && (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/marker.txt"), encoding: .utf8)) == "4.0.0"
                && defaults.string(forKey: "updateTestKey") == "old"
                && manager.loadState().rollback == nil
            ok = ok && failedApplyRejected && badRolledBack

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
        let pluginStore = PluginStore(directory: support.appendingPathComponent("plugins", isDirectory: true), observesChanges: false)
        guard let pluginDefaults = UserDefaults(suiteName: SharedKeys.suiteName) else { return false }
        defer {
            for suffix in ["enabled", "pinned", "lastUsedAt", "trusted"] {
                pluginDefaults.removeObject(forKey: "plugin.com.example.update-test.\(suffix)")
            }
        }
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

    private static func testUpdateSignedBundle() -> Bool {
        let sourceApp = HostPaths.appBundle
        guard FileManager.default.fileExists(atPath: sourceApp.appendingPathComponent("Contents/Info.plist").path) else {
            print("[selftest] update signed bundle -> SKIP")
            return true
        }
        let current = (try? PropertyListSerialization.propertyList(
            from: Data(contentsOf: sourceApp.appendingPathComponent("Contents/Info.plist")),
            format: nil
        ) as? [String: Any])?["CFBundleShortVersionString"] as? String ?? "4.0.0"
        guard let semver = SemVer(current) else { return false }
        let next = "\(semver.major).\(semver.minor).\(semver.patch + 1)"
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-update-sign-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Toolbox.app", isDirectory: true)
        let suite = "toolbox.update.sign.test.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: sourceApp, to: app)
            let manager = UpdateManager(
                appBundle: app,
                supportDirectory: root.appendingPathComponent("support", isDirectory: true),
                defaults: defaults,
                signApp: true
            )
            let helperInfo = app.appendingPathComponent("Contents/Library/Helper/ToolboxAgent.app/Contents/Info.plist")
            let helperVersionBefore = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: helperInfo), format: nil) as? [String: Any])?["CFBundleShortVersionString"] as? String
            let updateURL = try makeUpdatePackage(root: root, appBundle: app, version: next, marker: "signed-\(next)").0
            let prepared = try UpdatePackage.prepare(from: updateURL)
            defer { UpdatePackage.cleanup(prepared) }
            let state = try manager.apply(prepared, installPlugin: { _ in }, removePlugin: { _ in })
            let helperVersionAfter = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: helperInfo), format: nil) as? [String: Any])?["CFBundleShortVersionString"] as? String
            let appliedOK = state.currentVersion == next && manager.currentVersion == next
                && Self.verifyCodesign(app)
                && helperVersionBefore == helperVersionAfter
            let rolled = try manager.rollback()
            let rollbackOK = rolled.currentVersion == current && manager.currentVersion == current
                && Self.verifyCodesign(app)
            let ok = appliedOK && rollbackOK
            print("[selftest] update signed bundle -> \(ok ? "OK" : "FAIL") (apply=\(appliedOK), rollback=\(rollbackOK))")
            return ok
        } catch {
            print("[selftest] update signed bundle -> FAIL \(error)")
            return false
        }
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

    private static func testShellExecutor() -> Bool {
        final class Box {
            var status: Int32 = -1
            var output = ""
        }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            let result = await PluginShellRunner.execute(
                "echo toolbox-shell-ok",
                workingDirectory: URL(fileURLWithPath: NSTemporaryDirectory())
            )
            box.status = result.status
            box.output = result.output
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 10)
        let ok = box.status == 0 && box.output.contains("toolbox-shell-ok")
        print("[selftest] shell executor -> \(ok ? "OK" : "FAIL") (status=\(box.status), t=\(Date().timeIntervalSince1970), output=\(box.output.prefix(120)))")
        return ok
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
            let store = PluginStore(directory: installDir, observesChanges: false)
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
            final class ShellBox {
                var status: Int32 = -1
                var output = ""
            }
            let box = ShellBox()
            let semaphore = DispatchSemaphore(value: 0)
            Task.detached {
                let result = await PluginShellRunner.execute(command, workingDirectory: outputDir)
                box.status = result.status
                box.output = result.output
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 15)
            ok = ok && box.status == 0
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

    @MainActor
    private static func renderPreviews() {
        // 首页：三套主题 + 深色 + 加高
        renderPreview(theme: .flat, name: "preview-flat.png")
        renderPreview(theme: .frosted, name: "preview-frosted.png")
        renderPreview(theme: .frosted, name: "preview-frosted-dark.png", dark: true)
        renderPreview(theme: .frosted, name: "preview-frosted-tall.png", height: 560)
        renderPreview(theme: .frosted, name: "preview-small.png", height: 360)
        renderPreview(theme: .custom, name: "preview-custom.png")
        renderPreview(theme: .frosted, name: "preview-search.png", searching: true, query: "git")

        // 管理态
        renderPreview(theme: .flat, name: "preview-manage-flat.png", managing: true)

        // 四个模块详情：三套主题
        for kind in ThemeKind.allCases {
            for module in ModuleKind.allCases {
                renderPreview(
                    theme: kind,
                    name: "preview-\(module.rawValue)-\(kind.rawValue).png",
                    module: module
                )
            }
        }

        // 收起态窗口徽标
        renderBallPreview(theme: .flat, name: "preview-ball-flat.png", shadow: true)
        renderBallPreview(theme: .frosted, name: "preview-ball.png", shadow: true)
        renderBallPreview(theme: .custom, name: "preview-ball-custom.png", shadow: true)

        renderMarkdownPreview()
        renderPluginPreview()
        renderAlarmPopupPreview()
        renderAlarmEditorPreview()

        // 旧文件名兼容（README / 已有脚本可能引用）
        renderPreview(theme: .flat, name: "preview-apple.png")
        renderPreview(theme: .custom, name: "preview-anime.png")
        renderPreview(theme: .flat, name: "preview-apple-dark.png", dark: true)
    }

    @MainActor
    private static func previewStores() -> (paste: PasteStore, launcher: LauncherStore, ai: AIChatStore, plugin: PluginStore) {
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
        let plugin = PluginStore(
            directory: dir.appendingPathComponent("plugins", isDirectory: true),
            observesChanges: false
        )
        return (paste, launcher, ai, plugin)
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
    ) {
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

        writePNG(
            content,
            name: name,
            size: CGSize(width: theme.panelSize.width + 56, height: theme.panelSize.height + 56)
        )
    }


    @MainActor
    private static func renderPluginPreview() {
        let theme = ThemeTokens.tokens(for: .frosted)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-plugin-preview-\(UUID().uuidString)", isDirectory: true)
        let store = PluginStore(directory: dir, observesChanges: false)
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
        guard (try? installTestPackage(json: json, store: store)) != nil else { return }

        let previewData = previewStores()
        let alarmStore = AlarmStore(loadsFromDisk: false)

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
            writePNG(
                content,
                name: name,
                size: CGSize(width: theme.panelSize.width + 56, height: theme.panelSize.height + 56)
            )
        }

        let home = PanelModel()
        home.themeKind = .frosted
        render(home, name: "preview-plugin-home.png")

        let runner = PanelModel()
        runner.themeKind = .frosted
        runner.activePluginID = "com.example.hello"
        render(runner, name: "preview-plugin-runner.png")
    }
    @MainActor
    private static func renderMarkdownPreview() {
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

        writePNG(content, name: "preview-markdown.png", size: CGSize(width: 420, height: 560))
    }

    @MainActor
    private static func renderAlarmPopupPreview() {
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

        writePNG(content, name: "preview-alarm-popup.png", size: CGSize(width: 460, height: 440))
    }

    @MainActor
    private static func renderAlarmEditorPreview() {
        let store = AlarmStore(loadsFromDisk: false)
        store.fillSamplesForPreview()

        var scheduled = store.sortedAlarms.first ?? Alarm()
        scheduled.mode = .scheduled
        scheduled.repeatWeekdays = [2, 3, 4, 5, 6]
        scheduled.background = AlarmBackground(kind: .gradient, topHex: "FF9A7B", bottomHex: "F0568C")
        scheduled.soundMode = .periodic
        scheduled.soundPreset = "Glass"
        renderAlarmEditor(sample: scheduled, height: 516, expandPresets: false, name: "preview-alarm-editor.png")
        renderAlarmEditor(sample: scheduled, height: 900, expandPresets: false, name: "preview-alarm-editor-scheduled.png")

        var countdown = store.sortedAlarms.last ?? Alarm()
        countdown.mode = .countdown
        countdown.countdownSeconds = 300
        countdown.background = AlarmBackground(kind: .gradient, topHex: "6FB8FF", bottomHex: "8B5CF6")
        countdown.soundPreset = "Ping"
        renderAlarmEditor(sample: countdown, height: 1240, expandPresets: true, name: "preview-alarm-editor-long.png")
    }

    @MainActor
    private static func renderAlarmEditor(
        sample: Alarm,
        height: CGFloat,
        expandPresets: Bool,
        name: String
    ) {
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
                Text("拖动标题移动 · 点条目直接粘贴")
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

        writePNG(content, name: name, size: CGSize(width: 432, height: height + 56))
    }

    @MainActor
    private static func renderBallPreview(theme kind: ThemeKind, name: String, shadow: Bool) {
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

        writePNG(ball, name: name, size: CGSize(width: 140, height: 140))
    }

    /// 预览壁纸：模拟桌面，让玻璃 / 半透明效果能看出来。
    struct PreviewWallpaper: View {
        let dark: Bool

        var body: some View {
            ZStack {
                LinearGradient(
                    colors: dark
                        ? [Color(hex: 0x171C28), Color(hex: 0x2A1F38), Color(hex: 0x1B2A33)]
                        : [Color(hex: 0x8FC8FF), Color(hex: 0xFFB9D6), Color(hex: 0xB7A6FF)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(Color(hex: 0xFF8FB6, opacity: dark ? 0.22 : 0.34))
                    .frame(width: 380, height: 380)
                    .blur(radius: 110)
                    .offset(x: -170, y: -200)
                Circle()
                    .fill(Color(hex: 0x6EC8FF, opacity: dark ? 0.18 : 0.28))
                    .frame(width: 340, height: 340)
                    .blur(radius: 100)
                    .offset(x: 180, y: 30)
                Circle()
                    .fill(Color(hex: 0xFFE6A8, opacity: dark ? 0.12 : 0.22))
                    .frame(width: 280, height: 280)
                    .blur(radius: 100)
                    .offset(x: 60, y: 240)
            }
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

    @MainActor
    private static func writeImage(_ image: NSImage, name: String) {
        guard
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:])
        else {
            print("[selftest] WARN: preview encode failed for \(name)")
            return
        }
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        do {
            try png.write(to: url)
            print("[selftest] preview written: \(url.lastPathComponent) \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
        } catch {
            print("[selftest] WARN: preview write failed: \(error)")
        }
    }

    @MainActor
    private static func writePNG<Content: View>(_ content: Content, name: String, size: CGSize) {
        if let image = snapshot(content, size: size) {
            writeImage(image, name: name)
            return
        }

        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard
            let image = renderer.nsImage,
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:])
        else {
            print("[selftest] WARN: preview render failed for \(name)")
            return
        }
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        do {
            try png.write(to: url)
            print("[selftest] preview written: \(url.lastPathComponent)")
        } catch {
            print("[selftest] WARN: preview write failed: \(error)")
        }
    }
}
