import QuartzCore
import UIKit

/// Draws page turns natively, over a reader's live page view (the book
/// reader's web view, or the PDF reader's PDFView), for both readers.
///
/// Why natively: the web page can only animate in JavaScript, which WebKit
/// runs at most 60 times a second and alongside everything else the page is
/// doing, so slides stuttered on a 120 Hz iPhone. Core Animation moves views
/// on its own thread at the screen's full rate. Every turn works the same way:
/// 1. take a picture of the page on screen and lay it over the live page;
/// 2. turn the live page underneath instantly, hidden by the picture;
/// 3. move the picture away (slide), or curl it away (Page Curl), showing
///    the new page.
///
/// Swipes in the book reader follow the finger (see `beginSwipe`). The PDF
/// reader's portrait swipes are PDFKit's own (already native).
final class PageTurnAnimator {
    enum Style { case none, slide, curl }

    /// Takes a picture of the page as it is on screen now. `forCurl`: the
    /// picture will curl, so it carries everything behind the page too (its
    /// glow); a slide's picture is just the page, which slides over what
    /// stays behind it.
    typealias Snapshot = (_ forCurl: Bool, @escaping (UIImage?) -> Void) -> Void
    /// Turns the page underneath with no animation, then reports whether it
    /// moved (false at the start or end), once the new page is drawn.
    typealias TurnUnderneath = (PageTurn, @escaping (Bool) -> Void) -> Void

    private unowned let host: UIViewController
    private let pageView: UIView
    private let snapshot: Snapshot
    private let turnUnderneath: TurnUnderneath

    /// How long a tap's slide takes (spec: page turns in 150–200 ms).
    private static let slideDuration: TimeInterval = 0.2

    init(host: UIViewController, pageView: UIView, snapshot: @escaping Snapshot, turnUnderneath: @escaping TurnUnderneath) {
        self.host = host
        self.pageView = pageView
        self.snapshot = snapshot
        self.turnUnderneath = turnUnderneath
    }

    /// The part of the page view that curls, in its own coordinates (the
    /// PDF reader: just the page, not the background around it). Nil: the
    /// whole view.
    var curlRegion: (() -> CGRect?)?

    /// The colour of the back of the curling leaf. The system's own back is
    /// a see-through white, which flashes on a dark page: books use their
    /// theme's background, PDFs paper white. Nil: the reader's background.
    var curlBackColour: (() -> UIColor?)?

    /// Where the spine is, when two pages are shown side by side as a book
    /// (the PDF reader's spreads), in the page view's coordinates. The curl
    /// then turns one page about it, as in a book: going forward, the right
    /// page lifts and lays down on the left one (its back is the new left
    /// page); going back, the left page turns over to the right. Nil: one
    /// page, which curls away whole.
    var curlSpine: (() -> CGFloat?)?

    /// Called as a slide or a swipe moves the pages, with how far it has
    /// got (0: the old page, 1: the new one), inside the slide's animation
    /// when it animates, so what stays behind the pages (the ambient glow,
    /// `AmbientGlowView`) can fade from the old page's to the new one's in
    /// step with them: with a finger, as far as the finger has gone.
    var slideProgress: ((CGFloat) -> Void)?
    /// The slide is over: whether the new page stayed (false: put back).
    var slideEnded: ((_ turned: Bool) -> Void)?
    /// A slide has reported progress and not yet ended.
    private var sliding = false

    private func reportSlide(_ progress: CGFloat) {
        sliding = true
        slideProgress?(progress)
    }

    private func endSlide(turned: Bool) {
        guard sliding else { return }
        sliding = false
        slideEnded?(turned)
    }

    /// Called when a turn finds nowhere to go: the reader is at the start
    /// or end of the book. The reader says so (ReaderChrome.showNotice).
    var onEdge: ((PageTurn) -> Void)?

    /// Turns underneath, and reports the start or end of the book.
    private func turnOrReportEdge(_ request: PageTurn, _ done: @escaping (Bool) -> Void = { _ in }) {
        turnUnderneath(request) { [weak self] moved in
            if !moved { self?.onEdge?(request) }
            done(moved)
        }
    }

