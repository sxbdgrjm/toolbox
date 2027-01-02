import AppKit
import SwiftUI

struct PasteModuleView: View {
    @ObservedObject var store: PasteStore
    let theme: ThemeTokens
    var onPaste: (TextTemplate) -> Void
    var onNotify: (String) -> Void

    @State private var dynamic = false
    @State private var showVariableGuide = false
    @State private var editorTitle = ""
    @State private var editorText = ""
    @State private var editorGroup = ""
    @State private var editingID: UUID?
    @State private var expandedID: UUID?

    @FocusState private var titleFocused: Bool
    @FocusState private var contentFocused: Bool

    private let pasteTint = Color(hex: 0xF0568C)

    private var canSave: Bool {
        !editorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.loadWarning != nil {
                loadWarningBanner
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
            }

            editor
                .padding(.horizontal, 12)
                .padding(.top, 10)

            listHeader
                .padding(.horizontal, 16)
                .padding(.top, 11)
                .padding(.bottom, 6)

            templateList
        }
        .onChange(of: store.templates) { _, templates in
            // R3-13：数据被导入替换后，原编辑目标可能已不存在，主动退出编辑态避免“已更新”假成功。
            if let editingID, !templates.contains(where: { $0.id == editingID }) {
                self.editingID = nil
                titleFocused = false
                onNotify("原模板已不存在，已切换为新建")
            }
            if let expandedID, !templates.contains(where: { $0.id == expandedID }) {
                self.expandedID = nil
            }
        }
    }

    /// R3-15：数据文件异常 / 版本过高时的可见提示（含损坏备份文件名），避免静默回退种子数据。
    private var loadWarningBanner: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(Color(hex: 0xFF9F0A))
                .padding(.top, 1)
            Text(store.loadWarning ?? "")
                .font(.system(size: 10, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("知道了") {
                store.dismissLoadWarning()
            }
            .buttonStyle(.plain)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(theme.accent)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .cardSurface(theme, radius: 10)
    }

    // MARK: 新建 / 编辑

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("标题（可留空，取首行）", text: $editorTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                    .focused($titleFocused)

                Menu {
                    Toggle("启用动态变量", isOn: $dynamic)
                    Divider()
                    Button("日期") { insertVariable("date") }
                    Button("时间") { insertVariable("time") }
                    Button("剪贴板文本") { insertVariable("clipboard") }
                    Button("填空（可修改字段名）") { insertVariable("input:" + L10n.t("姓名")) }
                    Divider()
                    Button("变量怎么用？") { showVariableGuide = true }
                } label: {
                    Label(L10n.t(dynamic ? "已启用变量" : "插入变量"), systemImage: "curlybraces")
                        .foregroundStyle(dynamic ? theme.accent : theme.secondaryText)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("粘贴时自动填入日期、时间、剪贴板或你输入的内容")
                .popover(isPresented: $showVariableGuide) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("变量怎么用？").font(.headline)
                        Text("选择变量后保存模板。点「粘贴」时，工具箱会替换占位符。")
                        Text("你好，{{input:姓名}}，今天是 {{date}}。")
                            .font(.callout.monospaced()).padding(10)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        Text("填一次姓名，日期自动带入。剪贴板文本需要确认，复制按钮始终复制原文。")
                            .foregroundStyle(.secondary)
                    }.font(.callout).frame(width: 238, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true).padding(15)
                }
                if editingID != nil {
                    TagChip(text: "编辑中", theme: theme, tint: pasteTint)
                }

                Spacer(minLength: 0)
            }

            TextField("输入文本，点「保存」加入模板", text: $editorText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(theme.primaryText)
                .lineLimit(1...3)
                .focused($contentFocused)
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .frame(height: 48, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(theme.fieldFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            contentFocused ? theme.accent.opacity(0.55) : theme.cardBorder,
                            lineWidth: contentFocused ? 1 : 0.5
                        )
                )
            .animation(.easeOut(duration: 0.15), value: contentFocused)

            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(theme.tertiaryText)

                TextField("分组（可选）", text: $editorGroup)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                    .frame(width: 92)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(theme.fieldFill)
                    )

                if !store.existingGroups.isEmpty {
                    Menu {
                        ForEach(store.existingGroups, id: \.self) { group in
                            Button(group) { editorGroup = group }
                        }
                        if !editorGroup.isEmpty {
                            Divider()
                            Button("清空分组") { editorGroup = "" }
                        }
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.secondaryText)
                            .frame(width: 21, height: 21)
                            .background(Circle().fill(theme.chipBackground))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("选择已有分组")
                }

                Text(editingID == nil ? "新建模板" : "编辑模板")
                    .font(.system(size: 10, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if editingID != nil {
                    PillButton(title: "取消", theme: theme) { resetEditor() }
                }
                PillButton(
                    title: editingID == nil ? "保存" : "更新",
                    theme: theme,
                    systemImage: "tray.and.arrow.down",
                    prominent: true,
                    enabled: canSave
                ) {
                    save()
                }
            }
        }
        .padding(11)
        .cardSurface(theme, interactive: false)
    }

    // MARK: 列表头

    private var listHeader: some View {
        HStack(spacing: 6) {
            SectionHeader(title: "我的模板", theme: theme, systemImage: "tray.full")
            Spacer(minLength: 0)
            Text("\(store.templates.count)")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.tertiaryText)
        }
    }

    // MARK: 模板列表（按分组分区）

    private var templateList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if store.templates.isEmpty {
                    emptyState
                } else {
                    ForEach(store.groupedTemplates, id: \.title) { section in
                        groupHeader(section.title, count: section.templates.count)

                        ForEach(section.templates) { template in
                            TemplateRowView(
                                template: template,
                                theme: theme,
                                tint: pasteTint,
                                expanded: expandedID == template.id,
                                onPaste: { onPaste(template) },
                                onCopy: { copy(template.content) },
                                onEdit: { startEdit(template) },
                                onDelete: { delete(template) },
                                onToggle: { toggleExpand(template) }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.never)
    }

    private func groupHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: title == TextTemplate.ungroupedTitle ? "tray" : "folder.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(theme.tertiaryText)
            Text(verbatim: title == TextTemplate.ungroupedTitle ? L10n.t(title) : title)
                .font(.system(size: 10.5, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
            Text("\(count)")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.tertiaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            IconTile(symbol: "doc.text", tint: pasteTint, theme: theme, size: 40)
                .padding(.bottom, 2)
            Text("还没有模板")
                .font(.system(size: 12, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
            Text("把常用文本存在这里，点「粘贴」一键发到当前输入框。")
                .font(.system(size: 10, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 240)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    // MARK: 操作

    private func insertVariable(_ key: String) {
        dynamic = true
        editorText += "{{" + key + "}}"
        contentFocused = true
    }

    private func save() {
        guard canSave else { return }
        if let editingID {
            if store.update(id: editingID, title: editorTitle, content: editorText, group: editorGroup, dynamic: dynamic) {
                onNotify("已更新模板")
                resetEditor()
            } else {
                // 目标 id 已不存在（例如导入替换了列表）：不报假成功，保留草稿并切回新建。
                self.editingID = nil
                onNotify("原模板已不存在，未更新；可再次保存为新模板")
            }
        } else {
            if store.add(title: editorTitle, content: editorText, group: editorGroup, dynamic: dynamic) != nil {
                onNotify("已保存模板")
                resetEditor()
            } else {
                onNotify("内容为空，未保存")
            }
        }
    }

    private func startEdit(_ template: TextTemplate) {
        dynamic = template.isDynamic
        editorTitle = template.title
        editorText = template.content
        editorGroup = template.group ?? ""
        editingID = template.id
        titleFocused = true
    }

    private func delete(_ template: TextTemplate) {
        let deleted = store.delete(id: template.id)
        if editingID == template.id { resetEditor() }
        onNotify(deleted ? "已删除模板" : "模板已不存在，未删除")
    }

    private func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        onNotify("已复制到剪贴板")
    }

    private func toggleExpand(_ template: TextTemplate) {
        withAnimation(.easeOut(duration: 0.15)) {
            expandedID = expandedID == template.id ? nil : template.id
        }
    }

    private func resetEditor() {
        dynamic = false
        editorTitle = ""
        editorText = ""
        editorGroup = ""
        editingID = nil
        titleFocused = false
        contentFocused = false
    }
}

// MARK: - 模板行

private struct TemplateRowView: View {
    let template: TextTemplate
    let theme: ThemeTokens
    let tint: Color
    let expanded: Bool
    let onPaste: () -> Void
    let onCopy: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onToggle: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                IconTile(symbol: template.isDynamic ? "curlybraces" : "doc.text.fill", tint: tint, theme: theme, size: 26)

                Text(verbatim: template.title)
                    .font(.system(size: 12.5, weight: .semibold, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                HStack(spacing: 2) {
                    IconActionButton(symbol: "pencil", theme: theme, size: 22, help: "编辑", action: onEdit)
                    IconActionButton(symbol: "doc.on.doc", theme: theme, size: 22, help: "复制模板原文", action: onCopy)
                    IconActionButton(symbol: "trash", theme: theme, size: 22, help: "删除", action: onDelete)
                }
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)
                .animation(.easeOut(duration: 0.14), value: hovering)

                PillButton(title: "粘贴", theme: theme, prominent: true, help: "粘贴到当前输入框", action: onPaste)
            }

            Text(verbatim: template.content)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(theme.secondaryText)
                .textSelection(.enabled)
                .lineLimit(expanded ? nil : 2)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                Spacer()
                Button(action: onToggle) {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(theme.tertiaryText)
                        .frame(width: 18, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t(expanded ? "收起" : "展开全文"))
            }
        }
        .padding(10)
        .cardSurface(theme, radius: 12)
        .onHover { inside in
            hovering = inside
        }
    }
}

struct TemplateFillView: View {
    let plan: TemplatePlan
    let actions: PanelActions
    let cancel: () -> Void
    @State private var values = [String: String]()
    @FocusState private var focus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: plan.template.title).font(.headline).lineLimit(1)
            if plan.needsClipboard {
                Label("确认粘贴时将读取当前剪贴板文本。", systemImage: "doc.on.clipboard")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: plan.template.content).font(.callout.monospaced()).lineLimit(4)
                        .foregroundStyle(.secondary)
                    ForEach(plan.fields, id: \.self) { field in
                        Text(verbatim: field).lineLimit(1)
                        TextField("", text: Binding(get: { values[field] ?? "" }, set: { values[field] = $0 }))
                            .textFieldStyle(.roundedBorder).focused($focus, equals: field)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                Button("粘贴") { actions.finishTemplate(plan, values) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(plan.fields.contains { values[$0, default: ""].isEmpty })
            }
        }
        .padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(18).onAppear {
            actions.becomeKey()
            focus = plan.fields.first
        }
    }
}
