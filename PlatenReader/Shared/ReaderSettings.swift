import Combine
import Foundation

// Shared by the Mac and iOS apps. Platform colour and appearance helpers live
// in ReaderSettings+AppKit.swift (Mac) and ReaderSettings+UIKit.swift (iOS).

/// Paginated (pages turn left and right) or continuous vertical scroll.
enum ReadingFlow: String, CaseIterable, Identifiable {
    case paginated, scrolled
    var id: String { rawValue }
    var label: String {
        switch self {
        case .paginated: return String(localized: "Paginated")
        case .scrolled: return String(localized: "Scroll")
        }
    }
}

/// How many pages to show side by side in paginated mode.
enum PageLayout: String {
    case one, two
}

/// The one Layout choice the reader sees: one page, two pages (side by side
/// when the window is wide enough) or continuous scroll. It is stored as two
/// parts: paginated or scroll (remembered per book) and one or two pages
/// (a global setting). The order matches the shortcuts ⌘1, ⌘2 and ⌘3.
enum ReadingLayout: String, CaseIterable, Identifiable {
    case onePage, twoPages, scroll
    var id: String { rawValue }

    init(flow: ReadingFlow, pages: PageLayout) {
        self = flow == .scrolled ? .scroll : pages == .one ? .onePage : .twoPages
    }

    var flow: ReadingFlow { self == .scroll ? .scrolled : .paginated }
    var pages: PageLayout? {
        switch self {
        case .onePage: return .one
        case .twoPages: return .two
        case .scroll: return nil
        }
    }

    var label: String {
        switch self {
        case .onePage: return String(localized: "One Page")
        case .twoPages: return String(localized: "Two Pages")
        case .scroll: return String(localized: "Scroll")
        }
    }

    /// The symbol for this layout (the same as the overlay's Layout button).
    var symbol: String {
        switch self {
        case .onePage: return "doc.plaintext"
        case .twoPages: return "book"
        case .scroll: return "scroll"
        }
    }

    var shortcut: String {
        switch self {
        case .onePage: return "1"
        case .twoPages: return "2"
        case .scroll: return "3"
        }
    }
}

enum LineWidth: String, CaseIterable, Identifiable {
    case narrow, medium, wide
    var id: String { rawValue }
    var label: String {
        switch self {
        case .narrow: return String(localized: "Narrow")
        case .medium: return String(localized: "Medium")
        case .wide: return String(localized: "Wide")
        }
    }
}

/// The three reading themes (see spec, "Themes").
enum Theme: String, CaseIterable, Identifiable {
    /// Black is Dark with a true black background, for OLED screens.
    case light, sepia, dark, black
    var id: String { rawValue }

    var label: String {
        switch self {
        case .light: return String(localized: "Light")
        case .sepia: return String(localized: "Sepia")
        case .dark: return String(localized: "Dark")
        case .black: return String(localized: "Black")
        }
    }

    var background: String {
        switch self {
        case .light: return "#ffffff"
        case .sepia: return "#f5ecd7"
        case .dark: return "#1e1e20" // near-black, not pure black
        case .black: return "#000000"
        }
    }

    var foreground: String {
        switch self {
        case .light: return "#1c1c1e"
        case .sepia: return "#5b4636"
        case .dark: return "#d4d4d4"
        case .black: return "#c8c8c8" // a little dimmer: white on black glares
        }
    }

    var link: String {
        switch self {
        // Links are read as text, so on light pages they are a dark honey
        // in the family of the app's orange (5:1 on white), not the bright
        // orange itself; sepia keeps its own warm brown; on dark pages the
        // app's orange reads well (8:1).
        case .light: return "#9e6213"
        case .sepia: return "#8a4b1f"
        case .dark, .black: return "#ff9f0a"
        }
    }

    var isDark: Bool { self == .dark || self == .black }
}

/// How a page turn (click, key or wheel) is animated. Trackpad swipes always
/// slide: the page follows the fingers.
enum PageTurnStyle: String, CaseIterable, Identifiable {
    case curl, slide, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .curl: return String(localized: "Page Curl")
        case .slide: return String(localized: "Slide")
        case .none: return String(localized: "None")
        }
    }
}

/// The one Appearance setting: follow the system (Light by day, Dark by
/// night), or always use one theme.
enum AppearanceChoice: String, CaseIterable, Identifiable {
    case automatic, light, sepia, dark, black
    var id: String { rawValue }
    var label: String {
        switch self {
        case .automatic: return String(localized: "Automatic")
        case .light: return String(localized: "Light")
        case .sepia: return String(localized: "Sepia")
        case .dark: return String(localized: "Dark")
        case .black: return String(localized: "Black")
        }
    }
}

