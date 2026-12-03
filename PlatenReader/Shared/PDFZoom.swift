import CoreGraphics

/// Where a pinch on a PDF page settles, as a share of the page's fitted
/// size (1: the page fitted to the screen, 2: twice that).
///
/// A zoom the reader keeps is carried to the pages that follow, so text made
/// bigger stays that size as they turn. A zoom that only looks like the fit
/// must not be kept, or the next page comes up zoomed in when the reader
/// thought they had zoomed back out.
///
/// In portrait a page's sides are mostly white margin, so a page at 1.2× or
/// 1.3× crops only the margins and looks fitted. Pinching back out by hand
/// rarely lands on the fit itself, and the reader stopped there, thinking
/// they were back (reports of 30 Nov and 3 Dec 2026). So:
/// - a pinch **out** (ending smaller than it began) that ends below
///   `zoomOutReturnsBelow` goes back to the fit: the reader was heading for
///   it;
/// - any pinch that ends below `keptFrom` goes back to the fit, so a slip of
///   the fingers is not kept either;
/// - anything else is the reader's zoom, kept, so zooming in a little (to
///   lose the margins, say) still carries to the next page.
enum PDFZoom {
    /// The smallest zoom kept at all.
    static let keptFrom: CGFloat = 1.15
    /// Below this, a pinch out counts as zooming back to the fit.
    static let zoomOutReturnsBelow: CGFloat = 1.4

    /// The zoom a pinch settles at: `zoom` itself, or 1 (the fit).
    /// - Parameters:
    ///   - zoom: where the pinch ended.
    ///   - start: where it began.
    static func settled(_ zoom: CGFloat, from start: CGFloat) -> CGFloat {
        if zoom < keptFrom { return 1 }
        let zoomingOut = zoom < start - 0.01
        if zoomingOut, zoom < zoomOutReturnsBelow { return 1 }
        return zoom
    }
}
