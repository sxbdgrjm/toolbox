# 液态玻璃 Demo

一个最小的独立 macOS App，用来验证「真·液态玻璃」在本机的实际效果：

- 窗口整个背景 = `NSGlassEffectView`（macOS 26+），不是模拟；
- 可一键切换 **真玻璃 / 毛玻璃** 对比；
- 可切换玻璃样式 `Regular / Clear`、Tint（无 / 白 / 蓝 / 粉）；
- 日志写入 `/tmp/liquid-glass-demo.log`（启动时的系统版本、可用性、实际使用的材质）。

## 运行

```bash
./Demos/LiquidGlassDemo/run.sh
```

无签名/开发者账号要求（ad-hoc）。
