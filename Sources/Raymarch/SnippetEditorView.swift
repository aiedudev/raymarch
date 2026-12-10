import AppKit
import RaymarchCore

/// Two-column Raycast-style snippet editor hosted inside `LauncherPanel`.
/// Left: multi-line snippet template. Right: Name, Keyword, Tags, and live rendered preview.
@MainActor
final class SnippetEditorView: FlippedView, NSTextViewDelegate, NSTextFieldDelegate {
    private let existingID: String?
    private let lookup: (String) -> String?
    private let onSave: (Snippet) -> Void
    private let onCancel: () -> Void

    private let headerTitle = NSTextField(labelWithString: "")
    private let headerHint = NSTextField(labelWithString: "Esc Back   ⌘↩ Save")
    private let headerDivider = NSView()

    private let snippetLabel = NSTextField(labelWithString: "Snippet")
    private let textContainer = NSView()
    private let textScroll = NSScrollView()
    let textView = NSTextView()
    private let placeholderHint = NSTextField(wrappingLabelWithString:
        "Placeholders: {date format=\"yyyy-MM-dd\"}, {date offset=\"+1d\"}, {time}, {clipboard}, {uuid}, {cursor}")

    private let nameLabel = NSTextField(labelWithString: "Name")
    private let nameBox = NSView()
    let nameField = NSTextField()

    private let keywordLabel = NSTextField(labelWithString: "Keyword")
    private let keywordBox = NSView()
    let keywordField = NSTextField()

    private let tagsLabel = NSTextField(labelWithString: "Tags")
    private let tagsBox = NSView()
    let tagsField = NSTextField()

    private let previewLabel = NSTextField(labelWithString: "Live Preview")
    private let previewBox = NSView()
    private let previewText = NSTextField(wrappingLabelWithString: "")

    private let errorLabel = NSTextField(labelWithString: "")

