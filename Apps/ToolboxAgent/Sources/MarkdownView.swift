import AppKit
import SwiftUI

// MARK: - Markdown 解析

enum MarkdownBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(language: String, content: String)
    case bullets([String])
    case ordered([String])
    case quote(String)
    case rule
}

enum MarkdownParser {
    static func parse(_ text: String) -> [MarkdownBlock] {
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
