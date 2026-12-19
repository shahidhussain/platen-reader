import CoreText
import Foundation

/// The open fonts that come with the app, for readers who find them easier to
/// read (a reader asked for them, 19 Dec 2026): Atkinson Hyperlegible and
/// Atkinson Hyperlegible Next, made by the Braille Institute for low-vision
/// readers, and OpenDyslexic. All three are under the SIL Open Font License
/// 1.1 (`Licenses/components.json`, THIRD_PARTY_LICENSES.md).
///
/// The files are in `PlatenReader/Web/fonts/`, exactly as their projects
/// publish them (OpenDyslexic's name is reserved, so the files must not be
/// changed). They reach the book's pages through the shell's own address
/// (`platen://reader/app/fonts/…`, served by `ReaderSchemeHandler`), never
/// the network: `@font-face` rules for the chosen font go to the page with
/// the settings (`WebSettings.payload`). The web view draws in a process of
/// its own, so registering the fonts with the system here would not reach
/// it; that registration is only so Settings' preview can show them.
enum BundledFonts {
    /// One file of a family: a weight (or a range of weights, for a
    /// variable font) and a style, as CSS describes them.
    struct Face: Equatable {
        let file: String
        let weight: String
        let style: String
    }

    struct Family: Equatable {
        /// The family name inside the font files, which is also the name
        /// shown in the font menus and kept in the settings.
        let name: String
        let faces: [Face]
    }

    static let families: [Family] = [
        Family(name: "Atkinson Hyperlegible", faces: [
            Face(file: "AtkinsonHyperlegible-Regular.woff2", weight: "400", style: "normal"),
            Face(file: "AtkinsonHyperlegible-Italic.woff2", weight: "400", style: "italic"),
            Face(file: "AtkinsonHyperlegible-Bold.woff2", weight: "700", style: "normal"),
            Face(file: "AtkinsonHyperlegible-BoldItalic.woff2", weight: "700", style: "italic"),
        ]),
        // One variable font for every weight, upright and italic.
        Family(name: "Atkinson Hyperlegible Next", faces: [
            Face(file: "AtkinsonHyperlegibleNext-Variable.woff2", weight: "200 800", style: "normal"),
            Face(file: "AtkinsonHyperlegibleNext-Italic-Variable.woff2", weight: "200 800", style: "italic"),
        ]),
        Family(name: "OpenDyslexic", faces: [
            Face(file: "OpenDyslexic-Regular.woff2", weight: "400", style: "normal"),
            Face(file: "OpenDyslexic-Italic.woff2", weight: "400", style: "italic"),
            Face(file: "OpenDyslexic-Bold.woff2", weight: "700", style: "normal"),
            Face(file: "OpenDyslexic-BoldItalic.woff2", weight: "700", style: "italic"),
        ]),
    ]

    /// The families' names, in the order the font menus list them.
    static var names: [String] { families.map(\.name) }

    /// Where the shell serves the fonts from.
    static let baseURL = "platen://reader/app/fonts/"

    /// The `@font-face` rules for `family`, if it is one of these (else
    /// empty: a system font needs none).
    static func fontFaceCSS(for family: String) -> String {
        guard let found = families.first(where: { $0.name == family }) else { return "" }
        return found.faces.map { face in
            """
            @font-face { font-family: "\(found.name)"; src: url("\(baseURL)\(face.file)") format("woff2"); \
            font-weight: \(face.weight); font-style: \(face.style); font-display: block; }
            """
        }.joined(separator: "\n")
    }

    /// Makes the fonts known to this app's own drawing (Settings' preview of
    /// the text), once, at launch. Nothing is installed on the system.
    static func registerForPreviews() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Web/fonts", isDirectory: true) else { return }
        let urls = families.flatMap(\.faces).map { folder.appendingPathComponent($0.file) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true) { errors, _ in
            for error in errors as? [CFError] ?? [] {
                log.error("bundled fonts: \(CFErrorCopyDescription(error) as String, privacy: .public)")
            }
            return true
        }
    }
}