/// Global reader settings (the spec allows no per-book settings beyond
/// position and bookmarks). Stored in UserDefaults; every open window observes
/// this object and re-styles itself when anything changes.
final class ReaderSettings: ObservableObject {
    static let shared = ReaderSettings()

    /// The text sizes, in steps. Up to 30 for a laptop or a phone, then on
    /// to 60 for a large iPad read at arm's length, and for readers who use
    /// the largest accessibility text sizes (iOS starts from their Dynamic
    /// Type size, which reaches about 53; a reader asked, 19 Dec 2026).
    /// The settings keep a step's place in this list, so new steps only ever
    /// go at the end.
    static let fontSizes: [Double] = [12, 13, 14, 15, 16, 17, 18, 20, 22, 24, 27, 30,
                                      33, 36, 40, 44, 48, 54, 60]

    /// The size text starts at until the reader picks one. 18 suits a Retina
    /// laptop (the Mac has no system text-size setting to follow); the iOS
    /// app sets it from Dynamic Type at launch, before `shared` is first used.
    static var preferredDefaultFontSize: Double = 18

    /// The step nearest the preferred default size.
    static var defaultFontSizeIndex: Int {
        fontSizes.indices.min { abs(fontSizes[$0] - preferredDefaultFontSize) < abs(fontSizes[$1] - preferredDefaultFontSize) } ?? 6
    }
    /// 0 means "publisher default".
    static let lineHeights: [Double] = [0, 1.2, 1.35, 1.5, 1.65, 1.8, 2.0]
    /// "" means "publisher default". The curated list: the system's fonts,
    /// then the open fonts that come with the app for readers who find them
    /// easier (`BundledFonts`). Any installed font can also be typed in
    /// Settings later.
    static let curatedFonts = ["", "Iowan Old Style", "Georgia", "Palatino", "Charter", "New York",
                               "Baskerville", "Avenir Next", "Helvetica Neue"] + BundledFonts.names

    private let defaults = AppDefaults.store

    @Published var defaultFlow: ReadingFlow { didSet { save("defaultFlow", defaultFlow.rawValue) } }
    @Published var pageLayout: PageLayout { didSet { save("pageLayout", pageLayout.rawValue) } }
    @Published var pageTurnStyle: PageTurnStyle { didSet { save("pageTurnStyle", pageTurnStyle.rawValue) } }
    @Published var appearance: AppearanceChoice { didSet { save("appearance", appearance.rawValue) } }
    @Published var fontSizeIndex: Int { didSet { save("fontSizeIndex", fontSizeIndex) } }
    @Published var lineHeight: Double { didSet { save("lineHeight", lineHeight) } }
    @Published var lineWidth: LineWidth { didSet { save("lineWidth", lineWidth.rawValue) } }
    @Published var fontFamily: String { didSet { save("fontFamily", fontFamily) } }
    @Published var hyphenate: Bool { didSet { save("hyphenate", hyphenate) } }
    /// Justified text (lines flush at both sides), where the book asks for
    /// it; off: ragged right. On a phone's narrow column justification
    /// leaves wide gaps between words even with hyphenation, so phones
    /// start ragged right (`justifyByDefault`, set by the iOS app).
    @Published var justify: Bool { didSet { save("justify", justify) } }
    /// Whether text is justified until the reader chooses: true, except on
    /// an iPhone (the iOS app sets it at launch, before the settings load).
    static var justifyByDefault = true
    /// The soft glow of a PDF's own colours around its pages (iOS). Off:
    /// the theme's plain colour.
    @Published var ambientLight: Bool { didSet { save("ambientLight", ambientLight) } }
    /// PDFs drawn with their colours inverted (white pages dark).
    @Published var invertPDF: Bool { didSet { save("invertPDF", invertPDF) } }
    /// Optional "N pages left in chapter" in the location line (paginated).
    @Published var showPagesLeftInChapter: Bool { didSet { save("showPagesLeftInChapter", showPagesLeftInChapter) } }
    /// Optional "12 min left in chapter" in the location line: a rough time
    /// to read the rest of the chapter (`ReadingTime`), or to hear it while
    /// it is read aloud. Books that flow; not PDFs.
    @Published var showTimeLeftInChapter: Bool { didSet { save("showTimeLeftInChapter", showTimeLeftInChapter) } }

