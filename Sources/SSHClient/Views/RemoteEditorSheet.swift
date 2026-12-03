import AppKit
import SwiftUI

struct RemoteEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let remotePath: String
    @State var content: String
    let onSave: (String) -> Void

    @State private var initialContent: String
    @State private var fontSize: CGFloat = 13
    @State private var showFindBar = false
    @State private var findQuery = ""
    @State private var savedBanner = false

    init(remotePath: String, initialContent: String, onSave: @escaping (String) -> Void) {
        self.remotePath = remotePath
        self._content = State(initialValue: initialContent)
        self._initialContent = State(initialValue: initialContent)
        self.onSave = onSave
    }

    private var hasUnsavedChanges: Bool {
        content != initialContent
    }

    private var detectedLanguage: CodeLanguage {
        CodeLanguage.detect(from: remotePath)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(Color.accentColor)
                Text(remotePath)
                    .font(.system(.headline, design: .monospaced))
                    .lineLimit(1)
                if hasUnsavedChanges {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 8, height: 8)
                        .help("Unsaved changes")
                }
                Text(detectedLanguage.displayName)
                    .font(.caption2.bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15))
                    .clipShape(Capsule())

                Spacer()

                if savedBanner {
                    Text("Saved")
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                }

                Button { showFindBar.toggle() } label: {
                    Image(systemName: "magnifyingglass")
                }
                .keyboardShortcut("f", modifiers: .command)
                .help("Find (Cmd+F)")

                Stepper("", value: $fontSize, in: 10...24, step: 1)
                    .labelsHidden()
                Text("\(Int(fontSize))pt")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Button("Close") { dismiss() }
                Button("Save") {
                    onSave(content)
                    initialContent = content
                    SoundFeedbackService.play(.success)
                    savedBanner = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        savedBanner = false
                    }
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
            }
            .padding(12)
            .background(.bar)

            if showFindBar {
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search in file…", text: $findQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 280)
                    let matches = countMatches()
                    Text("\(matches) match\(matches == 1 ? "" : "es")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button { showFindBar = false; findQuery = "" } label: {
                        Image(systemName: "xmark")
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.bar)
            }

            Divider()

            SyntaxCodeEditorView(
                text: $content,
                language: detectedLanguage,
                fontSize: fontSize,
                highlightQuery: findQuery
            )
        }
        .frame(minWidth: 780, minHeight: 540)
    }

    private func countMatches() -> Int {
        guard !findQuery.isEmpty else { return 0 }
        let lower = content.lowercased()
        let needle = findQuery.lowercased()
        var count = 0
        var searchStart = lower.startIndex
        while let r = lower.range(of: needle, range: searchStart..<lower.endIndex) {
            count += 1
            searchStart = r.upperBound
        }
        return count
    }
}

// MARK: - Language Detection & Highlighting

enum CodeLanguage {
    case shell, python, javascript, json, yaml, ini, cLike, sql, markup, plain

    var displayName: String {
        switch self {
        case .shell: return "Shell"
        case .python: return "Python"
        case .javascript: return "JS/TS"
        case .json: return "JSON"
        case .yaml: return "YAML"
        case .ini: return "Config"
        case .cLike: return "Code"
        case .sql: return "SQL"
        case .markup: return "HTML/XML"
        case .plain: return "Plain Text"
        }
    }

    static func detect(from path: String) -> CodeLanguage {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (path as NSString).pathExtension.lowercased()
        if name == "dockerfile" || name == "makefile" || ext == "sh" || ext == "zsh" || ext == "bash" {
            return .shell
        }
        switch ext {
        case "py": return .python
        case "js", "jsx", "ts", "tsx", "mjs": return .javascript
        case "json", "jsonl": return .json
        case "yaml", "yml": return .yaml
        case "ini", "toml", "conf", "cfg", "env", "service": return .ini
        case "swift", "go", "rs", "c", "cpp", "h", "hpp", "java", "kt": return .cLike
        case "sql": return .sql
        case "html", "htm", "xml", "svg", "css": return .markup
        default: return .plain
        }
    }
}

// MARK: - NSTextView Syntax Editor + Line Number Gutter

struct SyntaxCodeEditorView: NSViewRepresentable {
    @Binding var text: String
    let language: CodeLanguage
    let fontSize: CGFloat
    let highlightQuery: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.backgroundColor = NSColor(hex: "#161922") ?? .textBackgroundColor
        textView.insertionPointColor = .white
        textView.delegate = context.coordinator
        textView.string = text

        scrollView.documentView = textView

        let ruler = LineNumberRulerView(textView: textView)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        context.coordinator.textView = textView
        context.coordinator.ruler = ruler
        context.coordinator.applyHighlighting(language: language, fontSize: fontSize, searchQuery: highlightQuery)

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        if textView.string != text {
            let sel = textView.selectedRange()
            textView.string = text
            if sel.location <= textView.string.utf16.count {
                textView.setSelectedRange(sel)
            }
        }
        context.coordinator.applyHighlighting(language: language, fontSize: fontSize, searchQuery: highlightQuery)
        context.coordinator.ruler?.needsDisplay = true
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SyntaxCodeEditorView
        weak var textView: NSTextView?
        weak var ruler: LineNumberRulerView?
        private var isUpdating = false

        init(_ parent: SyntaxCodeEditorView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let tv = textView else { return }
            parent.text = tv.string
            applyHighlighting(language: parent.language, fontSize: parent.fontSize, searchQuery: parent.highlightQuery)
            ruler?.needsDisplay = true
        }

