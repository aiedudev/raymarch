/// clipboard:typewrite: the clipboard as key presses, for fields that refuse a paste.
public enum Typewrite {
    public enum Stroke: Equatable, Sendable {
        /// Typed as text, whatever the keyboard layout.
        case text(String)
        /// A key by its virtual key code: Return (36) or Tab (48).
        case key(UInt16)
    }

    /// One stroke per character. A line break is Return and a tab is Tab. Line breaks at the end
    /// are left out, so a copied line does not submit the form it is typed into.
    public static func strokes(_ text: String) -> [Stroke] {
        var chars = Array(text)
        while let last = chars.last, last.isNewline { chars.removeLast() }
        return chars.map { $0.isNewline ? .key(36) : $0 == "\t" ? .key(48) : .text(String($0)) }
    }
}
