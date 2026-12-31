import AppKit

// M0 原型入口：LSUIElement 常驻代理，无 Dock 图标，菜单栏+全局热键唤出悬浮面板。
// 自检专用：由 AppLogStore 并发自检拉起两个子进程，验证跨进程写入不丢记录。
if let modeIndex = CommandLine.arguments.firstIndex(of: "--log-concurrency-worker"),
   CommandLine.arguments.count >= modeIndex + 4 {
    let directory = URL(fileURLWithPath: CommandLine.arguments[modeIndex + 1], isDirectory: true)
    let worker = CommandLine.arguments[modeIndex + 2]
    let count = Int(CommandLine.arguments[modeIndex + 3]) ?? 0
    let store = AppLogStore(directoryURL: directory, maxFileBytes: 524_288, maxMessageLength: 128)
    for index in 0..<count {
        store.info("Concurrent", "entry-\(worker)-\(index)")
    }
    exit(0)
}

L10n.applyAtLaunch()
let app = NSApplication.shared

if CommandLine.arguments.contains("--self-test") {
    let ok = MainActor.assumeIsolated { SelfTest.run() }
    print(ok ? "SELF-TEST: OK" : "SELF-TEST: FAILED")
    exit(ok ? 0 : 1)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
