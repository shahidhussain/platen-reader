// Platen Reader: the text for read aloud, and the sentence being read.
//
// Swift owns the speech (BookSession, ReadAloudController, a SpeechEngine);
// this module only supplies the text and shows where reading has got to.
//
// - Text. foliate's TTS (foliate/tts.js) splits a chapter into blocks
//   (paragraphs, headings) and marks each sentence. `start` begins at the
//   first sentence on the current page; each call of `more` sends Swift the
//   next blocks ('readAloudBlock': a block's language and its sentences),
//   about `BATCH` sentences at a time, carrying on into the following
//   chapters, and says 'readAloudEnd' at the end of the book.
// - Reading ahead. iOS suspends the web view once the app is in the
//   background, even while it plays audio, so Swift keeps a long queue of
//   sentences in hand (asking for more while plenty remain), and chapters
//   after the one on screen are read from documents loaded off screen
//   (`section.createDocument()`): reading carries on at the lock screen
//   for many minutes, and the queue is topped up whenever the app is open.
// - Marks. Each sentence is sent with its CFI, foliate's location of it,
//   which holds whatever chapter it is in. `mark(cfi)` is called as Swift
//   starts speaking the sentence: the page turns to it if needed (another
//   chapter, or a later page). `word(cfi, start, length)` follows for each
//   word (Apple's voices report them), and the word being read is
//   underlined: a thin line, not a highlight, which looked too heavy and
//   means something else in a book (the reader asked, 22 Nov 2026). Without
//   word timing the whole sentence is underlined instead. Underlines are
//   foliate annotations, drawn on its overlay as search results are, so the
//   book's own markup is never changed (the CSS Highlight API left stale
//   marks behind in WebKit's column layout).
// - Pictures. A picture between paragraphs (a plate, a page of a picture
//   book, a cover) goes to Swift among the sentences as a picture
//   ({ mark, picture: true }). When the voice reaches it, Swift asks
//   `picture(cfi)`: the page turns to it, and if that page has no words,
//   reading stays there a moment (ReadAloudController.pictureLinger)
//   before going on. Before, reading turned straight past a page with no
//   words, or held on one with no voice until it was turned by hand (the
//   reader asked for the pause, 27 Nov 2026). Reading started on a page
//   with no words stays on it the same moment first.
// - Read Aloud from Here (the menu over a selection). `noteSelection`
//   keeps where the selection begins as the reader chooses it (a question
//   about the voice may come before reading starts, and the selection is
//   taken away so the underline shows); `start(from, true)` then reads from
//   the start of the sentence it begins in, or from the page's top if that
//   sentence began on the page before (the reader asked, 19 Dec 2026).
// - `stop` takes the underline away.

import { reader } from './state.js'
import { post } from './bridge.js'
import { TTS } from '../foliate/tts.js'
import { textWalker } from '../foliate/text-walker.js'
import { Overlayer } from '../foliate/overlayer.js'

// Sentences sent for each request.
const BATCH = 20
// The underline: the accent colour, thin.
const COLOUR = '#f08c1e'
const WIDTH = 2
// How long to wait for the first word before underlining the whole
// sentence instead (an engine without word timing).
const WORD_WAIT = 600

let active = false
// Where the reading's messages go: Swift, or a check's collector
// (`batchProbe`).
let sink = null
// Which reading this is (bumped by `start` and `stop`), and the requests
// for sentences, one after another. Swift asks for more as soon as the
// first sentences of a batch arrive, so requests overlapped; each that
// reached a chapter's end opened the next chapter afresh, and the ones
// that finished later put reading back at that chapter's start, over and
// over (heard in a car, phone locked, where chapters open slowly, 29 Nov
// 2026; a skip forward went back the same way). Now a request waits for
// the one before it, and one left from an earlier reading does nothing.
let reading = 0
let sending = Promise.resolve()
const send = (type, body) => sink ? sink(type, body) : post(type, body)
// Whether the page follows the voice (turns to the sentence and word being
// read). Off from the moment the reader moves the page themselves until
// reading starts again from there: following on turned the page straight
// back to the sentence still being spoken, and the page turn that met it
// halfway went wrong ("End of book"; the reader saw both, 24 Nov 2026).
let following = true
// Where the text has got to: the section being read ahead, its document and
// its TTS. (Not necessarily the section on screen.)
let cursor = null
// Where the text sent so far ends: its document and a range collapsed to
// that point, so pictures between it and the next block are found.
let sentSoFar = null
// The page last stayed on for a picture (a picture page is stayed on once,
// however many pictures it has).
let lingeredOn = null
// Where the selection began when Read Aloud from Here was chosen
// ({ index, point }: its section and a collapsed range), until reading
// starts from it.
let selectionStart = null
// The sentence highlighted now, as a foliate annotation.
let highlighted = null
let drawing = false