    init(
        snippet: Snippet?,
        isNew: Bool = false,
        appearance a: Config.Appearance,
        font: NSFont,
        lookup: @escaping (String) -> String?,
        onSave: @escaping (Snippet) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existingID = isNew ? nil : snippet?.id
        self.lookup = lookup
        self.onSave = onSave
        self.onCancel = onCancel
        super.init(frame: .zero)
        setup(snippet: snippet, isNew: isNew, appearance: a, font: font)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func focusInitialField() {
        window?.makeFirstResponder(textView)
    }

    private func setup(snippet: Snippet?, isNew: Bool, appearance a: Config.Appearance, font: NSFont) {
        let fg = NSColor(a.foreground)
        let dim = NSColor(a.dimmed)
        let accent = NSColor(a.accent)
        let border = NSColor(a.border)
        let fieldBg = NSColor(a.selection).withAlphaComponent(0.32)
        let bodyFont = NSFont(descriptor: font.fontDescriptor, size: max(12, a.fontSize * 0.85)) ?? font
        let labelFont = NSFont(descriptor: font.fontDescriptor, size: max(11, a.fontSize * 0.75)) ?? font
        let smallFont = NSFont(descriptor: font.fontDescriptor, size: max(10, a.fontSize * 0.68)) ?? font

        headerTitle.stringValue = (isNew || snippet == nil) ? "Create Snippet" : "Edit Snippet"
        headerTitle.font = NSFont(descriptor: font.fontDescriptor, size: max(13, a.fontSize * 0.92)) ?? font
        headerTitle.textColor = fg

        headerHint.font = smallFont
        headerHint.textColor = dim
        headerHint.alignment = .right

        headerDivider.wantsLayer = true
        headerDivider.layer?.backgroundColor = border.cgColor

        for lbl in [snippetLabel, nameLabel, keywordLabel, tagsLabel, previewLabel] {
            lbl.font = labelFont
            lbl.textColor = dim
        }

        for box in [textContainer, nameBox, keywordBox, tagsBox, previewBox] {
            box.wantsLayer = true
            box.layer?.backgroundColor = fieldBg.cgColor
            box.layer?.borderColor = border.cgColor
            box.layer?.borderWidth = 1
            box.layer?.cornerRadius = min(8, a.cornerRadius)
        }

        // Multi-line snippet editor
        textView.font = bodyFont
        textView.textColor = fg
        textView.insertionPointColor = fg
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        if #available(macOS 14.0, *) { textView.inlinePredictionType = .no }
        if #available(macOS 15.0, *) { textView.writingToolsBehavior = .none }
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.string = snippet?.text ?? ""
        textView.delegate = self

        textScroll.documentView = textView
        textScroll.drawsBackground = false
        textScroll.hasVerticalScroller = true
        textScroll.autohidesScrollers = true
        textScroll.borderType = .noBorder
        textContainer.addSubview(textScroll)

        placeholderHint.font = smallFont
        placeholderHint.textColor = dim

        // Right-column single-line inputs
        configureField(nameField, value: snippet?.name ?? "", placeholder: "Blog Frontmatter", font: bodyFont, fg: fg, dim: dim)
        configureField(keywordField, value: snippet?.keyword ?? "", placeholder: ":fm or :dt:", font: bodyFont, fg: fg, dim: dim)
        configureField(tagsField, value: snippet?.tags.joined(separator: ", ") ?? "", placeholder: "work, dates (comma-separated)", font: bodyFont, fg: fg, dim: dim)
        nameBox.addSubview(nameField)
        keywordBox.addSubview(keywordField)
        tagsBox.addSubview(tagsField)

        previewText.font = smallFont
        previewText.textColor = fg
        previewText.lineBreakMode = .byWordWrapping
        previewText.maximumNumberOfLines = 4
        previewBox.addSubview(previewText)

        errorLabel.font = smallFont
        errorLabel.textColor = accent
        errorLabel.stringValue = ""

        [headerTitle, headerHint, headerDivider,
         snippetLabel, textContainer, placeholderHint,
         nameLabel, nameBox, keywordLabel, keywordBox,
         tagsLabel, tagsBox, previewLabel, previewBox, errorLabel].forEach(addSubview)

        updatePreview()
    }

    private func configureField(_ f: NSTextField, value: String, placeholder: String, font: NSFont, fg: NSColor, dim: NSColor) {
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.usesSingleLineMode = true
        f.cell?.wraps = false
        f.cell?.isScrollable = true
        f.font = font
        f.textColor = fg
        f.stringValue = value
        f.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: dim.withAlphaComponent(0.75), .font: font]
        )
        f.delegate = self
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 16
        let headerH: CGFloat = 38
        let w = bounds.width, h = bounds.height

        headerTitle.frame = NSRect(x: pad, y: 10, width: w * 0.5, height: 20)
        headerHint.frame = NSRect(x: w * 0.5, y: 12, width: w * 0.5 - pad, height: 18)
        headerDivider.frame = NSRect(x: 0, y: headerH, width: w, height: 1)

        let bodyTop = headerH + 14
        let bodyBottom = h - pad
        let gap: CGFloat = 16
        let leftW = ((w - pad * 2 - gap) * 0.56).rounded()
        let rightX = pad + leftW + gap
        let rightW = w - rightX - pad

