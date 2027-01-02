import AppKit
import SwiftUI

private extension LogLevel {
    var title: String {
        switch self {
        case .info: return "信息"
        case .warning: return "警告"
        case .error: return "错误"
        }
    }
}

/// 同一个快照驱动计数、列表和复制，避免复制时混入刚到达的记录。
struct DiagnosticLogView: View {
    @AppStorage(SharedKeys.detailedDiagnostics, store: MainPreview.isRendering
                ? MainPreview.previewDefaults : UserDefaults(suiteName: SharedKeys.suiteName))
    private var detailed = false
    @State private var hasLogData = false
    @State private var entries: [LogEntry] = []
    @State private var level: LogLevel?
    @State private var query = ""
    @State private var status = ""
    @State private var confirmClear = false
    @State private var revision = 0
    @FocusState private var searching: Bool

    private func logTint(_ level: LogLevel) -> Color {
        switch level {
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }

    var body: some View {
        let rows = LogEntry.filter(entries, level: level, query: query)
        VStack(alignment: .leading, spacing: 14) {
            GroupBox {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("详细诊断").font(.headline)
                        Text("记录操作、耗时和结果，不记录密钥、对话或剪贴板内容。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Toggle("详细诊断", isOn: $detailed).labelsHidden().toggleStyle(.switch)
                        .help("默认关闭，开启后仅记录后续操作。")
                }
                .padding(6)
            }
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Picker("日志级别", selection: $level) {
                            Text("全部").tag(nil as LogLevel?)
                            ForEach(LogLevel.allCases, id: \.self) { value in
                                Text(value.title).tag(Optional(value))
                            }
                        }
                        .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 300)
                        .help("按日志级别筛选")
                        Spacer(minLength: 4)
                        Text(L10n.format("%lld / %lld 条", rows.count, entries.count))
                            .monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    }
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索操作名称、请求编号或 HTTP 状态码", text: $query)
                            .textFieldStyle(.plain).focused($searching)
                            .help("搜索操作名称、请求编号或 HTTP 状态码")
                        if !query.isEmpty {
                            Button { query = ""; searching = true } label: {
                                Image(systemName: "xmark.circle.fill")
                            }.buttonStyle(.plain).accessibilityLabel("清除").help("清除")
                        }
                    }
                    .padding(.horizontal, 12).frame(height: 33)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(searching ? Color.accentColor : Color(nsColor: .separatorColor)))
                }.padding(14)
                Divider()
                HStack(spacing: 10) {
                    Text("时间").frame(width: 83, alignment: .leading)
                    Text("级别").frame(width: 62)
                    Text("操作与结果")
                    Spacer()
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 14).padding(.vertical, 7).background(Color(nsColor: .controlBackgroundColor))
                Divider()
                if rows.isEmpty {
                    VStack(spacing: 7) {
                        Image(systemName: entries.isEmpty ? "tray" : "magnifyingglass")
                            .font(.title).foregroundStyle(.secondary)
                        Text(entries.isEmpty ? "暂无日志" : "没有匹配的日志").font(.headline)
                        if entries.isEmpty {
                            Text("执行操作后点刷新，查看最新记录。").foregroundStyle(.secondary)
                        } else {
                            Button("重置筛选") { query = ""; level = nil }.help("重置筛选")
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                logRow(row)
                                Divider().padding(.leading, 14)
                            }
                        }
                    }.id((level?.rawValue ?? "all") + query)
                }
                Divider()
                HStack(spacing: 10) {
                    Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.bordered)
                        .help("刷新").accessibilityLabel("刷新").keyboardShortcut("r")
                    Button { revealInFinder() } label: { Image(systemName: "folder") }
                        .buttonStyle(.bordered)
                        .help("在 Finder 中显示").accessibilityLabel("在 Finder 中显示")
                    Button { confirmClear = true } label: { Image(systemName: "trash") }
                        .buttonStyle(.bordered)
                        .help("清空日志").accessibilityLabel("清空日志").disabled(entries.isEmpty && !hasLogData)
                    Spacer(minLength: 2)
                    Text(status.isEmpty ? "仅本机 · 512 KB 轮转" : status)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Button {
                        let board = NSPasteboard.general
                        board.clearContents()
                        status = board.setString(LogEntry.copyText(rows), forType: .string) ? "已复制筛选结果" : "复制失败"
                    } label: {
                        Label("复制筛选结果", systemImage: "doc.on.doc")
                    }.buttonStyle(.borderedProminent).disabled(rows.isEmpty)
                        .help("仅复制当前显示的日志")
                }.padding(12)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
        }
        .onChange(of: level) { _, _ in status = "" }
        .onChange(of: query) { _, _ in status = "" }
        .task(id: revision) {
            status = ""
            if MainPreview.isRendering {
                entries = LogEntry.parse("""
                2027-01-02 10:25:14.036 [INFO] [Detail] op=github.atom id=208BF1D2-BAE http=200 ms=184 result=ok timeout=false cancelled=false
                2027-01-02 10:25:13.852 [WARN] [Update] GitHub API → Release Atom
                2027-01-02 10:25:13.849 [ERROR] [Detail] op=github.api id=DA84E328-A42 http=429 ms=305 result=failed timeout=false cancelled=false
                """)
                return
            }
            let latest = await Task.detached(priority: .userInitiated) {
                let rows = LogEntry.parse(AppLog.recentText(maxBytes: 1024 * 1024))
                return (Array(rows.reversed()), !rows.isEmpty || AppLog.totalBytes() > 0)
            }.value
            if !Task.isCancelled { (entries, hasLogData) = latest }
        }
        .alert("清空日志？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) {
                guard !MainPreview.isRendering else { return }
                Task {
                    await Task.detached(priority: .userInitiated) { AppLog.clear() }.value
                    entries = []
                    hasLogData = false
                    revision += 1
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除本机保存的全部诊断日志，无法恢复。")
        }
    }

    private func logRow(_ row: LogEntry) -> some View {
        let tint = logTint(row.level)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: row.time).font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary).frame(width: 83, alignment: .leading)
                .help(String(row.line.prefix(23)))
            HStack(spacing: 4) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(row.level.title).font(.caption.weight(.medium))
            }
            .frame(width: 62, height: 20)
            entryDetail(row)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 14).padding(.vertical, 9)
    }

    @ViewBuilder
    private func entryDetail(_ row: LogEntry) -> some View {
        if let event = row.event {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: event.operation).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    Spacer(minLength: 0)
                    Text(event.resultTitle).fontWeight(.medium)
                    Text(verbatim: "\(event.ms) ms").monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.callout)
                Text(verbatim: (["ID " + event.requestID]
                    + (event.http.map { ["HTTP " + $0] } ?? [])
                    + (event.exitCode.map { [L10n.t("退出码") + " " + $0] } ?? [])).joined(separator: "  ·  "))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
        } else {
            Text(verbatim: row.detail).font(.system(size: 12, design: .monospaced))
        }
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