// foliate asks how to draw each annotation; ours are the read-aloud one.
function listenForDrawing() {
    if (drawing || !reader.view) return
    drawing = true
    reader.view.addEventListener('draw-annotation', e => {
        if (e.detail.annotation?.platenReadAloud) e.detail.draw(Overlayer.underline, { color: COLOUR, width: WIDTH })
    })
}

function clearHighlight() {
    if (highlighted) reader.view?.deleteAnnotation(highlighted)
    highlighted = null
}

// The sentences in a block of SSML from foliate: the text after each
// <mark name="…"/> up to the next. A passage in another language is a
// <lang xml:lang="…"> inside the block, so each sentence takes the language
// it sits in, and the block its first sentence's.
const XML_NS = 'http://www.w3.org/XML/1998/namespace'
function parseBlock(ssml) {
    const xml = new DOMParser().parseFromString(ssml, 'application/xml')
    const root = xml.documentElement
    const langOf = el => el.getAttributeNS(XML_NS, 'lang') || el.getAttribute('xml:lang') || null
    const sentences = []
    let current = null
    const walk = (node, lang) => {
        for (const child of node.childNodes) {
            if (child.nodeType === 1 && child.localName === 'mark') {
                current = { mark: child.getAttribute('name'), text: '', lang }
                sentences.push(current)
            } else if (child.nodeType === 3 || child.nodeType === 4) {
                if (!current) { current = { mark: null, text: '', lang }; sentences.push(current) }
                current.text += child.textContent
            } else if (child.nodeType === 1) {
                walk(child, langOf(child) ?? lang)
            }
        }
    }
    walk(root, langOf(root))
    const cleaned = sentences.map(s => ({ mark: s.mark, text: s.text.replace(/\s+/g, ' ').trim(), lang: s.lang }))
    const firstReal = cleaned.find(s => s.text && /[\p{L}\p{N}]/u.test(s.text))
    return { lang: firstReal?.lang ?? langOf(root), sentences: cleaned }
}

const onScreen = () => reader.view?.renderer?.getContents?.()?.[0]

// A cursor on section `index`: its document (the one on screen if it is
// showing, else one loaded off screen) and a TTS over it.
async function cursorAt(index) {
    const book = reader.view?.book
    const section = book?.sections?.[index]
    if (!section) return null
    const shown = onScreen()
    const doc = shown?.index === index ? shown.doc : await section.createDocument?.()
    if (!doc?.body) return null
    // The highlight function is swapped in and out to learn each sentence's
    // range (see `rangesOf`).
    const tts = new TTS(doc, textWalker, () => {}, 'sentence')
    return { index, doc, tts, started: false }
}

// Each mark's range in the block the TTS has just produced: foliate keeps
// them privately, but `setMark` hands a mark's range to the highlight
// function, so it is asked for each in turn.
function rangesOf(tts, marks) {
    const ranges = new Map()
    const original = tts.highlight
    for (const mark of marks) {
        tts.highlight = range => ranges.set(mark, range)
        tts.setMark(mark)
    }
    tts.highlight = original
    return ranges
}