    /// True while a turn is being drawn or a finger is moving the page.
    var isBusy: Bool { cover != nil || pager != nil || swipe != nil }

    /// True while a page curl is being prepared or drawn (only the page
    /// curls: what is behind it stays, so the PDF reader fades its glow
    /// over `curlDuration` to land with it).
    var isCurling: Bool { pager != nil }
    /// About how long the system's page curl takes.
    static let curlDuration: TimeInterval = 0.5

    /// The picture of the old page, laid over the live page.
    private var cover: UIView?
    /// The system's page curl, while one runs.
    private var pager: UIPageViewController? {
        didSet { if pager != nil, oldValue == nil { curlBegan = CACurrentMediaTime() } }
    }
    /// When the curl on screen began (see `turn`).
    private var curlBegan: CFTimeInterval = 0
    /// True once `pager` has started its animated turn. UIKit turns
    /// autorotation off for the whole app while a page view controller
    /// animates, and back on only when the animation completes; a pager
    /// removed mid-turn never completes, which left the app stuck in one
    /// orientation until it was quit. So a started curl is never cut short:
    /// it is hidden and left to finish (`finishNow`).
    private var pagerAnimating = false
    /// Counts turns, so a late callback from an abandoned turn is ignored.
    private var generation = 0

    // MARK: - Taps, buttons and keys

    /// Turns a page in the given style. `leafMovesLeft`: the old page leaves
    /// towards the left (a forward turn in a left-to-right book).
    func turn(_ request: PageTurn, leafMovesLeft: Bool, style: Style) {
        // A turn asked for during a page curl is dropped: the curl plays
        // out, and only taps after it turn. (Cutting curls short to turn
        // at once, as slides do below, lost some quick taps anyway, at
        // random: UIKit ignores touches while a curl animates. One page per
        // curl is the same every time.) A curl still there well after it
        // should have ended is stuck, and is cleared as before rather than
        // blocking every turn.
        if isCurling, CACurrentMediaTime() - curlBegan < Self.curlDuration * 3 {
            log.info("page turn dropped during a curl")
            return
        }
        // A turn asked for while a slide is drawn (fast taps, a held arrow
        // key) skips the rest of that one and turns at once.
        if isBusy {
            finishNow()
            return turnOrReportEdge(request)
        }
        switch style {
        case .none: turnOrReportEdge(request)
        case .slide: slide(request, leafMovesLeft: leafMovesLeft)
        case .curl: curl(request, leafMovesLeft: leafMovesLeft)
        }
    }

    private func slide(_ request: PageTurn, leafMovesLeft: Bool) {
        generation += 1
        let turn = generation
        let width = pageView.bounds.width
        // Holds the place until the picture is ready, so a second tap in the
        // meantime turns instantly instead of starting another slide.
        let placeholder = UIView()
        cover = placeholder
        snapshot(false) { [weak self] image in
            guard let self, self.generation == turn else { return }
            guard let image else { self.cover = nil; return self.turnOrReportEdge(request) }
            let cover = self.addCover(image)
            // The picture is see-through around the text (the glow shows
            // through it), so the live page hides while it turns beneath.
            self.pageView.alpha = 0
            // Before turning: the new page's glow, made as it turns, is
            // then held back to fade in with the slide.
            self.reportSlide(0)
            self.turnOrReportEdge(request) { moved in
                guard self.generation == turn else { return }
                guard moved else {
                    self.pageView.alpha = 1
                    self.endSlide(turned: false)
                    return self.removeCover()
                }
                // The new page starts beside the old one, and both move
                // together, as paper on a table would.
                let offset = leafMovesLeft ? width : -width
                self.pageView.transform = CGAffineTransform(translationX: offset, y: 0)
                self.pageView.alpha = 1
                UIView.animate(withDuration: Self.slideDuration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    cover.transform = CGAffineTransform(translationX: -offset, y: 0)
                    self.pageView.transform = .identity
                    self.reportSlide(1)
                } completion: { _ in
                    guard self.generation == turn else { return }
                    self.endSlide(turned: true)
                    self.removeCover()
                }
            }
        }
    }

