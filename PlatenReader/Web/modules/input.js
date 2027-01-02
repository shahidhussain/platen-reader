// Platen Reader: Clicks, pictures, selection and trackpad swipes inside book pages.

import { reader } from './state.js'
import { ribbons } from './bookmarks.js'
import { post } from './bridge.js'
import { closeNote, isNoteOpen, noteJustOpened } from './footnotes.js'
import { isOnHighlight, showHighlightInDoc } from './highlights.js'

// ---------------------------------------------------------------------------
// Pointer input inside book documents

// A "click" is mouse-down and mouse-up with negligible movement. The zone is
// computed in window coordinates and sent to Swift, which decides what to do
// (turn a page or toggle the overlay), so behaviour lives in one place.
//
// Each side zone is under a third of the width, so the centre (which shows
// the controls) is the widest (ClickZone.sideFraction in Swift).
const sideZoneFraction = 0.30

// A press held this long is a long press or a Force Touch (Look Up), not a
// click: acting on it would dismiss the Look Up panel it opened.
const longPressMs = 450

// Images smaller than this (icons, ornaments, drop caps) are not zoomable.
const minZoomableSize = 48

// Whether a click is a plain one: the left button, not part of a double
// click, not a long press or a firm one, and not the end of a drag. `down`
// is what was noted when the button went down.
const isPlainClick = (e, down) => {
    if (e.button !== 0 || e.detail > 1 || !down) return false
    if (down.forced || e.timeStamp - down.t > longPressMs) return false
    return Math.hypot(e.screenX - down.x, e.screenY - down.y) <= 4
}

// Tells Swift which zone was clicked, for a point `x` across the window.
const postClick = x => {
    const side = window.innerWidth * sideZoneFraction
    post('click', { zone: x < side ? 'left' : x > window.innerWidth - side ? 'right' : 'centre' })
}

const attachPointerHandlers = (doc, index) => {
    let down = null
    doc.addEventListener('mousedown', e => {
        const selection = doc.getSelection()
        down = { x: e.screenX, y: e.screenY, t: e.timeStamp, forced: false,
                 hadSelection: selection && !selection.isCollapsed }
    })
    // WebKit's Force Touch events: a firm press opens Look Up.
    for (const type of ['webkitmouseforcewillbegin', 'webkitmouseforcedown'])
        doc.addEventListener(type, () => { if (down) down.forced = true })
    doc.addEventListener('click', e => {
        if (!isPlainClick(e, down)) return
        if (down.hadSelection) return // the click just dismissed a selection
        if (e.target.closest?.('a[href], audio, video, button, input, select, textarea, label')) return
        // A click while a note is open only closes it.
        if (closeNote()) return
        if (e.defaultPrevented) return
        // A click on a highlight offers its colours, note and removal
        // instead of turning the page (the Mac; iOS asks tapTarget).
        if (!reader.settings?.touch && showHighlightInDoc(doc, e.clientX, e.clientY)) return

        // Convert from the iframe's coordinates to the window's. The iframe
        // may be scrolled (paginated mode) or scaled (fixed layout).
        const frame = doc.defaultView.frameElement
        const rect = frame.getBoundingClientRect()
        const scale = frame.offsetWidth ? rect.width / frame.offsetWidth : 1

        // A click on a picture opens it full size (not in fixed layout, where
        // the whole page is usually one picture). Not on iOS yet, which has
        // no picture view: there a tap on a picture is a tap on the page.
        const img = !reader.isFixedLayout && !reader.settings?.touch && e.target.closest?.('img')
        if (img) {
            const r = img.getBoundingClientRect()
            if (r.width * scale >= minZoomableSize && r.height * scale >= minZoomableSize) {
                zoomImage(img, {
                    x: rect.left + r.left * scale, y: rect.top + r.top * scale,
                    width: r.width * scale, height: r.height * scale,
                })
                return
            }
        }

        // Touch screens (iOS): Swift recognises taps itself and asks
        // tapTarget() below what was under the finger, because WebKit does
        // not turn every tap into a click (taps close together are merged or
        // dropped), so the zone must not depend on this event.
        if (reader.settings?.touch) return

        postClick(rect.left + e.clientX * scale)
    })
    // Context menus are WebKit's own (Look Up, Translate, Copy, Share…);
    // Swift adds Platen's items, using the selection reported here.
    let selectionTimer
    doc.addEventListener('selectionchange', () => {
        clearTimeout(selectionTimer)
        selectionTimer = setTimeout(() => reportSelection(doc, index), 120)
    })
}