        func applyHighlighting(language: CodeLanguage, fontSize: CGFloat, searchQuery: String) {
            guard let tv = textView, let storage = tv.textStorage else { return }
            isUpdating = true
            defer { isUpdating = false }

            let fullRange = NSRange(location: 0, length: storage.length)
            let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            let baseColor = NSColor(hex: "#E5EAF5") ?? .textColor

            storage.beginEditing()
            storage.setAttributes([
                .font: font,
                .foregroundColor: baseColor,
                .backgroundColor: NSColor.clear,
            ], range: fullRange)

            let rules = Self.rules(for: language)
            let str = storage.string
            for (pattern, color, options) in rules {
                guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { continue }
                regex.enumerateMatches(in: str, range: fullRange) { match, _, _ in
                    if let r = match?.range {
                        storage.addAttribute(.foregroundColor, value: color, range: r)
                    }
                }
            }

            if !searchQuery.isEmpty,
               let qRegex = try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: searchQuery), options: [.caseInsensitive]) {
                let matchBg = NSColor.systemYellow.withAlphaComponent(0.38)
                qRegex.enumerateMatches(in: str, range: fullRange) { match, _, _ in
                    if let r = match?.range {
                        storage.addAttribute(.backgroundColor, value: matchBg, range: r)
                    }
                }
            }
            storage.endEditing()
        }

        private static func rules(for language: CodeLanguage) -> [(String, NSColor, NSRegularExpression.Options)] {
            let kwColor = NSColor(hex: "#C792EA") ?? .systemPurple
            let strColor = NSColor(hex: "#A6E3A1") ?? .systemGreen
            let numColor = NSColor(hex: "#F78C6C") ?? .systemOrange
            let cmtColor = NSColor(hex: "#67728A") ?? .systemGray
            let keyColor = NSColor(hex: "#7AA2F7") ?? .systemBlue

            var list: [(String, NSColor, NSRegularExpression.Options)] = [
                ("\\b\\d+(\\.\\d+)?\\b", numColor, []),
                ("\"(?:\\\\.|[^\"\\\\])*\"", strColor, []),
                ("'(?:\\\\.|[^'\\\\])*'", strColor, []),
            ]

            switch language {
            case .json:
                list.append(("\"(?:\\\\.|[^\"\\\\])*\"(?=\\s*:)", keyColor, []))
                list.append(("\\b(true|false|null)\\b", kwColor, []))
            case .yaml:
                list.append(("^[A-Za-z0-9_.-]+(?=\\s*:)", keyColor, [.anchorsMatchLines]))
                list.append(("\\b(true|false|null|yes|no)\\b", kwColor, []))
                list.append(("#.*$", cmtColor, [.anchorsMatchLines]))
            case .ini:
                list.append(("^\\[.*\\]$", kwColor, [.anchorsMatchLines]))
                list.append(("^[A-Za-z0-9_.-]+(?=\\s*=)", keyColor, [.anchorsMatchLines]))
                list.append(("[#;].*$", cmtColor, [.anchorsMatchLines]))
            case .shell, .python:
                let kws = language == .python
                    ? "\\b(def|class|import|from|as|if|elif|else|for|while|return|try|except|with|yield|async|await|True|False|None|in|not|and|or)\\b"
                    : "\\b(if|then|else|elif|fi|for|do|done|case|esac|while|function|export|local|return|exit|echo|sudo|true|false)\\b"
                list.append((kws, kwColor, []))
                list.append(("#.*$", cmtColor, [.anchorsMatchLines]))
            case .javascript, .cLike:
                let kws = "\\b(func|fn|def|class|struct|enum|protocol|interface|import|export|from|const|let|var|if|else|switch|case|for|while|return|async|await|try|catch|throw|public|private|static|true|false|nil|null)\\b"
                list.append((kws, kwColor, []))
                list.append(("//.*$", cmtColor, [.anchorsMatchLines]))
                list.append(("/\\*[\\s\\S]*?\\*/", cmtColor, []))
            case .sql:
                list.append(("\\b(SELECT|FROM|WHERE|INSERT|INTO|VALUES|UPDATE|SET|DELETE|JOIN|LEFT|RIGHT|INNER|ON|GROUP|BY|ORDER|LIMIT|CREATE|TABLE|DROP|ALTER|AS|AND|OR|NOT|NULL)\\b", kwColor, [.caseInsensitive]))
                list.append(("--.*$", cmtColor, [.anchorsMatchLines]))
            case .markup:
                list.append(("</?[A-Za-z0-9_-]+|>", keyColor, []))
                list.append(("<!--([\\s\\S]*?)-->", cmtColor, []))
            case .plain:
                break
            }
            return list
        }
    }
}

final class LineNumberRulerView: NSRulerView {
    weak var textView: NSTextView?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.ruleThickness = 44
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        let bg = NSColor(hex: "#12151C") ?? .windowBackgroundColor
        bg.setFill()
        rect.fill()

        let visibleRect = scrollView?.contentView.bounds ?? rect
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        let text = textView.string as NSString
        var lineNumber = 1
        var idx = 0
        while idx < charRange.location {
            let lineRange = text.lineRange(for: NSRange(location: idx, length: 0))
            idx = NSMaxRange(lineRange)
            lineNumber += 1
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        var pos = charRange.location
        while pos <= NSMaxRange(charRange) {
            let lineRange = text.lineRange(for: NSRange(location: min(pos, text.length), length: 0))
            let gRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: lineRange.location, length: 0), actualCharacterRange: nil)
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: gRange.location, effectiveRange: nil, withoutAdditionalLayout: true)
            let y = lineRect.minY + textView.textContainerInset.height - visibleRect.minY
            let label = "\(lineNumber)" as NSString
            label.draw(at: NSPoint(x: ruleThickness - label.size(withAttributes: attrs).width - 8, y: y + 1), withAttributes: attrs)

            if NSMaxRange(lineRange) == pos { break }
            pos = NSMaxRange(lineRange)
            lineNumber += 1
        }
    }
}
