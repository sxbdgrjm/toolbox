import AppKit
import SwiftUI

// MARK: - Markdown 解析

/// 表格列对齐方式（对应分隔行里的 `:---` / `:--:` / `---:`）。
enum MarkdownTableAlignment: Equatable {
    case left
    case center
    case right
    case none

    /// 解析一个分隔行单元格；不是合法分隔符时返回 nil。
    static func from(separatorCell cell: String) -> MarkdownTableAlignment? {
        var body = cell.trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return nil }
        let leading = body.hasPrefix(":")
        if leading { body.removeFirst() }
        let trailing = body.hasSuffix(":")
        if trailing { body.removeLast() }
        guard !body.isEmpty, body.allSatisfy({ $0 == "-" }) else { return nil }
        switch (leading, trailing) {
        case (true, true): return .center
        case (true, false): return .left
        case (false, true): return .right
        case (false, false): return MarkdownTableAlignment.none
        }
    }
}

enum MarkdownBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(language: String, content: String)
    case bullets([String])
    case ordered([String])
    case quote(String)
    case rule
    case table(header: [String], rows: [[String]], alignments: [MarkdownTableAlignment])
}

/// 按文本内容缓存解析结果：流式刷新时 SwiftUI 会反复重算 body，
/// 命中缓存后只做一次真正的全量解析。NSCache 自身线程安全。
private final class MarkdownBlockCacheEntry {
    let blocks: [MarkdownBlock]

    init(_ blocks: [MarkdownBlock]) {
        self.blocks = blocks
    }
}

private enum MarkdownParseCache {
    private static let cache: NSCache<NSString, MarkdownBlockCacheEntry> = {
        let cache = NSCache<NSString, MarkdownBlockCacheEntry>()
        cache.countLimit = 64
        return cache
    }()

    static func blocks(for text: String) -> [MarkdownBlock] {
        let key = text as NSString
        if let cached = cache.object(forKey: key) {
            return cached.blocks
        }
        let blocks = MarkdownParser.parseBlocks(text)
        cache.setObject(MarkdownBlockCacheEntry(blocks), forKey: key)
        return blocks
    }
}

enum MarkdownParser {
    /// 带内容缓存（上限 64 条）的入口；主线程调用。
    static func parse(_ text: String) -> [MarkdownBlock] {
        MarkdownParseCache.blocks(for: text)
    }

