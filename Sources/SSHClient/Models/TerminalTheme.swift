import AppKit
import SwiftTerm
import SwiftUI

struct TerminalTheme: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let isDark: Bool
    let backgroundHex: String
    let foregroundHex: String
    let cursorHex: String
    let selectionHex: String
    /// 16 ANSI colors: 0..7 normal, 8..15 bright
    let ansiHex: [String]

    var backgroundColor: NSColor { NSColor(hex: backgroundHex) ?? .black }
    var foregroundColor: NSColor { NSColor(hex: foregroundHex) ?? .white }
    var cursorColor: NSColor { NSColor(hex: cursorHex) ?? .white }
    var selectionColor: NSColor { NSColor(hex: selectionHex) ?? .selectedTextBackgroundColor }

    var swiftUIBackground: SwiftUI.Color { SwiftUI.Color(nsColor: backgroundColor) }
    var swiftUIForeground: SwiftUI.Color { SwiftUI.Color(nsColor: foregroundColor) }

    var swiftTermPalette: [SwiftTerm.Color] {
        ansiHex.compactMap { SwiftTerm.Color(hex: $0) }
    }

    static func byId(_ id: String?) -> TerminalTheme {
        if let id, let match = builtInThemes.first(where: { $0.id == id }) {
            return match
        }
        return builtInThemes[0]
    }

    static let builtInThemes: [TerminalTheme] = [
        TerminalTheme(
            id: "sshterm-dark",
            name: "SSH Term Dark",
            isDark: true,
            backgroundHex: "#12151C",
            foregroundHex: "#E5EAF5",
            cursorHex: "#62A8FF",
            selectionHex: "#2B4368",
            ansiHex: [
                "#1E222B", "#FF6B6B", "#5AD89B", "#FFD166", "#62A8FF", "#C792EA", "#56D8E8", "#D0D7E5",
                "#545E72", "#FF8E8E", "#80E8B5", "#FFE08C", "#8EC0FF", "#D9B3F4", "#82E6F2", "#FFFFFF"
            ]
        ),
        TerminalTheme(
            id: "dracula",
            name: "Dracula",
            isDark: true,
            backgroundHex: "#282A36",
            foregroundHex: "#F8F8F2",
            cursorHex: "#FF79C6",
            selectionHex: "#44475A",
            ansiHex: [
                "#21222C", "#FF5555", "#50FA7B", "#F1FA8C", "#BD93F9", "#FF79C6", "#8BE9FD", "#F8F8F2",
                "#6272A4", "#FF6E6E", "#69FF94", "#FFFFA5", "#D6ACFF", "#FF92DF", "#A4FFFF", "#FFFFFF"
            ]
        ),
        TerminalTheme(
            id: "tokyo-night",
            name: "Tokyo Night",
            isDark: true,
            backgroundHex: "#1A1B26",
            foregroundHex: "#C0CAF5",
            cursorHex: "#7AA2F7",
            selectionHex: "#33467C",
            ansiHex: [
                "#15161E", "#F7768E", "#9ECE6A", "#E0AF68", "#7AA2F7", "#BB9AF7", "#7DCFFF", "#A9B1D6",
                "#414868", "#F7768E", "#9ECE6A", "#E0AF68", "#7AA2F7", "#BB9AF7", "#7DCFFF", "#C0CAF5"
            ]
        ),
        TerminalTheme(
            id: "catppuccin-mocha",
            name: "Catppuccin Mocha",
            isDark: true,
            backgroundHex: "#1E1E2E",
            foregroundHex: "#CDD6F4",
            cursorHex: "#F5E0DC",
            selectionHex: "#45475A",
            ansiHex: [
                "#45475A", "#F38BA8", "#A6E3A1", "#F9E2AF", "#89B4FA", "#F5C2E7", "#94E2D5", "#BAC2DE",
                "#585B70", "#F38BA8", "#A6E3A1", "#F9E2AF", "#89B4FA", "#F5C2E7", "#94E2D5", "#A6ADC8"
            ]
        ),
        TerminalTheme(
            id: "one-dark",
            name: "One Dark",
            isDark: true,
            backgroundHex: "#282C34",
            foregroundHex: "#ABB2BF",
            cursorHex: "#528BFF",
            selectionHex: "#3E4451",
            ansiHex: [
                "#282C34", "#E06C75", "#98C379", "#E5C07B", "#61AFEF", "#C678DD", "#56B6C2", "#ABB2BF",
                "#5C6370", "#E06C75", "#98C379", "#E5C07B", "#61AFEF", "#C678DD", "#56B6C2", "#FFFFFF"
            ]
        ),
        TerminalTheme(
            id: "nord",
            name: "Nord",
            isDark: true,
            backgroundHex: "#2E3440",
            foregroundHex: "#D8DEE9",
            cursorHex: "#88C0D0",
            selectionHex: "#434C5E",
            ansiHex: [
                "#3B4252", "#BF616A", "#A3BE8C", "#EBCB8B", "#81A1C1", "#B48EAD", "#88C0D0", "#E5E9F0",
                "#4C566A", "#BF616A", "#A3BE8C", "#EBCB8B", "#81A1C1", "#B48EAD", "#8FBCBB", "#ECEFF4"
            ]
        ),
        TerminalTheme(
            id: "solarized-dark",
            name: "Solarized Dark",
            isDark: true,
            backgroundHex: "#002B36",
            foregroundHex: "#839496",
            cursorHex: "#93A1A1",
            selectionHex: "#073642",
            ansiHex: [
                "#073642", "#DC322F", "#859900", "#B58900", "#268BD2", "#D33682", "#2AA198", "#EEE8D5",
                "#002B36", "#CB4B16", "#586E75", "#657B83", "#839496", "#6C71C4", "#93A1A1", "#FDF6E3"
            ]
        ),
        TerminalTheme(
            id: "solarized-light",
            name: "Solarized Light",
            isDark: false,
            backgroundHex: "#FDF6E3",
            foregroundHex: "#586E75",
            cursorHex: "#586E75",
            selectionHex: "#EEE8D5",
            ansiHex: [
                "#073642", "#DC322F", "#859900", "#B58900", "#268BD2", "#D33682", "#2AA198", "#EEE8D5",
                "#002B36", "#CB4B16", "#586E75", "#657B83", "#839496", "#6C71C4", "#93A1A1", "#FDF6E3"
            ]
        ),
        TerminalTheme(
            id: "gruvbox-dark",
            name: "Gruvbox Dark",
            isDark: true,
            backgroundHex: "#282828",
            foregroundHex: "#EBDBB2",
            cursorHex: "#FE8019",
            selectionHex: "#504945",
            ansiHex: [
                "#282828", "#CC241D", "#98971A", "#D79921", "#458588", "#B16286", "#689D6A", "#A89984",
                "#928374", "#FB4934", "#B8BB26", "#FABD2F", "#83A598", "#D3869B", "#8EC07C", "#EBDBB2"
            ]
        ),
        TerminalTheme(
            id: "monokai-pro",
            name: "Monokai Pro",
            isDark: true,
            backgroundHex: "#2D2A2E",
            foregroundHex: "#FCFCFA",
            cursorHex: "#FFD866",
            selectionHex: "#5B595C",
            ansiHex: [
                "#403E41", "#FF6188", "#A9DC76", "#FFD866", "#FC9867", "#AB9DF2", "#78DCE8", "#FCFCFA",
                "#727072", "#FF6188", "#A9DC76", "#FFD866", "#FC9867", "#AB9DF2", "#78DCE8", "#FCFCFA"
            ]
        ),
        TerminalTheme(
            id: "github-light",
            name: "GitHub Light",
            isDark: false,
            backgroundHex: "#FFFFFF",
            foregroundHex: "#24292F",
            cursorHex: "#0969DA",
            selectionHex: "#DDF4FF",
            ansiHex: [
                "#24292F", "#CF222E", "#116329", "#4D2D00", "#0969DA", "#8250DF", "#1B7C83", "#6E7781",
                "#57606A", "#A40E26", "#1A7F37", "#633C01", "#218BFF", "#A475F9", "#3192AA", "#8C959F"
            ]
        ),
        TerminalTheme(
            id: "midnight-mesh",
            name: "Midnight Mesh",
            isDark: true,
            backgroundHex: "#0B0F1A",
            foregroundHex: "#E2E8F0",
            cursorHex: "#38BDF8",
            selectionHex: "#1E3A5F",
            ansiHex: [
                "#1E293B", "#F43F5E", "#10B981", "#F59E0B", "#38BDF8", "#A855F7", "#2DD4BF", "#CBD5E1",
                "#475569", "#FB7185", "#34D399", "#FBBF24", "#7DD3FC", "#C084FC", "#5EEAD4", "#F8FAFC"
            ]
        ),
    ]
}

// MARK: - Hex Color Helpers

private func parseHexRGB(_ hex: String) -> (UInt8, UInt8, UInt8)? {
    var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.hasPrefix("#") {
        cleaned.removeFirst()
    }
    guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
        return nil
    }
    let r = UInt8((value >> 16) & 0xFF)
    let g = UInt8((value >> 8) & 0xFF)
    let b = UInt8(value & 0xFF)
    return (r, g, b)
}

extension NSColor {
    convenience init?(hex: String, alpha: CGFloat = 1.0) {
        guard let (r, g, b) = parseHexRGB(hex) else { return nil }
        self.init(
            srgbRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: alpha
        )
    }

    func toHexString() -> String? {
        guard let rgb = usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(rgb.redComponent * 255.0))
        let g = Int(round(rgb.greenComponent * 255.0))
        let b = Int(round(rgb.blueComponent * 255.0))
        return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }
}

extension SwiftTerm.Color {
    convenience init?(hex: String) {
        guard let (r, g, b) = parseHexRGB(hex) else { return nil }
        self.init(red8: UInt16(r), green8: UInt16(g), blue8: UInt16(b))
    }
}
