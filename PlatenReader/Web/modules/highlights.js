// Platen Reader: Highlights and notes: drawing them on the page, making one
// from the selection, and finding the one under a click or tap.
//
// Swift owns the highlights (BookRecord.Highlight, saved with the book's
// position and bookmarks) and sends the list here whenever it changes. Each
// is drawn with foliate-js's overlayer, which keeps it in place through
// re-layouts. A highlight is anchored by the CFI of its range.
//
// Fixed-layout books have no overlayer in foliate-js, so they have no
// highlights (Swift hides the commands for them).

import { reader } from './state.js'
import { post } from './bridge.js'
import { Overlayer } from '../foliate/overlayer.js'

// The underline's colour (the default style), and the four colours behind
// the words. Light pages multiply the colour into the paper, as a
// highlighter pen does; on dark pages that would vanish, so the colour is
// laid over more faintly instead.
const colours = {
    underline: '#d9480f',
    yellow: '#ffd23f',
    green: '#7bd88f',
    blue: '#6cb4ff',
    pink: '#ff8fc0',
}

// cfi → { id, style, note, index }, as Swift last sent them.
let highlights = new Map()
let listening = false

const isDark = () => !!reader.settings?.theme?.dark

// A highlight as a foliate annotation. `platenHighlight` tells our
// draw-annotation listener (below) it is ours, not read aloud's.
const annotation = (cfi, h) => ({ value: cfi, platenHighlight: h })

// foliate asks how to draw each annotation as its section's page is laid out.
function draw(rects, options) {
    const { style, note, dark } = options
    const g = style === 'underline'
        ? Overlayer.underline(rects, { color: colours.underline, width: 2 })
        : Overlayer.highlight(rects, { color: colours[style] ?? colours.yellow })
    if (style !== 'underline') {
        g.style.opacity = dark ? '.32' : '.45'
        g.style.mixBlendMode = dark ? 'normal' : 'multiply'
    }
    // A highlight with a note has a small speech bubble just after its last
    // word, raised like a footnote mark, so it can be told apart at a
    // glance: the note mark readers know from other reading apps (a plain
    // dot, as it was, did not say "note"). The last line is the last rect
    // with any real width; a selection that ran on past the end of a
    // paragraph can leave a sliver at the start of the next line, which
    // put the mark at the left of the page.
    const lines = Array.from(rects).filter(r => r.width > 0)
    const widest = Math.max(0, ...lines.map(r => r.width))
    const last = lines.filter(r => r.width >= Math.min(widest, 8)).at(-1)
    if (note && last) {
        const bubble = document.createElementNS('http://www.w3.org/2000/svg', 'path')
        // 9 × 7 px, with rounded corners and a tail at the bottom left
        // pointing back at the words.
        const x = last.right + 2, y = last.top - 3
        bubble.setAttribute('d', `M${x + 1.5} ${y}h6a1.5 1.5 0 0 1 1.5 1.5v4a1.5 1.5 0 0 1-1.5 1.5`
            + `h-3.5l-2.5 2.2v-2.2h-0.5a1.5 1.5 0 0 1-1.5-1.5v-4a1.5 1.5 0 0 1 1.5-1.5z`)
        bubble.setAttribute('fill', colours[style] ?? colours.underline)
        // The pale colours (yellow above all) need an edge on a light page.
        if (!dark && style !== 'underline') {
            bubble.setAttribute('stroke', 'rgba(0, 0, 0, .35)')
            bubble.setAttribute('stroke-width', '.75')
        }
        bubble.style.opacity = '1'
        bubble.style.mixBlendMode = 'normal'
        const marker = document.createElementNS('http://www.w3.org/2000/svg', 'g')
        marker.append(g, bubble)
        return marker
    }
    return g
}

function listen() {
    if (listening || !reader.view) return
    listening = true
    reader.view.addEventListener('draw-annotation', e => {
        const h = e.detail.annotation?.platenHighlight
        if (h) e.detail.draw(draw, { style: h.style, note: h.note, dark: isDark() })
    })
    // A section has just been laid out with a fresh overlayer: draw the
    // highlights that fall in it (foliate keeps only its search results).
    reader.view.addEventListener('create-overlay', e => {
        for (const [cfi, h] of highlights) if (h.index === e.detail.index) add(cfi, h)
    })
}

// Draws (or redraws) one highlight, if its section is on screen.
async function add(cfi, h) {
    try { await reader.view?.addAnnotation(annotation(cfi, h)) } catch { /* a CFI the book no longer has */ }
}

// The saved highlights, from Swift: [{ id, cfi, style, note }].
function setHighlights(list) {
    if (!reader.view) return
    listen()
    const next = new Map()
    for (const { id, cfi, style, note } of list ?? []) {
        let index = highlights.get(cfi)?.index
        if (index == null) try { index = reader.view.resolveNavigation(cfi)?.index } catch { index = null }
        next.set(cfi, { id, style, note: !!note, index })
    }
    for (const cfi of highlights.keys())
        if (!next.has(cfi)) reader.view.deleteAnnotation({ value: cfi })
    const before = highlights
    highlights = next
    for (const [cfi, h] of next) {
        const old = before.get(cfi)
        if (!old || old.style !== h.style || old.note !== h.note) add(cfi, h)
    }
}