// The next block of SSML from the cursor, moving into later sections at
// the end of each; null at the end of the book (or when `live()` is no
// longer so).
async function nextSSML(fromRange, live) {
    const count = reader.view?.book?.sections?.length ?? 0
    for (let guard = 0; guard < count + 1 && live() && cursor; guard++) {
        let ssml
        if (!cursor.started) {
            cursor.started = true
            try { ssml = fromRange ? cursor.tts.from(fromRange) : cursor.tts.start() }
            catch { ssml = cursor.tts.start() }
            fromRange = null
        } else {
            ssml = cursor.tts.next()
        }
        if (ssml) return ssml
        // The end of this section: on to the next that has a document.
        let next = null
        for (let i = cursor.index + 1; i < count && !next; i++) next = await cursorAt(i)
        if (!live()) return null
        cursor = next
    }
    return null
}

// Reading from a page begins at its first word (the reader asked, 24 Nov
// 2026): foliate hands back the whole paragraph the page begins in, so its
// sentences that end before the page are left out, and the one that runs
// onto the page is cut to begin there. (Reading it from its start, on the
// page before, turned the page back.) `pageStart` is the page's start; the
// cut sentence's mark is the part on the page, so its words still line up.
//
// Read Aloud from Here passes the selection's start as `pageStart` and the
// page's top as `floor`: the sentence the selection begins in is read
// whole if it begins on the page, else from the page's top.
function fromPage(sentence, range, pageStart, floor = null) {
    if (!range || !pageStart || range.startContainer.ownerDocument !== pageStart.startContainer.ownerDocument)
        return { sentence, range }
    try {
        // (`pageStart` is collapsed to the page's first point: comparePoint
        // is -1 before it, 0 at it, 1 after it.)
        // Ends before the page: not read.
        if (pageStart.comparePoint(range.endContainer, range.endOffset) <= 0) return null
        // Begins before the page: only the part on it.
        if (pageStart.comparePoint(range.startContainer, range.startOffset) < 0) {
            // (From a selection: whole, if it begins on the page showing.)
            if (floor && floor.comparePoint(range.startContainer, range.startOffset) >= 0) return { sentence, range }
            const cut = floor ?? pageStart
            const part = range.cloneRange()
            part.setStart(cut.startContainer, cut.startOffset)
            const text = part.toString().replace(/\s+/g, ' ').trim()
            if (!/[\p{L}\p{N}]/u.test(text)) return null
            return { sentence: { ...sentence, text }, range: part }
        }
    } catch {}
    return { sentence, range }
}

// Where to ask foliate to read from, for a page: the start of the block
// (paragraph) the page begins in. foliate's `from` begins at the first
// sentence that starts on the page, leaving out the one running onto it;
// from the paragraph's start, `fromPage` can cut that one to the page.
function paragraphStart(page) {
    const doc = page.startContainer.ownerDocument
    let node = page.startContainer
    if (node.nodeType !== 1) node = node.parentElement
    // (Not a div: books wrap whole chapters in one.)
    const block = node?.closest?.('p, li, blockquote, h1, h2, h3, h4, h5, h6, dd, dt, td, th, figcaption, pre')
    if (!block) return page
    const range = doc.createRange()
    range.setStart(block, 0)
    range.collapse(true)
    return range
}

// A picture that stands on its own between the words: an <img>, <svg> or
// <video> not inside a paragraph with words of its own (a drop capital, a
// symbol in a line of text). Whether its page has words is only known
// once it is on screen (`picture`).
function standsAlone(el) {
    if (el.parentElement?.closest('svg')) return false
    const block = el.closest('p, li, blockquote, h1, h2, h3, h4, h5, h6, dd, dt, td, th, pre')
    return !block || !/[\p{L}\p{N}]/u.test(block.textContent)
}

// The pictures standing alone in `doc` between two points (ranges collapsed
// to them; null: its start, or its end), as items for Swift.
function picturesBetween(doc, index, from, to) {
    if (!doc?.body) return []
    const span = doc.createRange()
    try {
        if (from) span.setStart(from.startContainer, from.startOffset); else span.setStart(doc.body, 0)
        if (to) span.setEnd(to.startContainer, to.startOffset); else span.setEnd(doc.body, doc.body.childNodes.length)
    } catch { return [] }
    const found = []
    for (const el of doc.querySelectorAll('img, svg, video')) {
        if (!standsAlone(el)) continue
        try { if (!span.intersectsNode(el)) continue } catch { continue }
        try {
            const at = doc.createRange()
            at.selectNode(el)
            found.push({ mark: reader.view.getCFI(index, at), picture: true })
        } catch {}
    }
    return found
}