// The margins round the text are not part of the book's documents but of the
// shell, so the handlers above never hear of clicks there: on a wide window
// the outer part of each page-turning zone did nothing, though the explainer
// shows the zones reaching the window's edges (GitHub issue 99). The same
// rules apply here. (Not on iOS, where Swift recognises taps itself.)
const selectedDocs = () => (reader.view?.renderer?.getContents?.() ?? [])
    .map(({ doc }) => doc).filter(doc => doc?.getSelection()?.isCollapsed === false)

let marginDown = null
// Before anything else hears of it: a note is still open at this point (the
// click that follows closes it, in footnotes.js, and does nothing more).
document.addEventListener('mousedown', e => {
    marginDown = { x: e.screenX, y: e.screenY, t: e.timeStamp, forced: false,
                   hadNote: isNoteOpen(), selected: selectedDocs() }
}, true)
for (const type of ['webkitmouseforcewillbegin', 'webkitmouseforcedown'])
    document.addEventListener(type, () => { if (marginDown) marginDown.forced = true }, true)
document.addEventListener('click', e => {
    const down = marginDown
    marginDown = null
    if (!reader.view || reader.settings?.touch || e.defaultPrevented) return
    // Only the page itself: the ribbons and notes handle their own clicks.
    if (e.target !== reader.view && e.target !== document.body && e.target !== document.documentElement) return
    if (!isPlainClick(e, down) || down.hadNote) return
    // Text was selected: the click only lets go of it.
    if (down.selected.length) return down.selected.forEach(doc => doc.getSelection()?.removeAllRanges())
    postClick(e.clientX)
})

// When the page last moved by scrolling (scrolled mode). A tap that lands
// while the page is still gliding from a flick only stops it, as anywhere
// on iOS: it must not also bring up the controls or turn a page.
// WebKit sends scroll events until the finger catches the page, and the tap
// is asked about (tapTarget) when the finger lifts, a moment later, so a
// scroll this recent means the tap caught a moving page. A page that has
// been still for longer is tapped as usual.
const catchWindowMs = 350
let lastScrollAt = -Infinity
const noteScroll = () => { lastScrollAt = performance.now() }

// What is under a point in the window, for taps recognised natively on iOS
// (see the `touch` setting above). Swift turns a page or shows the controls
// only for 'page'; links, media, pictures and the bookmark ribbons handle
// their own taps through WebKit's click, and a tap on a selection dismisses
// it. Returns 'page', 'control', 'link', 'highlight' (Swift then asks
// openHighlightAt for its menu) or 'selection' ('control', too, for
// a tap that caught the page as it scrolled). Pictures count as
// the page for now: iOS has no picture view yet (the Mac's is native).
const tapTarget = (x, y) => {
    // A tap that stopped a flick of the page is not a tap on the page.
    if (reader.settings?.flow === 'scrolled' && performance.now() - lastScrollAt < catchWindowMs) return 'control'
    // A tap while a note is open only closes it (unless it is on the note).
    if (isNoteOpen()) {
        if (noteJustOpened() || document.getElementById('platen-note')?.contains(document.elementFromPoint(x, y))) return 'control'
        closeNote()
        return 'control'
    }
    // The ribbons (and anything else of the shell's own) sit above the book.
    const top = document.elementFromPoint(x, y)
    if (top && top !== reader.view) return 'control'
    for (const { doc } of reader.view?.renderer?.getContents?.() ?? []) {
        const frame = doc?.defaultView?.frameElement
        if (!frame) continue
        if (doc.getSelection()?.isCollapsed === false) return 'selection'
        // From window coordinates to the frame's, which may be scrolled
        // (paginated mode) or scaled (fixed layout).
        const rect = frame.getBoundingClientRect()
        if (x < rect.left || x > rect.right || y < rect.top || y > rect.bottom) continue
        const scale = frame.offsetWidth ? rect.width / frame.offsetWidth : 1
        const target = doc.elementFromPoint((x - rect.left) / scale, (y - rect.top) / scale)
        if (target?.closest?.('a[href], audio, video, button, input, select, textarea, label')) return 'link'
        if (isOnHighlight(doc, (x - rect.left) / scale, (y - rect.top) / scale)) return 'highlight'
        return 'page'
    }
    return 'page'
}