    private func curl(_ request: PageTurn, leafMovesLeft: Bool) {
        if let spine = curlSpine?() { return bookCurl(request, leafMovesLeft: leafMovesLeft, spine: spine) }
        generation += 1
        let turn = generation
        // Double-sided, so the back of the leaf is a page of our own (a
        // plain colour) rather than the system's see-through white.
        let pager = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                         options: [.spineLocation: UIPageViewController.SpineLocation.min.rawValue])
        pager.isDoubleSided = true
        // The pages either side of a picture are its back: a plain colour.
        let backs = CurlBacks(colour: curlBackColour?() ?? host.view.backgroundColor ?? .systemBackground)
        pager.dataSource = backs
        curlBacks = backs
        pager.view.isUserInteractionEnabled = false
        pager.view.backgroundColor = .clear
        // Only the region that curls (the whole view, or a PDF's page).
        let region = curlRegion?()?.intersection(pageView.bounds).nonEmpty ?? pageView.bounds
        pager.view.frame = region.offsetBy(dx: pageView.frame.minX, dy: pageView.frame.minY)
        self.pager = pager

        snapshot(true) { [weak self] full in
            guard let self, self.generation == turn else { return }
            guard let before = full.flatMap({ self.crop($0, to: region) }) else {
                self.pager = nil
                return self.turnOrReportEdge(request)
            }
            // Cover the live page with the page as it is now.
            pager.setViewControllers([self.picturePage(before)], direction: .forward, animated: false)
            self.host.addChild(pager)
            self.pageView.superview?.insertSubview(pager.view, aboveSubview: self.pageView)
            pager.didMove(toParent: self.host)

            // Only a page curls (a PDF's, `curlRegion`): the live page is
            // hidden while it turns underneath, so a larger next page is not
            // seen round the leaf before the curl begins (device testing,
            // 26 Nov 2026). Its picture lies under the leaf instead, the
            // parts past the old page fading in as the leaf turns.
            let pageOnly = self.curlRegion != nil
            if pageOnly { self.pageView.alpha = 0 }
            let showLive: () -> Void = { [weak self] in self?.pageView.alpha = 1 }

            // Turn underneath, then curl the old page away to show the new.
            self.turnOrReportEdge(request) { moved in
                guard self.generation == turn else { return showLive() }
                guard moved else { showLive(); return self.removePager() } // at the start or end
                self.snapshot(true) { full in
                    guard self.generation == turn, let full, let after = self.crop(full, to: region) else {
                        showLive()
                        return self.removePager()
                    }
                    let started = CACurrentMediaTime()
                    if pageOnly {
                        let picture = UIImageView(image: full)
                        picture.frame = self.pageView.frame
                        picture.alpha = 0
                        self.pageView.superview?.insertSubview(picture, belowSubview: pager.view)
                        self.curlUnderlay?.removeFromSuperview()
                        self.curlUnderlay = picture
                        UIView.animate(withDuration: Self.curlDuration, delay: 0, options: [.curveEaseInOut]) {
                            picture.alpha = 1
                        }
                    }
                    // A double-sided turn names both sides of the leaf
                    // that ends up on show: the new page, and its back.
                    let back = backs.back()
                    // A page-only curl: round a smaller new page, what is
                    // behind shows (not the page's colour).
                    let new = self.picturePage(after, clear: pageOnly)
                    self.pagerAnimating = true
                    pager.setViewControllers([new, back],
                                             direction: leafMovesLeft ? .forward : .reverse, animated: true) { _ in
                        log.info("page curl took \(Int((CACurrentMediaTime() - started) * 1000)) ms")
                        // The live page again, as the pictures go (unless a
                        // later turn has taken over, and sees to it).
                        if self.generation == turn {
                            showLive()
                            self.curlUnderlay?.removeFromSuperview()
                            self.curlUnderlay = nil
                        }
                        // Always this pager, even if a later turn has
                        // moved on: only now is its transition over. It is
                        // taken down on the next turn of the run loop: the
                        // page view controller turns autorotation back on
                        // after this block returns, which it skips if it has
                        // already been removed.
                        if self.pager === pager { self.pager = nil; self.pagerAnimating = false }
                        DispatchQueue.main.async { self.detach(pager) }
                    }
                }
            }
        }
    }

    /// A curl about the spine of two pages side by side (see `curlSpine`).
    /// UIPageViewController does this itself with its spine in the middle:
    /// it is given the left and right pages before the turn, then the left
    /// and right pages after it, and turns the one leaf between them.
    private func bookCurl(_ request: PageTurn, leafMovesLeft: Bool, spine: CGFloat) {
        generation += 1
        let turn = generation
        // On whole device pixels, inwards: PDFKit's page edges and spine are
        // fractional, and a leaf that started part-way into a pixel, or a
        // picture that took in the pixel beyond the page, drew a hairline of
        // the background down the fold and along the outer edges before the
        // curl began (reported 28 Nov 2026).
        let scale = pageView.window?.screen.scale ?? pageView.traitCollection.displayScale
        func snap(_ value: CGFloat, _ rule: FloatingPointRoundingRule) -> CGFloat {
            (value * scale).rounded(rule) / scale
        }
        let raw = curlRegion?()?.intersection(pageView.bounds).nonEmpty ?? pageView.bounds
        let minX = snap(raw.minX, .up), maxX = snap(raw.maxX, .down)
        let minY = snap(raw.minY, .up), maxY = snap(raw.maxY, .down)
        let region = CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
        let spine = snap(spine, .toNearestOrAwayFromZero)
        // Two halves of equal width either side of the spine. Pages that
        // differ by a pixel or two (a spread) are taken at the narrower, so
        // neither leaf takes in what is beyond its page; a narrower page
        // that differs by more has a little of the background beside it.
        let leftWidth = spine - region.minX, rightWidth = region.maxX - spine
        let half = abs(leftWidth - rightWidth) <= 2 / scale ? min(leftWidth, rightWidth) : max(leftWidth, rightWidth)
        let book = CGRect(x: spine - half, y: region.minY, width: half * 2, height: region.height)
        let left = CGRect(x: book.minX, y: book.minY, width: half, height: book.height)
        let right = CGRect(x: spine, y: book.minY, width: half, height: book.height)

        let pager = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                         options: [.spineLocation: UIPageViewController.SpineLocation.mid.rawValue])
        pager.isDoubleSided = true // required with the spine in the middle
        pager.view.isUserInteractionEnabled = false
        pager.view.backgroundColor = .clear
        pager.view.frame = book.offsetBy(dx: pageView.frame.minX, dy: pageView.frame.minY)
        self.pager = pager

        func halves(_ full: UIImage?) -> [UIViewController]? {
            guard let full, let l = crop(full, to: left), let r = crop(full, to: right) else { return nil }
            return [picturePage(l), picturePage(r)]
        }
        snapshot(true) { [weak self] full in
            guard let self, self.generation == turn else { return }
            guard let before = halves(full) else {
                self.pager = nil
                return self.turnOrReportEdge(request)
            }
            pager.setViewControllers(before, direction: .forward, animated: false)
            self.host.addChild(pager)
            self.pageView.superview?.insertSubview(pager.view, aboveSubview: self.pageView)
            pager.didMove(toParent: self.host)

            self.turnOrReportEdge(request) { moved in
                guard self.generation == turn else { return }
                guard moved else { return self.removePager() }
                self.snapshot(true) { full in
                    guard self.generation == turn, let after = halves(full) else { return self.removePager() }
                    let started = CACurrentMediaTime()
                    self.pagerAnimating = true
                    pager.setViewControllers(after, direction: leafMovesLeft ? .forward : .reverse, animated: true) { _ in
                        log.info("page curl took \(Int((CACurrentMediaTime() - started) * 1000)) ms")
                        if self.pager === pager { self.pager = nil; self.pagerAnimating = false }
                        // Removed on the next turn of the run loop (see curl).
                        DispatchQueue.main.async { self.detach(pager) }
                    }
                }
            }
        }
    }

    /// The part of a picture of the whole page view that shows `region`.
    private func crop(_ image: UIImage, to region: CGRect) -> UIImage? {
        guard region != pageView.bounds else { return image }
        let scale = image.scale
        // Rounded, not widened (`integral` takes in a pixel beyond the region
        // when it does not start on one).
        let pixels = CGRect(x: (region.minX * scale).rounded(), y: (region.minY * scale).rounded(),
                            width: (region.width * scale).rounded(), height: (region.height * scale).rounded())
        guard let cg = image.cgImage?.cropping(to: pixels) else { return nil }
        return UIImage(cgImage: cg, scale: scale, orientation: image.imageOrientation)
    }

    /// The new page's picture under a page-only curl (see `curl`).
    private var curlUnderlay: UIView?

    /// Holds the curl's data source while it runs (the page view
    /// controller keeps only a weak reference).
    private var curlBacks: CurlBacks?

    // MARK: - Swipes that follow the finger (book reader)

    /// The swipe under way.
    private struct Swipe {
        var request: PageTurn
        /// −1 when the old page leaves towards the left, +1 towards the right.
        var sign: CGFloat
        /// How far the finger has moved along that direction, in points.
        var distance: CGFloat = 0
        /// The picture of the old page is in place.
        var covered = false
        /// nil until the page underneath has turned; then whether it moved.
        var moved: Bool?
        /// Set when the finger lifts: whether to complete the turn.
        var commit: Bool?
        var velocity: CGFloat = 0
        /// Reduce Motion: no movement, just a turn when the finger lifts.
        var still: Bool
        /// The finger lifted short of a turn while the page underneath was
        /// still turning: the old page is floating back already (`returnEarly`),
        /// and the page underneath is turned back, unseen, once it has turned.
        var returning = false
        /// That float back has finished.
        var returnDone = false
    }
    private var swipe: Swipe?

    /// A finger has started moving the page sideways. `leafMovesLeft` says
    /// which way it moves.
    func beginSwipe(_ request: PageTurn, leafMovesLeft: Bool) {
        // A page still floating back after a short swipe settles first (a
        // fifth of a second): starting now would start from the page half
        // turned underneath it. This swipe is let go.
        if swipe?.returning == true { return }
        finishNow()
        generation += 1
        let turn = generation
        let still = UIAccessibility.isReduceMotionEnabled
        swipe = Swipe(request: request, sign: leafMovesLeft ? -1 : 1, still: still)
        if still { return }

        // Until the picture is ready (a few tens of milliseconds), the live
        // page itself follows the finger: it is still the old page.
        snapshot(false) { [weak self] image in
            guard let self, self.generation == turn, var swipe = self.swipe else { return }
            guard let image else {
                // No picture: let go of the page and turn when the finger lifts.
                swipe.still = true
                self.swipe = swipe
                UIView.animate(withDuration: 0.2) { self.pageView.transform = .identity }
                return
            }
            let cover = self.addCover(image)
            cover.transform = self.pageView.transform
            swipe.covered = true
            // Before turning, as for a tap's slide.
            self.reportSlide(0)
            self.swipe = swipe
            // Hide the live page while it turns: the strip the old page
            // uncovers shows the page colour until the new page is ready.
            self.pageView.alpha = 0
            self.pageView.transform = .identity
            self.turnOrReportEdge(swipe.request) { moved in
                guard self.generation == turn, self.swipe != nil else { return }
                self.swipe?.moved = moved
                // Floating back already: the old page's picture stays on top
                // until the page underneath is turned back (finishReturn).
                if self.swipe?.returning == true { return self.settleIfReady() }
                if moved {
                    self.pageView.alpha = 1
                } else {
                    // At the start or end of the book: nothing to turn to.
                    // The live page (the same page) takes over again.
                    self.pageView.transform = cover.transform
                    self.pageView.alpha = 1
                    self.removeCover()
                }
                self.layoutSwipe()
                self.settleIfReady()
            }
        }
    }

    /// The finger moved: `translation` is its distance from where it began.
    func moveSwipe(translation: CGFloat) {
        guard var swipe, !swipe.returning else { return }
        // Only the chosen direction: the page cannot pass where it started.
        swipe.distance = max(0, translation * swipe.sign)
        self.swipe = swipe
        layoutSwipe()
    }

    /// The finger lifted (or the gesture was cancelled, `cancelled`).
    func endSwipe(velocity: CGFloat, cancelled: Bool) {
        guard var swipe, !swipe.returning else { return }
        let width = max(pageView.bounds.width, 1)
        let along = velocity * swipe.sign // positive: towards turning
        swipe.velocity = along
        // A flick turns however short it was; otherwise more than a fifth
        // of the way across turns, and less springs back.
        swipe.commit = !cancelled && (along > 300 || (along > -100 && swipe.distance > width * 0.2))
        self.swipe = swipe
        if swipe.still {
            self.swipe = nil
            if swipe.commit == true { turnOrReportEdge(swipe.request) }
            return
        }
        settleIfReady()
    }

    /// Places the old page (the picture) and the new page (the live view)
    /// for the finger's current distance.
    private func layoutSwipe() {
        guard let swipe, !swipe.still, !swipe.returning else { return }
        let width = pageView.bounds.width
        let dx = swipe.distance * swipe.sign
        if !swipe.covered {
            pageView.transform = CGAffineTransform(translationX: dx, y: 0)
        } else if swipe.moved == false {
            // At the start or end: the page gives a little, then stops.
            pageView.transform = CGAffineTransform(translationX: dx * 0.25, y: 0)
        } else {
            cover?.transform = CGAffineTransform(translationX: dx, y: 0)
            if swipe.moved == true {
                pageView.transform = CGAffineTransform(translationX: dx - swipe.sign * width, y: 0)
                reportSlide(swipe.distance / max(width, 1))
            }
        }
    }

    /// Once the finger has lifted and the page underneath has turned (or not),
    /// finish the turn or put the old page back.
    private func settleIfReady() {
        guard let swipe, let commit = swipe.commit else { return }
        if swipe.returning {
            // Floating back: done once the float has ended and the page
            // underneath has turned (or found nowhere to go).
            if swipe.returnDone, let moved = swipe.moved { finishReturn(moved: moved) }
            return
        }
        // The picture or the turn underneath are still on their way.
        if !swipe.covered || swipe.moved == nil {
            if !swipe.covered, !commit { springBack() } // nothing turned yet
            // Short of a turn, with the page underneath still turning (the
            // web page and its glow can take a few tenths of a second): the
            // old page floats back now, rather than holding still where the
            // finger left it and then jumping back once the turn was done,
            // the jerk the reader saw (16 Dec 2026).
            else if !commit { returnEarly() }
            return
        }
        let turn = generation
        let width = pageView.bounds.width
        if swipe.moved == false { return springBack() }

        // The time it takes: what is left of the way, at the finger's speed,
        // within sensible limits.
        let remaining = commit ? width - swipe.distance : swipe.distance
        let speed = max(abs(swipe.velocity), 1)
        let duration = min(0.3, max(0.12, Double(remaining / speed)))
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            if commit {
                self.cover?.transform = CGAffineTransform(translationX: swipe.sign * width, y: 0)
                self.pageView.transform = .identity
                self.reportSlide(1)
            } else {
                self.cover?.transform = .identity
                self.pageView.transform = CGAffineTransform(translationX: -swipe.sign * width, y: 0)
                self.reportSlide(0)
            }
        } completion: { _ in
            guard self.generation == turn else { return }
            self.swipe = nil
            if commit {
                self.endSlide(turned: true)
                self.removeCover()
            } else {
                // The old page is back on top: turn the live page back
                // underneath it, then uncover.
                self.pageView.alpha = 0
                self.pageView.transform = .identity
                self.turnUnderneath(swipe.request.opposite) { _ in
                    guard self.generation == turn else { return }
                    self.endSlide(turned: false)
                    self.pageView.alpha = 1
                    self.removeCover()
                }
            }
        }
    }

    /// The finger lifted short of a turn before the page underneath had
    /// turned: floats the old page's picture back into place at once.
    private func returnEarly() {
        guard var swipe else { return }
        let turn = generation
        swipe.returning = true
        self.swipe = swipe
        // As for any settle: what is left of the way at the finger's speed.
        let speed = max(abs(swipe.velocity), 1)
        let duration = min(0.3, max(0.12, Double(swipe.distance / speed)))
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.cover?.transform = .identity
        } completion: { _ in
            guard self.generation == turn, self.swipe != nil else { return }
            self.swipe?.returnDone = true
            self.settleIfReady()
        }
    }

    /// The old page has floated back and the page underneath has turned:
    /// turns it back, unseen under the picture, then uncovers the live page.
    private func finishReturn(moved: Bool) {
        guard let swipe else { return }
        let turn = generation
        self.swipe = nil
        pageView.alpha = 0
        pageView.transform = .identity
        guard moved else {
            // At the start or end of the book: nothing turned, so the live
            // page is the old page already.
            pageView.alpha = 1
            endSlide(turned: false)
            removeCover()
            return
        }
        turnUnderneath(swipe.request.opposite) { _ in
            guard self.generation == turn else { return }
            self.endSlide(turned: false)
            self.pageView.alpha = 1
            self.removeCover()
        }
    }

    /// Puts the live page back where it belongs, with no turn.
    private func springBack() {
        let turn = generation
        swipe = nil
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.pageView.transform = .identity
            if self.sliding { self.slideProgress?(0) }
        } completion: { _ in
            guard self.generation == turn else { return }
            self.endSlide(turned: false)
            self.removeCover()
        }
    }

    // MARK: - Helpers

    /// Ends whatever is being drawn at once, leaving the live page in place.
    /// Any turn underneath has already happened (or will, unseen).
    func finishNow() {
        // A page floating back whose page underneath has turned: turn that
        // back too, so a tap now starts from the page the reader sees.
        if let swipe, swipe.returning, swipe.moved == true { turnUnderneath(swipe.request.opposite) { _ in } }
        generation += 1
        swipe = nil
        // Whatever turned underneath is the page now; its glow with it.
        endSlide(turned: true)
        pageView.layer.removeAllAnimations()
        pageView.transform = .identity
        pageView.alpha = 1
        removeCover()
        curlUnderlay?.removeFromSuperview()
        curlUnderlay = nil
        if let pager, pagerAnimating {
            // Mid-curl: hide it and let it finish; its completion removes
            // it (see `pagerAnimating`).
            pager.view.alpha = 0
            self.pager = nil
            pagerAnimating = false
        } else {
            removePager()
        }
    }

    private func addCover(_ image: UIImage) -> UIView {
        let view = UIImageView(image: image)
        view.frame = pageView.frame
        view.contentMode = .scaleToFill
        // See-through: a slide's picture is the page alone, over what
        // stays behind (the theme's colour, the glow).
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        pageView.superview?.insertSubview(view, aboveSubview: pageView)
        cover?.removeFromSuperview()
        cover = view
        return view
    }

    private func removeCover() {
        cover?.removeFromSuperview()
        cover = nil
    }

    /// Removes a curl that has not started animating (or has finished).
    private func removePager() {
        guard let pager else { return }
        self.pager = nil
        pagerAnimating = false
        detach(pager)
    }

    private func detach(_ pager: UIPageViewController) {
        guard pager.parent != nil || pager.view.superview != nil else { return }
        pager.willMove(toParent: nil)
        pager.view.removeFromSuperview()
        pager.removeFromParent()
    }

    private func picturePage(_ image: UIImage, clear: Bool = false) -> UIViewController {
        // (Its background shows only if the picture is smaller than the leaf,
        // or see-through round the page.) `clear`: none, so what is behind
        // shows round a page smaller than the leaf.
        let page = UIViewController()
        page.view.backgroundColor = clear ? .clear : host.view.backgroundColor
        let imageView = UIImageView(image: image)
        imageView.frame = page.view.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        imageView.contentMode = .scaleToFill
        page.view.addSubview(imageView)
        return page
    }
}

/// Gives a double-sided page curl the back of each leaf: a plain colour,
/// instead of the system's see-through white.
private final class CurlBacks: NSObject, UIPageViewControllerDataSource {
    let colour: UIColor
    init(colour: UIColor) { self.colour = colour }

    func back() -> UIViewController {
        let page = UIViewController()
        page.view.backgroundColor = colour
        return page
    }

    func pageViewController(_ pager: UIPageViewController, viewControllerBefore page: UIViewController) -> UIViewController? { back() }
    func pageViewController(_ pager: UIPageViewController, viewControllerAfter page: UIViewController) -> UIViewController? { back() }
}

private extension CGRect {
    /// Nil for an empty rectangle (an intersection that missed).
    var nonEmpty: CGRect? { isEmpty || isNull ? nil : self }
}