// A range collapsed to a range's start (or end).
function pointOf(range, atEnd = false) {
    const point = range.cloneRange()
    point.collapse(!atEnd)
    return point
}

// Sends about BATCH sentences, or what is left of the book. `page`: reading
// starts on this page (the first call only). `floor`: for Read Aloud from
// Here, the top of the page showing (see `fromPage`).
async function sendMore(page, live, floor) {
    let sent = 0
    // The page's start, for the first block only (see `fromPage`).
    let pageStart = page ? page.cloneRange() : null
    if (pageStart) pageStart.collapse(true)
    let fromRange = page ? paragraphStart(page) : null
    // Pictures are looked for from the page reading starts on.
    if (page) sentSoFar = { doc: page.startContainer.ownerDocument, index: cursor.index, point: pointOf(page) }
    while (live() && sent < BATCH) {
        const ssml = await nextSSML(fromRange, live)
        fromRange = null
        if (!live()) return
        if (!ssml) {
            // Pictures after the last words of the book.
            if (sentSoFar) {
                const pictures = picturesBetween(sentSoFar.doc, sentSoFar.index, sentSoFar.point, null)
                if (pictures.length) send('readAloudBlock', { lang: null, sentences: pictures })
                sentSoFar = null
            }
            send('readAloudEnd')
            return
        }
        const block = parseBlock(ssml)
        const ranges = rangesOf(cursor.tts, block.sentences.map(s => s.mark).filter(m => m != null))
        const sentences = block.sentences
            .filter(s => s.text && /[\p{L}\p{N}]/u.test(s.text))
            .map(s => pageStart ? fromPage(s, ranges.get(s.mark), pageStart, floor) : { sentence: s, range: ranges.get(s.mark) })
            .filter(x => x)
            .map(({ sentence, range }) => {
                let cfi = null
                try { cfi = range ? reader.view.getCFI(cursor.index, range) : null } catch {}
                return { mark: cfi, text: sentence.text }
            })
        // Until something on the page is found, every block is checked
        // against it (a page can begin after a whole paragraph has ended).
        if (!sentences.length) continue
        pageStart = null
        // The pictures between the words sent before and these: the rest of
        // the last chapter's, then this one's up to its first words.
        const firstRange = ranges.get(block.sentences.find(s => s.text && /[\p{L}\p{N}]/u.test(s.text))?.mark)
        const doc = cursor.doc
        let pictures = []
        if (sentSoFar && sentSoFar.doc !== doc) {
            pictures = picturesBetween(sentSoFar.doc, sentSoFar.index, sentSoFar.point, null)
            sentSoFar = null
        }
        if (firstRange) pictures = pictures.concat(picturesBetween(doc, cursor.index, sentSoFar?.point ?? null, pointOf(firstRange)))
        const lastRange = [...ranges.values()].pop()
        if (lastRange) sentSoFar = { doc, index: cursor.index, point: pointOf(lastRange, true) }
        send('readAloudBlock', { lang: block.lang, chapter: chapterOf(cursor.index, firstRange),
                                 sentences: pictures.concat(sentences) })
        sent += sentences.length
    }
}

// Something that tells one chapter from the next, for the sleep timer's
// "End of Chapter": the contents entry the block falls under (its link, or
// its name), else the book's own division (its file), which is the chapter
// in most books that list none.
function chapterOf(index, range) {
    try {
        const item = reader.view.getProgressOf?.(index, range)?.tocItem
        const name = item?.href || item?.label?.trim()
        if (name) return `toc:${name}`
    } catch {}
    return `section:${index}`
}

// Whether the page showing has no words on it (a picture, or blank).
function pageHasNoWords() {
    const range = reader.view?.lastLocation?.range
    if (!range) return false
    return !/[\p{L}\p{N}]/u.test(range.toString())
}