// The theme changed: draw every highlight again in the new page's way.
function redrawHighlights() {
    for (const [cfi, h] of highlights) add(cfi, h)
}

// How far through the book a range starts (0–1), to keep the list in
// reading order: where its section starts, plus how far into the section's
// text it is.
function fractionOf(doc, index, range) {
    const fractions = reader.view.getSectionFractions?.() ?? []
    const start = fractions[index] ?? 0
    const end = fractions[index + 1] ?? 1
    try {
        const before = doc.createRange()
        before.setStart(doc.body, 0)
        before.setEnd(range.startContainer, range.startOffset)
        const total = doc.body.textContent.length || 1
        return start + (end - start) * Math.min(1, before.toString().length / total)
    } catch { return start }
}

// Highlight or Add Note on the selection: tells Swift what is selected and
// where; Swift chooses the colour, saves it and sends the list back.
// Returns whether there was a selection to highlight.
function highlightSelection(withNote) {
    if (!reader.view || reader.isFixedLayout) return false
    for (const { doc, index } of reader.view.renderer.getContents?.() ?? []) {
        const selection = doc?.getSelection()
        if (!selection || selection.isCollapsed || !selection.rangeCount) continue
        const range = selection.getRangeAt(0)
        const text = selection.toString().replace(/\s+/g, ' ').trim()
        if (!text) continue
        const { tocItem, pageItem } = reader.view.getProgressOf(index, range) ?? {}
        const draft = {
            cfi: reader.view.getCFI(index, range), text,
            chapter: tocItem?.label?.trim() ?? '', page: pageItem?.label ?? null,
            fraction: fractionOf(doc, index, range), note: !!withNote,
        }
        selection.removeAllRanges()
        post('addHighlight', draft)
        return true
    }
    return false
}

// The highlight under a point in a section's own coordinates, as
// { id, rect } with its bounds in the window's coordinates; or null.
function highlightInDoc(doc, x, y) {
    const content = (reader.view?.renderer.getContents?.() ?? []).find(c => c.doc === doc)
    if (!content?.overlayer || !highlights.size) return null
    const [cfi] = content.overlayer.hitTest({ x, y })
    const h = cfi && highlights.get(cfi)
    if (!h) return null
    // Where the highlight is on screen, to hang a menu from.
    let rect = null
    try {
        const range = reader.view.resolveNavigation(cfi).anchor(doc)
        const r = range.getBoundingClientRect()
        const frame = doc.defaultView.frameElement.getBoundingClientRect()
        const scale = doc.defaultView.frameElement.offsetWidth
            ? frame.width / doc.defaultView.frameElement.offsetWidth : 1
        // Only the part of it in the column clicked, when it runs on.
        const line = Array.from(range.getClientRects()).find(q => q.left <= x + 1 && q.right >= x - 1
                                                              && q.top <= y + 1 && q.bottom >= y - 1) ?? r
        rect = { x: frame.left + line.left * scale, y: frame.top + line.top * scale,
                 width: line.width * scale, height: line.height * scale }
    } catch { /* drawn but not resolvable: no rect */ }
    return { id: h.id, rect }
}

// A click on the page (the Mac; input.js) or a tap (iOS, through
// openHighlightAt): if it is on a highlight, tell Swift, which shows what
// can be done with it. Returns whether it was.
function showHighlightInDoc(doc, x, y) {
    const hit = highlightInDoc(doc, x, y)
    if (!hit) return false
    post('showHighlight', { id: hit.id, rect: hit.rect })
    return true
}

// The same, for a point in the window's coordinates (iOS taps).
function openHighlightAt(x, y) {
    for (const { doc } of reader.view?.renderer?.getContents?.() ?? []) {
        const frame = doc?.defaultView?.frameElement
        if (!frame) continue
        const rect = frame.getBoundingClientRect()
        if (x < rect.left || x > rect.right || y < rect.top || y > rect.bottom) continue
        const scale = frame.offsetWidth ? rect.width / frame.offsetWidth : 1
        return showHighlightInDoc(doc, (x - rect.left) / scale, (y - rect.top) / scale)
    }
    return false
}

// Whether a point in a section's coordinates is on a highlight (iOS asks
// before deciding what a tap is: tapTarget in input.js).
const isOnHighlight = (doc, x, y) => !!highlightInDoc(doc, x, y)

// For automated checks (run-debug.sh steps): selects `length` characters
// of the `nth` paragraph-sized piece of text on screen, from `start`.
// Returns the words selected.
function selectForTest(nth = 0, start = 0, length = 40) {
    const content = reader.view?.renderer.getContents?.()[0]
    const visible = reader.view?.lastLocation?.range
    if (!content?.doc || !visible) return ''
    const doc = content.doc
    const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT)
    let node, seen = 0
    while ((node = walker.nextNode()))
        if (visible.intersectsNode(node) && node.textContent.trim().length > start + length && seen++ === nth) break
    if (!node) return ''
    const range = doc.createRange()
    range.setStart(node, start)
    range.setEnd(node, start + length)
    doc.getSelection().removeAllRanges()
    doc.getSelection().addRange(range)
    return range.toString()
}

export { highlightSelection, selectForTest, isOnHighlight, openHighlightAt, redrawHighlights, setHighlights, showHighlightInDoc }
