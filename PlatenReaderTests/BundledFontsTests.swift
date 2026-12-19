import XCTest

/// Tests of the open fonts that come with the app (Shared/BundledFonts.swift)
/// and of the text sizes (ReaderSettings.fontSizes).
final class BundledFontsTests: XCTestCase {
    /// The repository's web shell, where the font files are.
    private let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("PlatenReader/Web/fonts", isDirectory: true)

    func testEveryFontFileIsInTheShell() {
        for face in BundledFonts.families.flatMap(\.faces) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: fonts.appendingPathComponent(face.file).path), face.file)
        }
    }

    /// Each font's licence goes with its files (the SIL Open Font License
    /// asks for it).
    func testEachFontHasItsLicenceBesideIt() {
        for name in ["AtkinsonHyperlegible", "AtkinsonHyperlegibleNext", "OpenDyslexic"] {
            let licence = fonts.appendingPathComponent("OFL-\(name).txt")
            let text = (try? String(contentsOf: licence, encoding: .utf8)) ?? ""
            XCTAssertTrue(text.contains("SIL OPEN FONT LICENSE Version 1.1"), name)
        }
    }

    func testTheFontsAreInTheFontMenus() {
        for name in BundledFonts.names {
            XCTAssertTrue(ReaderSettings.curatedFonts.contains(name), name)
        }
        XCTAssertEqual(ReaderSettings.curatedFonts.first, "", "Publisher Default stays first")
    }

    func testFontFaceRulesOnlyForAFontThatComesWithTheApp() {
        let css = BundledFonts.fontFaceCSS(for: "OpenDyslexic")
        XCTAssertEqual(css.components(separatedBy: "@font-face").count - 1, 4)
        XCTAssertTrue(css.contains("url(\"platen://reader/app/fonts/OpenDyslexic-BoldItalic.woff2\")"))
        XCTAssertTrue(css.contains("font-family: \"OpenDyslexic\""))
        XCTAssertFalse(css.contains("http"), "never from the network")
        // A variable font covers every weight with one file.
        XCTAssertTrue(BundledFonts.fontFaceCSS(for: "Atkinson Hyperlegible Next").contains("font-weight: 200 800"))
        XCTAssertEqual(BundledFonts.fontFaceCSS(for: "Georgia"), "")
        XCTAssertEqual(BundledFonts.fontFaceCSS(for: ""), "")
    }

    func testThePageIsSentTheRulesWithTheSettings() {
        let web = WebSettings(flow: .paginated, pageLayout: .one, animated: false, fontSize: 18, lineHeight: 1.5,
                              lineWidth: .medium, fontFamily: "Atkinson Hyperlegible", hyphenate: true, theme: .light)
        let faces = web.payload["fontFaces"] as? String ?? ""
        XCTAssertTrue(faces.contains("AtkinsonHyperlegible-Regular.woff2"))
    }

    /// Larger sizes were added for big iPads and the largest accessibility
    /// sizes. A reader's size is kept as its place in the list, so the
    /// first twelve must not move.
    func testTextSizesGoOnToSixtyWithoutMovingTheOldSteps() {
        let sizes = ReaderSettings.fontSizes
        XCTAssertEqual(Array(sizes.prefix(12)), [12, 13, 14, 15, 16, 17, 18, 20, 22, 24, 27, 30])
        XCTAssertEqual(sizes.last, 60)
        XCTAssertEqual(sizes, sizes.sorted())
        XCTAssertEqual(Set(sizes).count, sizes.count)
    }
}