// Swift has reached a picture in the reading: turn to it, and answer
// whether the page it is on has no words (then reading stays there a
// moment). Each picture page is stayed on once.
async function picture(cfi) {
    if (!active || !following || !cfi) return false
    clearHighlight()
    const shown = await showSentence(cfi)
    if (!shown) return false
    // The turn is reported a moment later.
    await new Promise(resolve => setTimeout(resolve, 120))
    if (!pageHasNoWords()) return false
    const page = reader.view.lastLocation?.cfi ?? null
    if (page && page === lingeredOn) return false
    lingeredOn = page
    return true
}

// Begins at the first sentence on the current page, or at the sentence
// `from` (a CFI: the one read last, kept with the book's place) if it
// begins on this page, so coming back to a book carries on where the voice
// was rather than at the page's top (the reader asked, 9 Dec 2026).
// `atSelection`: from the selection noted by `noteSelection` instead.
async function start(from, atSelection = false) {
    const picked = atSelection ? selectionStart : null
    selectionStart = null
    const mine = ++reading
    following = true
    active = true
    wordsComing = false
    sentSoFar = null
    lingeredOn = null
    clearHighlight()
    const shown = onScreen()
    const first = shown ? await cursorAt(shown.index) : null
    if (mine !== reading) return
    cursor = first
    if (!cursor) return send('readAloudEnd')
    if (picked && picked.index === shown.index) {
        const begin = fromPoint(picked.point)
        if (begin) return queueSend(begin.range, mine, begin.floor)
    }
    const resumed = from ? fromSentence(from, shown) : null
    if (resumed) return queueSend(resumed, mine)
    // Started on a page with no words (a picture, a cover): it is stayed on
    // a moment before reading goes on to the words.
    const here = reader.view.lastLocation?.cfi
    if (here && pageHasNoWords()) send('readAloudBlock', { lang: null, sentences: [{ mark: here, picture: true }] })
    return queueSend(reader.view.lastLocation?.range ?? null, mine)
}

// The part of the page from the start of the sentence at `cfi`, if that
// sentence begins on the page showing (after its first word: one that runs
// onto it from the page before is read from the page's top, as ever);
// else null.
function fromSentence(cfi, shown) {
    try {
        const visible = reader.view.lastLocation?.range
        const { index, anchor } = reader.view.resolveCFI(cfi)
        if (!visible || !shown?.doc || index !== shown.index) return null
        const sentence = anchor(shown.doc)
        if (!sentence || sentence.startContainer.ownerDocument !== visible.startContainer.ownerDocument) return null
        if (visible.comparePoint(sentence.startContainer, sentence.startOffset) !== 0) return null
        const range = visible.cloneRange()
        range.setStart(sentence.startContainer, sentence.startOffset)
        return range
    } catch { return null }
}

// Read Aloud from Here was chosen: keeps where the selection begins, and
// takes the selection away (the underline shows in its place). Returns
// whether there was one.
function noteSelection() {
    selectionStart = null
    for (const { doc, index } of reader.view?.renderer?.getContents?.() ?? []) {
        const selection = doc?.getSelection()
        if (!selection || selection.isCollapsed || !selection.rangeCount) continue
        selectionStart = { index, point: pointOf(selection.getRangeAt(0)) }
        selection.removeAllRanges()
        return true
    }
    return false
}

// Where reading from a selection's start begins: a range from that point
// to the end of the page showing, with the page's top as the floor (see
// `fromPage`); without a floor if the point is not on the page (reading
// then begins at the point itself). Null if the page is not known.
function fromPoint(point) {
    const visible = reader.view.lastLocation?.range
    if (!visible) return null
    try {
        const range = point.cloneRange()
        const sameDoc = visible.startContainer.ownerDocument === point.startContainer.ownerDocument
        const onPage = sameDoc && visible.comparePoint(point.startContainer, point.startOffset) === 0
        if (onPage) range.setEnd(visible.endContainer, visible.endOffset)
        return { range, floor: onPage ? pointOf(visible) : null }
    } catch { return null }
}

async function more() {
    if (!active || !cursor) return
    return queueSend(null, reading)
}

// Gathers and sends sentences for reading `mine` once the request before
// has finished (see `reading`).
function queueSend(page, mine, floor = null) {
    const live = () => active && mine === reading
    const run = sending.then(() => live() ? sendSafely(page, live, floor) : undefined)
    sending = run.catch(() => {})
    return run
}