        // Left column: Snippet editor + hint
        snippetLabel.frame = NSRect(x: pad, y: bodyTop, width: leftW, height: 16)
        let hintH: CGFloat = 32
        let editorY = bodyTop + 22
        let editorH = max(80, bodyBottom - editorY - hintH - 8)
        textContainer.frame = NSRect(x: pad, y: editorY, width: leftW, height: editorH)
        textScroll.frame = textContainer.bounds
        textView.frame = NSRect(x: 0, y: 0, width: textScroll.contentSize.width, height: max(textView.frame.height, editorH))
        textView.minSize = NSSize(width: 0, height: editorH)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.textContainer?.containerSize = NSSize(width: max(10, textScroll.contentSize.width - 12), height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        placeholderHint.frame = NSRect(x: pad, y: editorY + editorH + 6, width: leftW, height: hintH)

        // Right column: Name, Keyword, Tags, Preview
        let fieldH: CGFloat = 32
        var y = bodyTop
        nameLabel.frame = NSRect(x: rightX, y: y, width: rightW, height: 16); y += 20
        nameBox.frame = NSRect(x: rightX, y: y, width: rightW, height: fieldH)
        nameField.frame = NSRect(x: 10, y: 6, width: rightW - 20, height: fieldH - 12); y += fieldH + 12

        keywordLabel.frame = NSRect(x: rightX, y: y, width: rightW, height: 16); y += 20
        keywordBox.frame = NSRect(x: rightX, y: y, width: rightW, height: fieldH)
        keywordField.frame = NSRect(x: 10, y: 6, width: rightW - 20, height: fieldH - 12); y += fieldH + 12

        tagsLabel.frame = NSRect(x: rightX, y: y, width: rightW, height: 16); y += 20
        tagsBox.frame = NSRect(x: rightX, y: y, width: rightW, height: fieldH)
        tagsField.frame = NSRect(x: 10, y: 6, width: rightW - 20, height: fieldH - 12); y += fieldH + 12

        previewLabel.frame = NSRect(x: rightX, y: y, width: rightW, height: 16); y += 20
        let errH: CGFloat = 18
        let prevH = max(48, bodyBottom - y - errH - 4)
        previewBox.frame = NSRect(x: rightX, y: y, width: rightW, height: prevH)
        previewText.frame = NSRect(x: 10, y: 8, width: rightW - 20, height: max(16, prevH - 16))
        errorLabel.frame = NSRect(x: rightX, y: bodyBottom - errH, width: rightW, height: errH)
    }

    func textDidChange(_ notification: Notification) {
        errorLabel.stringValue = ""
        updatePreview()
    }

    func controlTextDidChange(_ obj: Notification) {
        errorLabel.stringValue = ""
    }

    private func updatePreview() {
        let template = textView.string
        guard !template.isEmpty else {
            previewText.stringValue = "Type a snippet on the left to preview…"
            return
        }
        let clip = SnippetExpander.safeClipboardString()
        let expanded = SnippetRenderer.render(template, clipboard: { clip }, lookup: lookup)
        previewText.stringValue = expanded.text
    }

    /// Handles keyboard navigation (`Tab` / `⇧Tab`), `⌘↩` Save, and `Esc` Cancel.
    func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let code = event.keyCode

        // Esc -> cancel
        if code == 53 && mods.isEmpty {
            onCancel()
            return true
        }
        // Cmd+Return -> save
        if (code == 36 || code == 76) && mods == .command {
            attemptSave()
            return true
        }
        // Tab / Shift+Tab -> cycle fields (Option+Tab still inserts a tab into the snippet body)
        if code == 48 && (mods.isEmpty || mods == .shift) {
            cycleFocus(backward: mods == .shift)
            return true
        }
        return false
    }

    private func cycleFocus(backward: Bool) {
        let order: [NSView] = [textView, nameField, keywordField, tagsField]
        let current = window?.firstResponder as? NSView
        let idx = order.firstIndex { v in
            v === current || (v as? NSTextField)?.currentEditor() === current
        } ?? 0
        let next = (idx + (backward ? order.count - 1 : 1)) % order.count
        window?.makeFirstResponder(order[next])
    }

    private func attemptSave() {
        let body = textView.string
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyword = keywordField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let tags = tagsField.stringValue
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorLabel.stringValue = "Snippet text cannot be empty."
            window?.makeFirstResponder(textView)
            return
        }
        let collapsed = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let finalName = name.isEmpty ? (keyword.isEmpty ? String(collapsed.prefix(32)) : keyword) : name
        let snippet = Snippet(id: existingID ?? UUID().uuidString, name: finalName, keyword: keyword, tags: tags, text: body)
        onSave(snippet)
    }
}