    /// 不做缓存的解析实现。
    static func parseBlocks(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        let lines = text.components(separatedBy: "\n")
        var index = 0
        var paragraph: [String] = []

        func flushParagraph() {
            let joined = paragraph.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(.paragraph(joined))
            }
            paragraph.removeAll()
        }

        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("```") {
                flushParagraph()
                let language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                index += 1
                var code: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix("```") {
                        index += 1
                        break
                    }
                    code.append(lines[index])
                    index += 1
                }
                blocks.append(.code(language: language, content: code.joined(separator: "\n")))
                continue
            }

            if line.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            if let heading = heading(line) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                index += 1
                continue
            }

            if line == "---" || line == "***" || line == "___" {
                flushParagraph()
                blocks.append(.rule)
                index += 1
                continue
            }

            if let table = tableBlock(in: lines, at: index) {
                flushParagraph()
                blocks.append(table.block)
                index = table.endIndex
                continue
            }

            // 孤立的表格分隔行（例如相邻表格之间）不当作正文，避免露出原始竖线
            if tableAlignments(line) != nil {
                flushParagraph()
                index += 1
                continue
            }

            if let bullet = bulletText(line) {
                flushParagraph()
                var items: [String] = [bullet]
                index += 1
                while index < lines.count,
                      let next = bulletText(lines[index].trimmingCharacters(in: .whitespaces)) {
                    items.append(next)
                    index += 1
                }
                blocks.append(.bullets(items))
                continue
            }

            if let ordered = orderedText(line) {
                flushParagraph()
                var items: [String] = [ordered.text]
                index += 1
                while index < lines.count,
                      let next = orderedText(lines[index].trimmingCharacters(in: .whitespaces)) {
                    items.append(next.text)
                    index += 1
                }
                blocks.append(.ordered(items))
                continue
            }

            if line.hasPrefix(">") {
                flushParagraph()
                var quoteLines: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix(">") else { break }
                    var content = String(candidate.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    index += 1
                }
                blocks.append(.quote(quoteLines.joined(separator: "\n")))
                continue
            }

            paragraph.append(raw)
            index += 1
        }

        flushParagraph()
        return blocks
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for character in line {
            if character == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.hasPrefix(" ") else { return nil }
        return (level, String(rest.dropFirst()).trimmingCharacters(in: .whitespaces))
    }

    private static func bulletText(_ line: String) -> String? {
        for prefix in ["- ", "* ", "+ "] {
            if line.hasPrefix(prefix) {
                return String(line.dropFirst(prefix.count))
            }
        }
        return nil
    }

    private static func orderedText(_ line: String) -> (number: Int, text: String)? {
        guard let dot = line.firstIndex(of: ".") else { return nil }
        let numberPart = line[line.startIndex..<dot]
        guard !numberPart.isEmpty, numberPart.allSatisfy({ $0.isNumber }) else { return nil }
        let afterDot = line.index(after: dot)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        let text = String(line[line.index(after: afterDot)...])
        return (Int(numberPart) ?? 1, text)
    }

    // MARK: 表格

    /// 识别 `| a | b |` + `|---|:--:|` 形式的表格；返回块与下一行下标。
    private static func tableBlock(
        in lines: [String],
        at index: Int
    ) -> (block: MarkdownBlock, endIndex: Int)? {
        guard index + 1 < lines.count else { return nil }
        let headerLine = lines[index].trimmingCharacters(in: .whitespaces)
        guard headerLine.contains("|") else { return nil }

        let header = tableCells(headerLine)
        guard !header.isEmpty, header.contains(where: { !$0.isEmpty }) else { return nil }

        let separatorLine = lines[index + 1].trimmingCharacters(in: .whitespaces)
        guard let alignments = tableAlignments(separatorLine),
              alignments.count == header.count
        else { return nil }

        var rows: [[String]] = []
        var cursor = index + 2
        while cursor < lines.count {
            let candidate = lines[cursor].trimmingCharacters(in: .whitespaces)
            guard !candidate.isEmpty, candidate.contains("|") else { break }
            // 遇到第二条分隔行：上一行其实是下一张表的表头，回退一行交给主循环
            if tableAlignments(candidate) != nil {
                if !rows.isEmpty {
                    rows.removeLast()
                    cursor -= 1
                }
                break
            }

            var cells = tableCells(candidate)
            if cells.count < header.count {
                cells.append(contentsOf: Array(repeating: "", count: header.count - cells.count))
            } else if cells.count > header.count {
                cells = Array(cells.prefix(header.count))
            }
            rows.append(cells)
            cursor += 1
        }
        return (.table(header: header, rows: rows, alignments: alignments), cursor)
    }

    /// 分隔行 → 每列对齐方式；不是分隔行时返回 nil。
    private static func tableAlignments(_ line: String) -> [MarkdownTableAlignment]? {
        guard line.contains("|") else { return nil }
        let cells = tableCells(line)
        guard !cells.isEmpty else { return nil }
        var alignments: [MarkdownTableAlignment] = []
        for cell in cells {
            guard let alignment = MarkdownTableAlignment.from(separatorCell: cell) else { return nil }
            alignments.append(alignment)
        }
        return alignments
    }

    /// 拆分一行表格单元格：去掉首尾竖线，支持 `\|` 转义，不做全角转换。
    private static func tableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }

        var cells: [String] = []
        var current = ""
        var cursor = trimmed.startIndex
        while cursor < trimmed.endIndex {
            let character = trimmed[cursor]
            if character == "\\" {
                let next = trimmed.index(after: cursor)
                if next < trimmed.endIndex, trimmed[next] == "|" {
                    current.append("|")
                    cursor = trimmed.index(after: next)
                    continue
                }
                current.append(character)
                cursor = next
                continue
            }
            if character == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
            cursor = trimmed.index(after: cursor)
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }
}

// MARK: - 行内样式

enum MarkdownInline {
    static func attributed(_ source: String, theme: ThemeTokens, size: CGFloat) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        var attributed = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)

        for run in attributed.runs {
            guard let intent = run.inlinePresentationIntent else { continue }
            if intent.contains(.code) {
                attributed[run.range].font = .system(size: max(size - 1, 8), design: .monospaced)
                attributed[run.range].foregroundColor = theme.accent
            }
        }
        return attributed
    }
}

// MARK: - Markdown 视图

