import AppKit

// M0 原型入口：LSUIElement 常驻代理，无 Dock 图标，菜单栏+全局热键唤出悬浮面板。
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
