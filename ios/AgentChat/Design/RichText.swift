import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Текст ответа с поддержкой markdown: код, списки, цитаты,
//  таблицы и заголовки. Разбиваем на блоки вручную, чтобы
//  контролировать отступы и оформление кода.
// ─────────────────────────────────────────────────────────────

struct RichText: View {
    let text: String
    var isError: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(Block.parse(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .foregroundStyle(isError ? Theme.rose : Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case .paragraph(let raw):
            inline(raw)
                .font(.system(size: 16))
                .lineSpacing(3)

        case .heading(let raw):
            inline(raw)
                .font(.system(size: 17, weight: .semibold))
                .padding(.top, 2)

        case .bullet(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.accent.opacity(0.9))
                        inline(item).font(.system(size: 15.5))
                    }
                    .padding(.leading, 2)
                }
            }

        case .ordered(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).")
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .frame(minWidth: 16, alignment: .trailing)
                            .foregroundStyle(Theme.accent.opacity(0.9))
                        inline(item).font(.system(size: 15.5))
                    }
                    .padding(.leading, 2)
                }
            }

        case .quote(let raw):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.accent.opacity(0.55))
                    .frame(width: 3)
                inline(raw)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textDim)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .code(let language, let code):
            CodeBlock(language: language, code: code)

        case .table(let head, let rows):
            TableBlock(head: head, rows: rows)
        }
    }

    private func inline(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

// ── Блок кода ───────────────────────────────────────────────
struct CodeBlock: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textMute)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_400_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? "готово" : "копировать",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(copied ? Theme.mint : Theme.textMute)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 6)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Color(hex: 0xCFDCEF))
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 11)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(hex: 0x080B11))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.stroke, lineWidth: 1)
                )
        )
    }
}

// ── Таблица ─────────────────────────────────────────────────
struct TableBlock: View {
    let head: [String]
    let rows: [[String]]

    var body: some View {
        VStack(spacing: 0) {
            row(head, isHead: true)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                Divider().overlay(Theme.stroke)
                row(r, isHead: false)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.bgSoft)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.stroke, lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func row(_ cells: [String], isHead: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                Text(cell)
                    .font(.system(size: 12.5, weight: isHead ? .semibold : .regular))
                    .foregroundStyle(isHead ? Theme.text : Theme.textDim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
        }
        .background(isHead ? Theme.panelHigh.opacity(0.6) : .clear)
    }
}

// ── Разбор на блоки ─────────────────────────────────────────
enum Block {
    case paragraph(String)
    case heading(String)
    case bullet([String])
    case ordered([String])
    case quote(String)
    case code(String, String)
    case table([String], [[String]])

    static func parse(_ input: String) -> [Block] {
        var blocks: [Block] = []
        let lines = input.components(separatedBy: "\n")
        var i = 0

        func flushParagraph(_ buffer: inout [String]) {
            guard !buffer.isEmpty else { return }
            blocks.append(.paragraph(buffer.joined(separator: " ")))
            buffer.removeAll()
        }

        var paragraph: [String] = []

        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)

            // блок кода
            if line.hasPrefix("```") {
                flushParagraph(&paragraph)
                let language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count,
                      !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i])
                    i += 1
                }
                i += 1
                blocks.append(.code(language, code.joined(separator: "\n")))
                continue
            }

            if line.isEmpty {
                flushParagraph(&paragraph)
                i += 1
                continue
            }

            // заголовок
            if line.hasPrefix("#") {
                flushParagraph(&paragraph)
                let trimmed = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                blocks.append(.heading(trimmed))
                i += 1
                continue
            }

            // таблица
            if line.hasPrefix("|"),
               i + 1 < lines.count,
               lines[i + 1].replacingOccurrences(of: " ", with: "").allSatisfy({ "-|:".contains($0) }) {
                flushParagraph(&paragraph)
                let head = cells(line)
                i += 2
                var rows: [[String]] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(cells(lines[i]))
                    i += 1
                }
                blocks.append(.table(head, rows))
                continue
            }

            // цитата
            if line.hasPrefix(">") {
                flushParagraph(&paragraph)
                var quoted: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quoted.append(lines[i].trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.quote(quoted.joined(separator: " ")))
                continue
            }

            // списки
            if line.hasPrefix("- ") || line.hasPrefix("• ") || line.hasPrefix("* ") {
                flushParagraph(&paragraph)
                var items: [String] = []
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    guard l.hasPrefix("- ") || l.hasPrefix("• ") || l.hasPrefix("* ") else { break }
                    items.append(String(l.dropFirst(2)))
                    i += 1
                }
                blocks.append(.bullet(items))
                continue
            }

            if let first = line.first, first.isNumber, line.contains(". ") {
                let parts = line.split(separator: ".", maxSplits: 1)
                if parts.count == 2, Int(parts[0]) != nil {
                    flushParagraph(&paragraph)
                    var items: [String] = []
                    while i < lines.count {
                        let l = lines[i].trimmingCharacters(in: .whitespaces)
                        guard let f = l.first, f.isNumber else { break }
                        let p = l.split(separator: ".", maxSplits: 1)
                        guard p.count == 2 else { break }
                        items.append(p[1].trimmingCharacters(in: .whitespaces))
                        i += 1
                    }
                    blocks.append(.ordered(items))
                    continue
                }
            }

            paragraph.append(line)
            i += 1
        }
        flushParagraph(&paragraph)
        return blocks
    }

    private static func cells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
