import Foundation
import PlatenCore

/// Everything the overlay and sidebar show for one book, published so the
/// SwiftUI views update themselves. The view controller writes it in response
/// to messages from reader.js.
final class ReaderState: ObservableObject {
    struct TOCItem: Identifiable, Equatable {
        let id: Int
        let label: String
        let href: String
        let depth: Int
    }

    struct SearchHit: Identifiable, Equatable {
        let id: Int
        let cfi: String
        let pre: String
        let match: String
        let post: String
    }

    struct SearchGroup: Identifiable, Equatable {
        let id: Int
        let label: String
        var hits: [SearchHit]
    }

    /// What is selected in the book, for Copy with Citation and searching.
    struct Selection: Equatable {
        var text: String
        var chapter: String
        var page: String?
    }

    enum SidebarTab: String, CaseIterable, Identifiable {
        case contents, bookmarks, highlights, search
        var id: String { rawValue }
        var label: String {
            switch self {
            case .contents: return String(localized: "Contents")
            case .bookmarks: return String(localized: "Bookmarks")
            case .highlights: return String(localized: "Highlights")
            case .search: return String(localized: "Search")
            }
        }
    }

    // Book
    /// While the book opens, how far it has got (the loading bar); nil once
    /// the first page is on screen, or the book could not be opened.
    @Published var opening: OpeningStage? = .reading
    /// What to call the book while it opens, before its own title is read:
    /// its title from Recent Books if it has been opened before, else its
    /// file name (set by the reader as it starts).
    @Published var openingTitle = ""
    @Published var title = ""
    @Published var author = ""
    /// The book's own language (`dc:language`), if it gives one; read
    /// aloud chooses its voice from it.
    @Published var language: String?
    /// Read aloud: what it is doing (the speaker button follows it).
    @Published var readAloud: ReadAloudPhase = .off
    /// The sleep timer chosen from the speaker's menu while reading aloud
    /// (nil: none). `ReadAloudStarter` acts on it; it goes when it has
    /// paused the reading, or when reading stops.
    @Published var sleepTimer: ReadAloudSleepTimer?
    /// Counts the times read aloud ended without a sentence to speak (a
    /// scanned PDF, pictures only), so the reader is told why it stopped
    /// (`ReadAloudStarter`).
    @Published var readAloudFoundNoText = 0
    /// Counts the pages with no words that read aloud has stayed on a
    /// moment before moving on (a picture, a blank page), so the reader is
    /// told why the voice stopped (`ReadAloudStarter`).
    @Published var readAloudPassedPageWithoutWords = 0
    @Published var isFixedLayout = false
    /// A PDF (shown by PDFKit) rather than a book: the text controls (font,
    /// size, spacing, line width) do not apply.
    @Published var isPDF = false
    /// PDFs: "p. 12 of 300", shown in the location line instead of a
    /// percentage (a PDF's pages are fixed, so its page numbers are stable).
    @Published var locationDetail: String?
    @Published var isRightToLeft = false
    @Published var flow: ReadingFlow = .paginated

    // Location
    @Published var chapter = ""
    @Published var chapterHref: String?
    @Published var fraction: Double = 0
    @Published var pagesLeftInChapter: Int?
    /// How much text is left in the chapter, from the top of the page
    /// (characters); nil for PDFs and fixed-layout books.
    @Published var charactersLeftInChapter: Int?
    /// A newer place in this book read on another device, to offer ("Continue
    /// from iPhone at 62%?"; PositionSync). Each app asks while it is set,
    /// and the page stays where it is until the reader answers.
    @Published var positionOffer: CloudPosition?
    /// Where each section starts, as a fraction of the book (slider ticks).
    @Published var sectionFractions: [Double] = []
    /// Chapter title for each section (slider label while dragging).
    @Published var sectionLabels: [String] = []

    // Contents and bookmarks
    @Published var toc: [TOCItem] = []
    @Published var bookmarks: [BookRecord.Bookmark] = []
    /// The book's highlights and notes, in reading order.
    @Published var highlights: [BookRecord.Highlight] = []
    /// Whether this reader has highlights at all (books that flow; not
    /// fixed-layout books, whose pages foliate-js cannot mark, nor PDFs).
    @Published var canHighlight = false
    @Published var isPageBookmarked = false
    /// The page's background colour ("#rrggbb", from the theme), for the
    /// band behind the controls (`PageBand`), so no text shows behind them.
    @Published var pageColour = "#ffffff"
    /// The bands behind the top and bottom controls (iOS), worked out from
    /// what lies behind each (`GlowBand.backing`): its colour, from what is
    /// behind (as the ambient glow takes its colours), nil until first
    /// measured (the page's colour); and how opaque, from 0 (none: the
    /// controls read clearly as they are) through part of a band to 1
    /// (solid), as little as the controls need to read.
    @Published var topBandColour: String?
    @Published var bottomBandColour: String?
    @Published var topBandOpacity = 1.0
    @Published var bottomBandOpacity = 1.0