struct MarkdownView: View {
    let text: String
    let theme: ThemeTokens
    var fontSize: CGFloat = 11.5

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(MarkdownParser.parse(text).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(MarkdownInline.attributed(text, theme: theme, size: headingSize(level)))
                .font(.system(size: headingSize(level), weight: .bold, design: theme.fontDesign))
                .foregroundStyle(theme.primaryText)
                .textSelection(.enabled)
                .padding(.top, level == 1 ? 2 : 1)

        case .paragraph(let text):
            Text(MarkdownInline.attributed(text, theme: theme, size: fontSize))
                .font(.system(size: fontSize, design: theme.fontDesign))
                .foregroundStyle(theme.primaryText)
                .lineSpacing(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .code(let language, let content):
            CodeBlockView(language: language, content: content, theme: theme)

        case .bullets(let items):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle()
                            .fill(theme.secondaryText.opacity(0.7))
                            .frame(width: 3.5, height: 3.5)
                            .padding(.top, fontSize * 0.42)
                        Text(MarkdownInline.attributed(item, theme: theme, size: fontSize))
                            .font(.system(size: fontSize, design: theme.fontDesign))
                            .foregroundStyle(theme.primaryText)
                            .lineSpacing(2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

        case .ordered(let items):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(index + 1).")
                            .font(.system(size: fontSize - 0.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.tertiaryText)
                            .frame(minWidth: 14, alignment: .trailing)
                        Text(MarkdownInline.attributed(item, theme: theme, size: fontSize))
                            .font(.system(size: fontSize, design: theme.fontDesign))
                            .foregroundStyle(theme.primaryText)
                            .lineSpacing(2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

        case .quote(let content):
            Text(MarkdownInline.attributed(content, theme: theme, size: fontSize))
                .font(.system(size: fontSize, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .lineSpacing(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 10)
                .padding(.vertical, 1)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                        .fill(theme.accent.opacity(0.55))
                        .frame(width: 2.5)
                        .padding(.vertical, 1)
                }

        case .rule:
            Rectangle()
                .fill(theme.divider)
                .frame(height: 0.5)
                .padding(.vertical, 2)

        case .table(let header, let rows, let alignments):
            MarkdownTableView(
                header: header,
                rows: rows,
                alignments: alignments,
                theme: theme,
                fontSize: fontSize
            )
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return fontSize + 3.5
        case 2: return fontSize + 2
        case 3: return fontSize + 1
        default: return fontSize + 0.5
        }
    }
}

// MARK: - 代码块

private struct CodeBlockView: View {
    let language: String
    let content: String
    let theme: ThemeTokens

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.tertiaryText)
                Spacer(minLength: 0)
                Button(action: copy) {
                    HStack(spacing: 3) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(copied ? "已复制" : "复制")
                            .font(.system(size: 8.5, weight: .medium))
                    }
                    .foregroundStyle(copied ? theme.accent : theme.secondaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(theme.chipBackground.opacity(copied ? 1 : 0.6)))
                }
                .buttonStyle(.plain)
                .help("复制代码")
            }
            .padding(.horizontal, 9)
            .padding(.top, 6)
            .padding(.bottom, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(content)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(theme.primaryText)
                    .textSelection(.enabled)
                    .padding(.horizontal, 9)
                    .padding(.bottom, 7)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.kind == .custom ? theme.fieldFill : AnyShapeStyle(theme.chipBackground.opacity(0.55)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.cardBorder, lineWidth: 0.5)
        )
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(content, forType: .string)
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation(.easeOut(duration: 0.2)) { copied = false }
        }
    }
}

// MARK: - 表格

/// 把表格块渲染成对齐的 Grid（不使用等宽字符拼竖线，避免原始 | 文本）。
private struct MarkdownTableView: View {
    let header: [String]
    let rows: [[String]]
    let alignments: [MarkdownTableAlignment]
    let theme: ThemeTokens
    let fontSize: CGFloat

    private var cellSize: CGFloat { max(fontSize - 0.5, 8) }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
            GridRow {
                ForEach(header.indices, id: \.self) { column in
                    headerCell(column)
                }
            }
            ForEach(rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(header.indices, id: \.self) { column in
                        bodyCell(row: row, column: column)
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.fieldFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.cardBorder, lineWidth: 0.5)
        )
    }

    private func headerCell(_ column: Int) -> some View {
        Text(MarkdownInline.attributed(cellText(header, column), theme: theme, size: cellSize))
            .font(.system(size: cellSize, weight: .semibold, design: theme.fontDesign))
            .foregroundStyle(theme.primaryText)
            .multilineTextAlignment(textAlignment(column))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: frameAlignment(column))
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(theme.divider)
                    .frame(height: 0.5)
            }
    }

    private func bodyCell(row: Int, column: Int) -> some View {
        let line = rows.indices.contains(row) ? rows[row] : []
        return Text(MarkdownInline.attributed(cellText(line, column), theme: theme, size: cellSize))
            .font(.system(size: cellSize, design: theme.fontDesign))
            .foregroundStyle(theme.secondaryText)
            .multilineTextAlignment(textAlignment(column))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: frameAlignment(column))
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) {
                if row < rows.count - 1 {
                    Rectangle()
                        .fill(theme.divider.opacity(0.55))
                        .frame(height: 0.5)
                }
            }
    }

    private func cellText(_ cells: [String], _ column: Int) -> String {
        guard cells.indices.contains(column) else { return "" }
        return cells[column]
    }

    private func alignment(_ column: Int) -> MarkdownTableAlignment {
        guard alignments.indices.contains(column) else { return .none }
        return alignments[column]
    }

    private func textAlignment(_ column: Int) -> TextAlignment {
        switch alignment(column) {
        case .center: return .center
        case .right: return .trailing
        case .left, .none: return .leading
        }
    }

    private func frameAlignment(_ column: Int) -> Alignment {
        switch alignment(column) {
        case .center: return .center
        case .right: return .trailing
        case .left, .none: return .leading
        }
    }
}