// `sendMore`, but a failure ends the reading rather than leaving Swift
// waiting for sentences that never come (reading held on its page with no
// voice; a chapter foliate could not split into sentences did that, 30 Nov
// 2026).
async function sendSafely(page, live, floor) {
    try {
        await sendMore(page, live, floor)
    } catch (e) {
        post('log', { level: 'error', message: `read aloud: ${e}` })
        if (live()) send('readAloudEnd')
    }
}

// Swift is starting to speak the sentence at `cfi`: turn to it, and wait
// for its words; if none come, underline the whole sentence.
let marking = Promise.resolve()
let sentenceTimer = null
let currentSentence = null
let wordSeen = false
// Some word of this reading has been underlined: the voice reports words,
// so a sentence whose first word is slow to come (a pause after a quotation
// mark, the next sentence still being made) is not underlined whole in the
// meantime, which showed as a flash of the whole sentence.
let wordsComing = false

// The reader moved the page: stop following the voice (see `following`).
function hold() {
    following = false
    clearTimeout(sentenceTimer)
    clearHighlight()
}

function mark(cfi) {
    if (!active || !cfi || !following) return
    currentSentence = cfi
    wordSeen = false
    clearTimeout(sentenceTimer)
    // One at a time, in order (turning to another chapter takes a moment).
    marking = marking.then(() => showSentence(cfi)).catch(() => {})
    sentenceTimer = setTimeout(() => {
        if (active && !wordSeen && !wordsComing && currentSentence === cfi)
            marking = marking.then(() => underline(cfi)).catch(() => {})
    }, WORD_WAIT)
}

// A word is starting: `start` and `length` count UTF-16 units in the
// sentence's text as sent (its white space collapsed, as `sendMore` did).
function word(cfi, start, length) {
    if (!active || !cfi || !following) return
    wordSeen = true
    wordsComing = true
    clearTimeout(sentenceTimer)
    marking = marking.then(async () => {
        const shown = await showSentence(cfi)
        if (!shown) return
        const sentence = shown.anchor(shown.doc)
        const range = sentence && wordRange(sentence, start, length)
        if (!range) return underline(cfi)
        // Apple sometimes reports a lone comma or dash as a word: the
        // underline stays where it was.
        if (!/[\p{L}\p{N}]/u.test(range.toString())) return
        // The sentence may run over to the next page. (Without selecting
        // it: foliate's `true` here selects the word, which then showed as
        // a lasting selection instead of the underline.)
        if (!isOnScreen(range)) {
            // A word before the page (the start of a sentence that runs onto
            // it) is not chased back to: no underline until the voice
            // reaches the page. A word after it turns the page on.
            if (isBeforeScreen(range)) return clearHighlight()
            reader.view.renderer.scrollToAnchor?.(range)
        }
        return underline(reader.view.getCFI(shown.index, range))
    }).catch(() => {})
}

// The sentence's chapter and page on screen; its index, document and anchor.
async function showSentence(cfi) {
    if (!active || !following) return null
    const { index, anchor } = reader.view.resolveCFI(cfi)
    let shown = onScreen()
    if (shown?.index !== index) {
        clearHighlight()
        await reader.view.goTo(cfi)
        shown = onScreen()
    }
    if (!shown?.doc || shown.index !== index) return null
    const range = anchor(shown.doc)
    // Only a sentence with nothing of it on the page moves the page to it.
    // A sentence partly on screen stays put: reading started from a page
    // begins with the sentence that runs onto it from the page before, and
    // turning back to its start undid the reader's turn (24 Nov 2026).
    if (range && !overlapsScreen(range)) reader.view.renderer.scrollToAnchor?.(range)
    return { index, doc: shown.doc, anchor }
}

async function underline(cfi) {
    if (!active) return
    listenForDrawing()
    clearHighlight()
    highlighted = { value: cfi, platenReadAloud: true }
    await reader.view.addAnnotation(highlighted)
}

