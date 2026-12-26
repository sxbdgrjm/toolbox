import AppKit
import SwiftUI

/// 诊断日志查看窗口：查看/复制/清空最近日志，或直接在 Finder 中打开日志文件。
struct LogViewerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var text = ""
    @State private var status = ""
    @State private var confirmClear = false

    private var palette: SettingsPalette { SettingsPalette(colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsIconTile(
                    symbol: "doc.text.magnifyingglass",
                    gradient: [Color(hex: 0x6366F1), Color(hex: 0x8B5CF6)],
                    size: 30,
                    symbolSize: 13
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("诊断日志")
                        .font(.system(size: 14, weight: .semibold))
                    Text("只保存在本机 · 最多保留约 1 MB 轮转日志")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                SettingsGhostButton(title: "完成", symbol: "checkmark") { dismiss() }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if text.isEmpty {
                            Text("暂无日志")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                                .padding(.vertical, 60)
                        } else {
                            Text(text)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                        }
                    }
                    .id("log-bottom")
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.fieldFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.fieldStroke, lineWidth: 0.75)
                )
                .onChange(of: text) { _, _ in
                    guard !text.isEmpty else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo("log-bottom", anchor: .bottom)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 8) {
                Text(status.isEmpty ? L10n.format("日志文件：%@ KB", formattedSize) : status)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                SettingsGhostButton(title: "刷新", symbol: "arrow.clockwise") { reload() }
                SettingsGhostButton(title: "复制全部", symbol: "doc.on.doc") { copyAll() }
                SettingsGhostButton(title: "在 Finder 中显示", symbol: "folder") { revealInFinder() }
                SettingsGhostButton(title: "清空日志", symbol: "trash") { confirmClear = true }
            }
        }
        .padding(20)
        .frame(width: 760, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { reload() }
        .alert("清空日志？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) {
                AppLog.clear()
                reload()
                status = L10n.t("已清空日志")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除本机保存的全部诊断日志，无法恢复。")
        }
    }

    private var formattedSize: String {
        let bytes = AppLog.totalBytes()
        if bytes < 1024 { return "\(bytes) B" }
        return String(format: "%.1f", Double(bytes) / 1024.0)
    }

    private func reload() {
        text = AppLog.recentText(maxBytes: 256 * 1024)
        status = ""
    }

    private func copyAll() {
        let snapshot = AppLog.recentText(maxBytes: 256 * 1024)
        guard !snapshot.isEmpty else {
            status = L10n.t("暂无日志可复制")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(snapshot, forType: .string)
        status = L10n.t("已复制最近日志")
    }

    private func revealInFinder() {
        AppLog.ensureDirectory()
        if FileManager.default.fileExists(atPath: AppLog.fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([AppLog.fileURL])
        } else {
            NSWorkspace.shared.open(AppLog.directoryURL)
        }
    }
}