    private init() {
        func string(_ key: String) -> String? { AppDefaults.store.string(forKey: key) }
        func bool(_ key: String, _ fallback: Bool) -> Bool {
            AppDefaults.store.object(forKey: key) == nil ? fallback : AppDefaults.store.bool(forKey: key)
        }
        defaultFlow = string("defaultFlow").flatMap(ReadingFlow.init) ?? .paginated
        pageLayout = string("pageLayout").flatMap(PageLayout.init) ?? .two
        // Older versions had an on/off switch; off becomes None.
        pageTurnStyle = string("pageTurnStyle").flatMap(PageTurnStyle.init)
            ?? (bool("animatePageTurns", true) ? .curl : .none)
        appearance = string("appearance").flatMap(AppearanceChoice.init) ?? .automatic
        let index = AppDefaults.store.object(forKey: "fontSizeIndex") as? Int ?? Self.defaultFontSizeIndex
        fontSizeIndex = min(max(index, 0), Self.fontSizes.count - 1)
        // 1.5 until the reader chooses: most books leave line spacing to
        // the reader's app, and "normal" (about 1.2) is tight for reading on
        // a screen. A choice, Publisher Default (0) included, is kept.
        lineHeight = AppDefaults.store.object(forKey: "lineHeight") == nil ? 1.5 : AppDefaults.store.double(forKey: "lineHeight")
        lineWidth = string("lineWidth").flatMap(LineWidth.init) ?? .medium
        fontFamily = string("fontFamily") ?? ""
        hyphenate = bool("hyphenate", true)
        justify = bool("justify", Self.justifyByDefault)
        ambientLight = bool("ambientLight", true)
        invertPDF = bool("invertPDF", false)
        showPagesLeftInChapter = bool("showPagesLeftInChapter", false)
        showTimeLeftInChapter = bool("showTimeLeftInChapter", false)
    }

    /// Set while the text size follows the default (see
    /// `followDefaultFontSize`), so that is not saved as the reader's choice.
    private var followingDefault = false

    private func save(_ key: String, _ value: Any) {
        guard !followingDefault else { return }
        defaults.set(value, forKey: key)
    }

    /// Whether the reader has chosen a text size. Until they do, it follows
    /// the default (on iOS, the system's Dynamic Type size).
    var hasChosenFontSize: Bool { defaults.object(forKey: "fontSizeIndex") != nil }

    /// Moves the text size to the current default, if the reader has not
    /// chosen one (iOS calls this when the Dynamic Type size changes).
    func followDefaultFontSize() {
        guard !hasChosenFontSize, fontSizeIndex != Self.defaultFontSizeIndex else { return }
        followingDefault = true
        fontSizeIndex = Self.defaultFontSizeIndex
        followingDefault = false
    }

    var fontSize: Double { Self.fontSizes[fontSizeIndex] }

    /// The layout new books open in (Settings > General).
    var defaultLayout: ReadingLayout {
        get { ReadingLayout(flow: defaultFlow, pages: pageLayout) }
        set {
            defaultFlow = newValue.flow
            if let pages = newValue.pages { pageLayout = pages }
        }
    }

    /// The theme to use when the system is in Light (false) or Dark (true)
    /// mode. Each platform asks its own way (see the +AppKit and +UIKit files).
    func theme(systemIsDark: Bool) -> Theme {
        switch appearance {
        case .automatic:
            return systemIsDark ? .dark : .light
        case .light: return .light
        case .sepia: return .sepia
        case .dark: return .dark
        case .black: return .black
        }
    }

    func biggerText() { fontSizeIndex = min(fontSizeIndex + 1, Self.fontSizes.count - 1) }
    func smallerText() { fontSizeIndex = max(fontSizeIndex - 1, 0) }
    /// ⌘0: back to the default size, which then follows the system again.
    func defaultTextSize() {
        fontSizeIndex = Self.defaultFontSizeIndex
        defaults.removeObject(forKey: "fontSizeIndex")
    }

    /// The settings for reader.js (see `WebSettings` in ReaderBridge.swift).
    func webSettings(theme: Theme, flow: ReadingFlow) -> WebSettings {
        WebSettings(flow: flow, pageLayout: pageLayout, animated: pageTurnStyle == .slide,
                    fontSize: fontSize, lineHeight: lineHeight, lineWidth: lineWidth,
                    fontFamily: fontFamily, hyphenate: hyphenate, justify: justify, theme: theme)
    }
}