// Whether a range is on the page showing (it begins at or after the start
// of what is visible, and ends at or before its end).
function isOnScreen(range) {
    const visible = reader.view.lastLocation?.range
    if (!visible || visible.startContainer.ownerDocument !== range.startContainer.ownerDocument) return false
    return range.compareBoundaryPoints(Range.START_TO_START, visible) >= 0
        && range.compareBoundaryPoints(Range.END_TO_END, visible) <= 0
}

// Where a range lies against the page showing: -1 before it, 1 after it,
// 0 overlapping it; null if it is in another document.
function placeOnScreen(range) {
    const visible = reader.view.lastLocation?.range
    if (!visible || visible.startContainer.ownerDocument !== range.startContainer.ownerDocument) return null
    try {
        if (visible.comparePoint(range.endContainer, range.endOffset) < 0) return -1
        if (visible.comparePoint(range.startContainer, range.startOffset) > 0) return 1
        return 0
    } catch { return null }
}
const overlapsScreen = range => placeOnScreen(range) === 0
const isBeforeScreen = range => placeOnScreen(range) === -1

// The part of `sentence` from `start` for `length` characters of its text
// with white space collapsed and trimmed, as it was sent to Swift.
function wordRange(sentence, start, length) {
    const doc = sentence.startContainer.ownerDocument
    const root = sentence.commonAncestorContainer
    const places = [] // each kept character's text node and offset
    let lastWasSpace = true // leading white space is trimmed
    const take = (node, from, to) => {
        const text = node.data
        for (let i = from; i < to; i++) {
            if (/\s/.test(text[i])) {
                if (!lastWasSpace) { places.push([node, i]); lastWasSpace = true }
            } else {
                places.push([node, i])
                lastWasSpace = false
            }
        }
    }
    if (root.nodeType === Node.TEXT_NODE) {
        take(root, sentence.startOffset, sentence.endOffset)
    } else {
        const walker = doc.createTreeWalker(root, NodeFilter.SHOW_TEXT)
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
            if (!sentence.intersectsNode(n)) continue
            const from = n === sentence.startContainer ? sentence.startOffset : 0
            const to = n === sentence.endContainer ? sentence.endOffset : n.data.length
            take(n, from, to)
        }
    }
    const first = places[start], last = places[start + length - 1]
    if (!first || !last) return null
    const range = doc.createRange()
    range.setStart(first[0], first[1])
    range.setEnd(last[0], last[1] + 1)
    return range
}

function stop() {
    reading++
    active = false
    clearTimeout(sentenceTimer)
    cursor = null
    sentSoFar = null
    clearHighlight()
}

// For checks (scripts/corpus-cases.sh): what reading aloud would begin
// with on this page, without reading: the book's language, the first three
// blocks' own, and the first sentence ("book:en blocks:en,fr,en first:…").
function preview() {
    // The chapter on screen is loaded already, so this needs no waiting
    // (a check reads the answer at once).
    const shown = onScreen()
    if (!shown?.doc?.body) return 'none'
    const c = { tts: new TTS(shown.doc, textWalker, () => {}, 'sentence') }
    const range = reader.view.lastLocation?.range
    let ssml = null
    try { ssml = range ? c.tts.from(range) : c.tts.start() } catch { ssml = c.tts.start() }
    const langs = []
    let first = null
    for (let i = 0; i < 50 && ssml && langs.length < 3; i++) {
        const block = parseBlock(ssml)
        const sentence = block.sentences.find(s => s.text && /[\p{L}\p{N}]/u.test(s.text))
        if (sentence) {
            langs.push(block.lang ?? '')
            first ??= sentence.text.slice(0, 40)
        }
        ssml = c.tts.next()
    }
    const book = reader.view.book?.metadata?.language
    return `book:${Array.isArray(book) ? book[0] : book ?? ''} blocks:${langs.join(',')} first:${first ?? ''}`
}