// iOS: a finger held on a picture offers to save or share it. Finds the
// picture under (x, y) in window coordinates (an <img>, or an SVG <image>
// as cover pages often use) and sends it to Swift as an 'image' message,
// with where it is on screen. Returns whether there was one.
const pictureAt = (x, y) => {
    for (const { doc } of reader.view?.renderer?.getContents?.() ?? []) {
        const frame = doc?.defaultView?.frameElement
        if (!frame) continue
        const rect = frame.getBoundingClientRect()
        if (x < rect.left || x > rect.right || y < rect.top || y > rect.bottom) continue
        const scale = frame.offsetWidth ? rect.width / frame.offsetWidth : 1
        const target = doc.elementFromPoint((x - rect.left) / scale, (y - rect.top) / scale)
        const picture = target?.closest?.('img, image')
        if (!picture) return false
        const r = picture.getBoundingClientRect()
        const onScreen = { x: rect.left + r.left * scale, y: rect.top + r.top * scale,
                           width: r.width * scale, height: r.height * scale }
        const src = picture.localName === 'image'
            ? picture.getAttribute('href') ?? picture.getAttributeNS('http://www.w3.org/1999/xlink', 'href')
            : (picture.currentSrc || picture.src)
        if (!src) return false
        zoomImage({ currentSrc: src, alt: picture.getAttribute('alt') ?? '' }, onScreen)
        return true
    }
    return false
}

// Sends a picture's bytes and on-screen position to Swift, which shows it
// full size (with Copy and Save) in a native view. The image's src is a
// blob: URL made by foliate-js, so reading it stays inside the page.
async function zoomImage(img, rect) {
    try {
        const blob = await (await fetch(img.currentSrc || img.src)).blob()
        // Base64, built in chunks (String.fromCharCode has an argument limit).
        const bytes = new Uint8Array(await blob.arrayBuffer())
        let binary = ''
        for (let i = 0; i < bytes.length; i += 0x8000)
            binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000))
        post('image', { data: btoa(binary), mimeType: blob.type, alt: img.alt ?? '', rect })
    } catch (e) {
        post('log', { level: 'error', message: `image zoom failed: ${e}` })
    }
}

// Tells Swift what is selected, with the chapter and printed page it is on,
// for Copy with Citation and "Search Book for …".
const reportSelection = (doc, index) => {
    const selection = doc.getSelection()
    const text = selection?.toString().trim() ?? ''
    if (!text || !selection.rangeCount) return post('selection', { text: '' })
    const range = selection.getRangeAt(0)
    const { tocItem, pageItem } = reader.view.getProgressOf(index, range) ?? {}
    post('selection', {
        text,
        chapter: tocItem?.label?.trim() ?? '',
        page: pageItem?.label ?? null,
    })
}


// ---------------------------------------------------------------------------
// Trackpad swipes (paginated mode)
//
// Swift reads the trackpad gesture natively, where it can tell when the
// fingers touch and lift and can ignore momentum, and sends it here: the
// page follows the fingers, then settles on the next page or springs back.
// One gesture never moves more than one page. Vertical scrolling and mouse
// wheels are turned into single page turns in Swift.

const swipe = {
    move(dx) {
        if (!reader.view || reader.isFixedLayout) return
        ribbons.hidden = true // they would not move with the page
        // The paginator must not settle the page while the fingers move it.
        reader.view.renderer.holdAlignment = true
        reader.view.renderer.scrollBy?.(dx, 0)
    },
    // direction: 1 or -1 for a flick, which turns the page however short
    // it was; 0 to settle on whichever page is mostly in view.
    end(direction) {
        if (!reader.view || reader.isFixedLayout) return
        // A swipe always settles with a slide, whatever the page-turn
        // setting (unless Reduce Motion is on).
        const r = reader.view.renderer
        const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)').matches
        const animated = r.hasAttribute('animated')
        if (!reduceMotion) r.setAttribute('animated', '')
        r.holdAlignment = false
        r.snap?.(direction, 0)
        if (!animated) setTimeout(() => {
            if (!(reader.settings?.animated)) r.removeAttribute('animated')
        }, 400)
        ribbons.hidden = false
    },
}

export { attachPointerHandlers, noteScroll, pictureAt, swipe, tapTarget }