    // Jumps: "Back to p. 87" after a jump, until the reader moves on.
    @Published var backLabel: String?

    // Sidebar and search
    @Published var sidebarVisible = false
    @Published var sidebarTab: SidebarTab = .contents
    @Published var searchQuery = ""
    /// The search whose results are being shown (results of older searches
    /// are dropped). Not published: nothing displays it.
    var activeSearchQuery = ""
    @Published var searchGroups: [SearchGroup] = []
    @Published var searchRunning = false
    @Published var searchProgress: Double = 0
    @Published var searchDoneQuery: String?
    @Published var currentHitID: Int?
    /// Bumped to ask the search field to take keyboard focus.
    @Published var searchFocusRequest = 0

    @Published var selection: Selection?

    /// A footnote pop-up is open in the page (Esc closes it first).
    @Published var noteOpen = false

    /// True while a popover from the overlay (Aa) is open, so the overlay
    /// does not hide underneath it.
    @Published var overlayPopoverOpen = false

    /// A PDF in Two Pages, held in landscape, whose pages are already
    /// spreads (each clearly wider than tall), so they show one at a time.
    @Published var pagesAreSpreads = false

    /// How many pages are side by side on screen right now.
    @Published var columnsOnScreen = 1

    /// False on iPhone, where books always show one page (spec, "Layout");
    /// Two Pages is then not offered at all.
    var allowsTwoPages = true

    /// The layouts the reader can choose here.
    var availableLayouts: [ReadingLayout] {
        ReadingLayout.allCases.filter { $0 != .twoPages || allowsTwoPages }
    }

    /// The layout in use, as the Layout picker shows it.
    var currentLayout: ReadingLayout {
        ReadingLayout(flow: flow, pages: allowsTwoPages ? ReaderSettings.shared.pageLayout : .one)
    }

    /// Two Pages is chosen but the window is too narrow, so one page shows.
    var twoPagesTooNarrow: Bool {
        allowsTwoPages && flow == .paginated && !isFixedLayout
            && ReaderSettings.shared.pageLayout == .two && columnsOnScreen < 2
    }

    var allHits: [SearchHit] { searchGroups.flatMap(\.hits) }

    /// "Chapter 4 · 37%", optionally with the pages and the time left in
    /// the chapter ("5 pages left in chapter · 12 min", or "12 min left in
    /// chapter" alone). The time is to read it to oneself, or to hear it at
    /// `aloudAt` (the read-aloud speed) while it is being read aloud.
    func locationLine(showPagesLeft: Bool, showTimeLeft: Bool = false, aloudAt speed: Double = 1) -> String {
        var parts: [String] = []
        if !chapter.isEmpty { parts.append(chapter) }
        parts.append(locationDetail ?? fraction.formatted(.percent.precision(.fractionLength(0))))
        var saidChapter = false
        if showPagesLeft, let left = pagesLeftInChapter, flow == .paginated {
            parts.append(left == 0
                ? String(localized: "last page in chapter")
                : String(localized: "\(left) pages left in chapter"))
            saidChapter = true
        }
        if showTimeLeft, let characters = charactersLeftInChapter {
            let minutes = ReadingTime.minutes(characters: characters, language: language,
                                              aloudAt: readAloud == .off ? nil : speed)
            let time = ReadingTime.text(minutes: minutes)
            // After the pages left, "in chapter" has been said already.
            parts.append(saidChapter ? time : String(localized: "\(time) left in chapter"))
        }
        return parts.joined(separator: " · ")
    }

    /// The chapter at a fraction of the book, for the slider while dragging.
    func chapter(atFraction f: Double) -> String? {
        guard !sectionLabels.isEmpty, !sectionFractions.isEmpty else { return nil }
        // sectionFractions has one more entry than sections (it ends at 1).
        var index = 0
        for (i, start) in sectionFractions.enumerated() where start <= f { index = i }
        index = min(index, sectionLabels.count - 1)
        let label = sectionLabels[index]
        return label.isEmpty ? nil : label
    }
}