// For checks: the first `count` sentences read aloud would speak from the
// start of the chapter on screen, joined by " | " (a hard-wrapped
// paragraph must come out as whole sentences, not one per line).
function sentences(count = 4) {
    const shown = onScreen()
    if (!shown?.doc?.body) return 'none'
    const tts = new TTS(shown.doc, textWalker, () => {}, 'sentence')
    const found = []
    let ssml = tts.start()
    for (let i = 0; i < 50 && ssml && found.length < count; i++) {
        for (const s of parseBlock(ssml).sentences) {
            if (s.text && /[\p{L}\p{N}]/u.test(s.text) && found.length < count) found.push(s.text)
        }
        ssml = tts.next()
    }
    return 'sentences: ' + found.join(' | ')
}

// For checks: the pictures reading would stop at in the chapter on screen
// (those standing alone between the words), as "pictures: <count>".
function pictures() {
    const shown = onScreen()
    if (!shown?.doc?.body) return 'none'
    const tts = new TTS(shown.doc, textWalker, () => {}, 'sentence')
    let count = 0, after = null
    let ssml = tts.start()
    for (let i = 0; i < 500 && ssml; i++) {
        const block = parseBlock(ssml)
        const ranges = rangesOf(tts, block.sentences.map(s => s.mark).filter(m => m != null))
        const all = [...ranges.values()]
        if (all.length) {
            count += picturesBetween(shown.doc, shown.index, after, pointOf(all[0])).length
            after = pointOf(all[all.length - 1], true)
        }
        ssml = tts.next()
    }
    count += picturesBetween(shown.doc, shown.index, after, null).length
    return 'pictures: ' + count
}

// For checks: how the first block read from the page on screen compares
// with the page's start (each sentence: its start and end against it, and
// what would be read of it).
function probeStart() {
    const shown = onScreen()
    const page = reader.view.lastLocation?.range
    if (!shown?.doc || !page) return 'none'
    const tts = new TTS(shown.doc, textWalker, () => {}, 'sentence')
    const ssml = tts.from(paragraphStart(page))
    const block = parseBlock(ssml)
    const ranges = rangesOf(tts, block.sentences.map(x => x.mark).filter(m => m != null))
    const start = page.cloneRange()
    start.collapse(true)
    return 'probe ' + block.sentences.slice(0, 4).map(x => {
        const r = ranges.get(x.mark)
        if (!r) return 'no range: ' + x.text.slice(0, 20)
        const a = start.comparePoint(r.startContainer, r.startOffset)
        const b = start.comparePoint(r.endContainer, r.endOffset)
        const kept = fromPage(x, r, start)
        return `[${a},${b}] ${x.text.slice(0, 20)} -> ${kept ? kept.sentence.text.slice(0, 20) : 'dropped'}`
    }).join(' | ')
}

// For checks: reading asked for more `calls` times at once, as Swift does
// when it asks again on the first sentences of a batch (and as a skip on
// the lock screen does). Each sentence must arrive once: overlapping
// requests that each reached a chapter's end each opened the next chapter
// afresh, and reading went back to that chapter's start again and again
// (heard in a car, 29 Nov 2026). The answer comes from
// `batchProbeResult`, a moment later.
let probeAnswer = 'running'
function batchProbe(calls = 8) {
    probeAnswer = 'running'
    const marks = []
    const runs = []
    let ended = false
    sink = (type, body) => {
        if (type === 'readAloudEnd') ended = true
        for (const s of body?.sentences ?? []) if (!s.picture && s.mark) marks.push(s.mark)
        // As Swift does: more is asked for as soon as sentences arrive,
        // while the batch they came in is still being gathered.
        if (type === 'readAloudBlock' && runs.length < calls) runs.push(more())
    }
    start().then(async () => {
        while (true) {
            const count = runs.length
            await Promise.all(runs)
            await sending
            if (runs.length === count) break
        }
        const seen = new Set(), repeated = new Set()
        for (const m of marks) (seen.has(m) ? repeated : seen).add(m)
        probeAnswer = `batches: ${marks.length} sentences, ${repeated.size} repeated${ended ? ', end' : ''}`
    }).catch(e => { probeAnswer = 'error: ' + e }).finally(() => { stop(); sink = null })
}
const batchProbeResult = () => probeAnswer

export const readAloud = { start, noteSelection, more, mark, word, picture, pictures, stop, hold, parseBlock, preview, sentences, probeStart,
    batchProbe, batchProbeResult }
