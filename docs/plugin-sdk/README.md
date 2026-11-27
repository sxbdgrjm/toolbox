# Toolbox 原生插件 SDK

`ToolboxPluginSDK.swift` 是原生插件需要与自己的 Swift 源码一起编译的协议文件。

```bash
swiftc -emit-library \
  -o native/MyPlugin.dylib \
  scripts/main.swift \
  ToolboxPluginSDK.swift \
  -framework AppKit -framework SwiftUI
```

插件入口类必须继承 `NSObject`，显式标注 `@objc(MyPlugin)`，并实现 `ToolboxNativePlugin`。
`@objc` 类名在进程内必须全局唯一，建议使用带插件前缀的类名。

宿主只会在插件被用户设为「完全信任」后 `dlopen` 这个 dylib。原生代码和宿主同进程运行，拥有进程权限，必须只加载可信插件。
